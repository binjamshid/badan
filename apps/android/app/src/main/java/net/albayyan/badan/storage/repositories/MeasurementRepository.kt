package net.albayyan.badan.storage.repositories

import net.albayyan.badan.core.MILLIS_PER_DAY
import net.albayyan.badan.domain.Aggregation
import net.albayyan.badan.domain.ExportTombstone
import net.albayyan.badan.domain.IntervalRecord
import net.albayyan.badan.domain.RawSample
import net.albayyan.badan.domain.Session
import net.albayyan.badan.domain.SessionDetail
import net.albayyan.badan.domain.SessionKind
import net.albayyan.badan.domain.SessionStage
import net.albayyan.badan.domain.SleepStage
import net.albayyan.badan.storage.JsonCoding
import net.albayyan.badan.storage.sqlite.Row
import net.albayyan.badan.storage.sqlite.SqliteConnection

/**
 * Reads/writes the measurement chain: raw samples, interval records, sessions and stages.
 * Writes are idempotent by provenance identity `(metric_id, external_id, source_id)` so a
 * re-ingest of the same upstream record is a no-op (sync-readiness / dedup discipline).
 */
class MeasurementRepository(private val db: SqliteConnection) {
    fun <T> transaction(block: () -> T): T = db.transaction(block)
    data class WithdrawnInput(val id: String, val metricId: String?, val startAt: Long, val endAt: Long, val tzId: String)
    data class DeletionImpact(val inputs: List<WithdrawnInput>, val sleepNights: Set<String>)

    fun invalidateDerivedAfterDeletion(inputs: List<WithdrawnInput>, at: Long) {
        if (inputs.isNotEmpty()) DerivationRepository(db).invalidateInputs(inputs, at)
    }

    /** Tombstone one HC UUID and timestamp-keyed children; unknown/live-absent IDs are no-ops. */
    fun applyDeletion(deletion: net.albayyan.badan.platform.health.HealthRecordDeletion, at: Long): DeletionImpact {
        val table = when (deletion.shape) {
            net.albayyan.badan.platform.health.HcTypeMap.Shape.SAMPLE -> "raw_samples"
            net.albayyan.badan.platform.health.HcTypeMap.Shape.INTERVAL -> "interval_records"
            else -> "sessions"
        }
        val identity = "(external_id = ? OR substr(external_id, 1, length(?) + 1) = ? || '#')"
        val metric = if (deletion.metricId != null && table != "sessions") " AND metric_id = ?" else ""
        val params = mutableListOf<Any?>(deletion.externalId, deletion.externalId, deletion.externalId)
        if (metric.isNotEmpty()) params.add(deletion.metricId)
        val predicate = "$identity$metric AND ingestion_path = 'platformStore' AND deleted_at IS NULL"
        val existing = db.query("SELECT * FROM $table WHERE $predicate;", params)
        if (existing.isEmpty()) return DeletionImpact(emptyList(), emptySet())
        val inputs = existing.map { row -> WithdrawnInput(row.requireString("id"),
            if (table == "sessions") null else row.requireString("metric_id"), row.requireDate("start_at"),
            row.getDate("end_at") ?: row.requireDate("start_at"), row.requireString("tz_id")) }
        db.run("UPDATE $table SET deleted_at = ?, updated_at = ? WHERE $predicate;", listOf(at, at) + params)
        val sessions = if (table == "sessions") existing else emptyList()
        for (session in sessions) {
            val id = session.requireString("id")
            db.run("DELETE FROM session_stages WHERE session_id = ?;", listOf(id))
            db.run("DELETE FROM route_points WHERE route_id IN (SELECT id FROM workout_routes WHERE session_id = ?);", listOf(id))
            db.run("UPDATE workout_routes SET deleted_at = ?, updated_at = ? WHERE session_id = ? AND deleted_at IS NULL;", listOf(at, at, id))
            db.run("UPDATE sessions SET suppressed_by = NULL, updated_at = ? WHERE suppressed_by = ?;", listOf(at, id))
        }
        val nights = sessions.filter { it.requireString("kind").startsWith("sleep") }.mapNotNull { it.getString("local_night") }.toSet()
        return DeletionImpact(inputs, nights)
    }

    fun invalidateSleepRollups(night: String, at: Long): List<WithdrawnInput> {
        val removed = mutableListOf<WithdrawnInput>()
        for (metric in listOf("sleep.time_asleep", "sleep.time_in_bed", "sleep.deep", "sleep.rem", "sleep.light", "sleep.awake")) {
            val external = "derived.$metric.$night"
            removed.addAll(db.query("SELECT * FROM interval_records WHERE external_id = ? AND ingestion_path = 'derived' AND deleted_at IS NULL;", listOf(external)).map {
                WithdrawnInput(it.requireString("id"), metric, it.requireDate("start_at"), it.requireDate("end_at"), it.requireString("tz_id"))
            })
            db.run("UPDATE interval_records SET deleted_at = ?, updated_at = ? WHERE external_id = ? AND ingestion_path = 'derived' AND deleted_at IS NULL;", listOf(at, at, external))
        }
        return removed
    }

    /** Method correction retains record IDs/provenance; no value conversion is performed. */
    fun separateHealthConnectRmssd(at: Long): Boolean {
        val predicate = "metric_id = 'heart.hrv' AND ingestion_path = 'platformStore' AND source_id IN (SELECT id FROM sources WHERE type = 'healthConnect')"
        val count = db.query("SELECT COUNT(*) AS n FROM interval_records WHERE $predicate;").firstOrNull()?.getInt("n") ?: 0
        if (count == 0) return false
        val inputs = db.query("SELECT * FROM interval_records WHERE $predicate AND deleted_at IS NULL;").map {
            WithdrawnInput(it.requireString("id"), "heart.hrv", it.requireDate("start_at"), it.requireDate("end_at"), it.requireString("tz_id"))
        }
        DerivationRepository(db).invalidateInputs(inputs, at, setOf("heart.hrv"))
        db.run("UPDATE interval_records SET metric_id = 'heart.hrv.rmssd', updated_at = ? WHERE $predicate;", listOf(at))
        return true
    }


    // MARK: - RawSample

    /** Insert-or-update by identity. Returns true if a new row was created. */
    fun upsertRawSample(s: RawSample): Boolean {
        val externalId = s.provenance.externalId
        if (externalId != null) {
            val existing = firstId("raw_samples", s.metricId, externalId, s.provenance.sourceId)
            if (existing != null) {
                updateRawSample(s, existing)
                return false
            }
        }
        db.run(
            """
            INSERT INTO raw_samples
              (id, metric_id, value, unit, original_value, original_unit, start_at, end_at, tz_id,
               ${Rows.provColumns}, ${Rows.convColumns})
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ${Rows.provPlaceholders}, ${Rows.convPlaceholders});
            """,
            listOf<Any?>(
                s.id, s.metricId, s.value, s.unit,
                s.originalValue, s.originalUnit, s.startAt, s.endAt, s.tzId,
            )
                + Rows.provParams(s.provenance)
                + Rows.convParams(s.updatedAt, s.originDeviceId, s.deletedAt),
        )
        return true
    }

    private fun updateRawSample(s: RawSample, existingId: String) {
        db.run(
            """
            UPDATE raw_samples SET value=?, unit=?, original_value=?, original_unit=?, start_at=?, end_at=?,
              tz_id=?, ingested_at=?, quality_flags=?, updated_at=?, deleted_at=NULL WHERE id=?;
            """,
            listOf(
                s.value, s.unit, s.originalValue, s.originalUnit,
                s.startAt, s.endAt, s.tzId, s.provenance.ingestedAt,
                if (s.provenance.qualityFlags.isEmpty()) null else s.provenance.qualityFlags.joinToString(";") { it.code },
                s.updatedAt, existingId,
            ),
        )
    }

    fun rawSamples(metricId: String, from: Long? = null, to: Long? = null, includeSuppressed: Boolean = false): List<RawSample> {
        var sql = "SELECT * FROM raw_samples WHERE metric_id = ? AND deleted_at IS NULL"
        val params = mutableListOf<Any?>(metricId)
        if (!includeSuppressed) sql += " AND suppressed_by IS NULL"
        if (from != null) { sql += " AND measured_at >= ?"; params.add(from) }
        if (to != null) { sql += " AND measured_at <= ?"; params.add(to) }
        sql += " ORDER BY measured_at ASC;"
        return db.query(sql, params).map { readRawSample(it) }
    }

    // MARK: - IntervalRecord

    fun upsertIntervalRecord(r: IntervalRecord): Boolean {
        val externalId = r.provenance.externalId
        if (externalId != null) {
            val existing = firstId("interval_records", r.metricId, externalId, r.provenance.sourceId)
            if (existing != null) {
                db.run(
                    "UPDATE interval_records SET value=?, unit=?, start_at=?, end_at=?, tz_id=?, aggregation=?, coverage=?, ingested_at=?, quality_flags=?, updated_at=?, deleted_at=NULL WHERE id=?;",
                    listOf(r.value, r.unit, r.startAt, r.endAt, r.tzId, r.aggregation.code,
                        r.coverage, r.provenance.ingestedAt,
                        r.provenance.qualityFlags.takeIf { it.isNotEmpty() }?.joinToString(";") { it.code },
                        r.updatedAt, existing),
                )
                return false
            }
        }
        db.run(
            """
            INSERT INTO interval_records
              (id, metric_id, value, unit, start_at, end_at, tz_id, aggregation, coverage,
               ${Rows.provColumns}, ${Rows.convColumns})
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ${Rows.provPlaceholders}, ${Rows.convPlaceholders});
            """,
            listOf<Any?>(
                r.id, r.metricId, r.value, r.unit, r.startAt,
                r.endAt, r.tzId, r.aggregation.code, r.coverage,
            )
                + Rows.provParams(r.provenance)
                + Rows.convParams(r.updatedAt, r.originDeviceId, r.deletedAt),
        )
        return true
    }

    fun intervalRecords(metricId: String, from: Long? = null, to: Long? = null, includeSuppressed: Boolean = false): List<IntervalRecord> {
        var sql = "SELECT * FROM interval_records WHERE metric_id = ? AND deleted_at IS NULL"
        val params = mutableListOf<Any?>(metricId)
        if (!includeSuppressed) sql += " AND suppressed_by IS NULL"
        if (from != null) { sql += " AND start_at >= ?"; params.add(from) }
        if (to != null) { sql += " AND start_at <= ?"; params.add(to) }
        sql += " ORDER BY start_at ASC;"
        return db.query(sql, params).map { readIntervalRecord(it) }
    }

    fun latestInterval(metricId: String): IntervalRecord? =
        db.query(
            "SELECT * FROM interval_records WHERE metric_id = ? AND deleted_at IS NULL AND suppressed_by IS NULL ORDER BY start_at DESC LIMIT 1;",
            listOf(metricId),
        ).firstOrNull()?.let { readIntervalRecord(it) }

    // MARK: - Session

    fun upsertSession(s: Session, stages: List<SessionStage> = emptyList()): Boolean {
        val externalId = s.provenance.externalId
        if (externalId != null) {
            val existing = firstSessionId(s.kind, externalId, s.provenance.sourceId)
            if (existing != null) {
                // Mirrors updateRawSample's field coverage: refresh subtype/tz_id/quality_flags
                // too, so a corrected upstream session (e.g. Health Connect revising a sleep
                // classification) actually converges to the latest truth on re-ingest instead of
                // silently keeping stale values from the first write forever.
                db.run(
                    "UPDATE sessions SET subtype=?, start_at=?, end_at=?, tz_id=?, local_night=?, detail=?, ingested_at=?, quality_flags=?, updated_at=?, deleted_at=NULL WHERE id=?;",
                    listOf(
                        s.subtype, s.startAt, s.endAt, s.tzId, s.localNight, JsonCoding.encode(s.detail),
                        s.provenance.ingestedAt,
                        if (s.provenance.qualityFlags.isEmpty()) null else s.provenance.qualityFlags.joinToString(";") { it.code },
                        s.updatedAt, existing,
                    ),
                )
                db.run("DELETE FROM session_stages WHERE session_id = ?;", listOf(existing))
                for (stage in stages) {
                    db.run("INSERT INTO session_stages (session_id, seq, stage, start_at, end_at) VALUES (?, ?, ?, ?, ?);",
                        listOf(existing, stage.seq.toLong(), stage.stage.code, stage.startAt, stage.endAt))
                }
                return false
            }
        }
        db.run(
            """
            INSERT INTO sessions
              (id, kind, subtype, start_at, end_at, tz_id, local_night, detail,
               ${Rows.provColumns}, ${Rows.convColumns})
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ${Rows.provPlaceholders}, ${Rows.convPlaceholders});
            """,
            listOf<Any?>(
                s.id, s.kind.code, s.subtype, s.startAt, s.endAt,
                s.tzId, s.localNight, JsonCoding.encode(s.detail),
            )
                + Rows.provParams(s.provenance)
                + Rows.convParams(s.updatedAt, s.originDeviceId, s.deletedAt),
        )
        for (stage in stages) {
            db.run(
                "INSERT OR REPLACE INTO session_stages (session_id, seq, stage, start_at, end_at) VALUES (?, ?, ?, ?, ?);",
                listOf(stage.sessionId, stage.seq.toLong(), stage.stage.code, stage.startAt, stage.endAt),
            )
        }
        return true
    }

    fun sessions(kind: SessionKind? = null, from: Long? = null, to: Long? = null, includeSuppressed: Boolean = false): List<Session> {
        var sql = "SELECT * FROM sessions WHERE deleted_at IS NULL"
        val params = mutableListOf<Any?>()
        if (!includeSuppressed) sql += " AND suppressed_by IS NULL"
        if (kind != null) { sql += " AND kind = ?"; params.add(kind.code) }
        if (from != null) { sql += " AND start_at >= ?"; params.add(from) }
        if (to != null) { sql += " AND start_at <= ?"; params.add(to) }
        sql += " ORDER BY start_at DESC;"
        return db.query(sql, params).map { readSession(it) }
    }

    /** The "last night" query: the primary sleep session for a local night. */
    fun primarySleep(localNight: String): Session? =
        db.query(
            "SELECT * FROM sessions WHERE kind = 'sleepPrimary' AND local_night = ? AND deleted_at IS NULL AND suppressed_by IS NULL ORDER BY start_at DESC LIMIT 1;",
            listOf(localNight),
        ).firstOrNull()?.let { readSession(it) }

    fun allSleepSessions(localNight: String, includeSuppressed: Boolean): List<Session> {
        var sql = "SELECT * FROM sessions WHERE kind LIKE 'sleep%' AND local_night = ? AND deleted_at IS NULL"
        if (!includeSuppressed) sql += " AND suppressed_by IS NULL"
        sql += " ORDER BY start_at ASC;"
        return db.query(sql, listOf(localNight)).map { readSession(it) }
    }

    /**
     * Every session of one kind attributed to one local day key.
     *
     * Reuses `local_night` for workouts, which is the sleep-attribution column by name only — the
     * pipeline stores each workout's *start* day there (see `IngestionPipeline.ingest`). The name
     * is now doing double duty and that is worth knowing before writing a query against it: it is
     * "the local day this session is filed under", and the rule for computing it differs by kind.
     * Renaming the column would be a migration for no behavioural gain, so the meaning is
     * documented here instead.
     */
    fun sessionsForDay(kind: SessionKind, dayKey: String, includeSuppressed: Boolean): List<Session> {
        // Bounded by start_at first so the query rides `idx_session_kind_start`, then filtered to
        // the exact day in Kotlin. The obvious query — `WHERE kind = ? AND local_night = ?` — is a
        // full scan for workouts: `idx_session_local_night` is a PARTIAL index with
        // `WHERE kind LIKE 'sleep%'`, so it covers sleep and deliberately does not cover this.
        //
        // The window is the day key parsed as UTC, padded a day either side. Padding rather than
        // parsing in the session's own zone because sessions from different sources can carry
        // different zones for the same day key, so there is no single correct zone to parse in;
        // ±1 day covers every real UTC offset (max ±14h) with room to spare, and the exact match
        // below is what actually decides membership.
        val dayStartUtc = dayKeyToUtcMillis(dayKey) ?: return emptyList()
        val from = dayStartUtc - MILLIS_PER_DAY
        val to = dayStartUtc + 2 * MILLIS_PER_DAY

        var sql = "SELECT * FROM sessions WHERE kind = ? AND start_at >= ? AND start_at <= ? AND deleted_at IS NULL"
        if (!includeSuppressed) sql += " AND suppressed_by IS NULL"
        sql += " ORDER BY start_at ASC;"
        return db.query(sql, listOf(kind.code, from, to))
            .map { readSession(it) }
            .filter { it.localNight == dayKey }
    }

    /** "YYYY-MM-DD" -> that day's start instant in UTC. Null for anything not in that shape. */
    private fun dayKeyToUtcMillis(dayKey: String): Long? {
        val parts = dayKey.split("-").mapNotNull { it.toIntOrNull() }
        if (parts.size != 3) return null
        return runCatching {
            java.time.LocalDate.of(parts[0], parts[1], parts[2])
                .atStartOfDay(java.time.ZoneOffset.UTC).toInstant().toEpochMilli()
        }.getOrNull()
    }

    /**
     * The stored session id for one upstream identity, or null if it was never written.
     *
     * Exists because `upsertSession` returns only whether a row was created, not which row it
     * touched — sufficient for counting, insufficient for anything that must then reference the
     * row (a route needs its workout's real id, which on an update is the pre-existing one, not
     * the caller's freshly-minted ULID).
     */
    fun sessionIdFor(kind: SessionKind, externalId: String, sourceId: String): String? =
        firstSessionId(kind, externalId, sourceId)

    fun stages(sessionId: String): List<SessionStage> =
        db.query("SELECT * FROM session_stages WHERE session_id = ? ORDER BY seq ASC;", listOf(sessionId))
            .map { row ->
                SessionStage(
                    sessionId = row.requireString("session_id"), seq = row.getInt("seq") ?: 0,
                    stage = SleepStage.fromCode(row.requireString("stage")),
                    startAt = row.requireDate("start_at"), endAt = row.requireDate("end_at"),
                )
            }

    // MARK: - Suppression (dedup)

    fun setSuppressed(table: String, recordId: String, by: String?, updatedAt: Long) {
        db.run(
            "UPDATE $table SET suppressed_by = ?, updated_at = ? WHERE id = ?;",
            listOf(by, updatedAt, recordId),
        )
    }

    /**
     * The measurement-chain rows tombstoned since [watermark] — for a delta export's `deletions[]`
     * (§22.6 / EPIC-17). A delta gathers only LIVE rows (every read above filters `deleted_at IS
     * NULL`), so a row soft-deleted after the last run would otherwise be invisible to a downstream
     * store that only ever receives additions. This is the one read that deliberately looks PAST
     * that filter, at `deleted_at` alone.
     *
     * The axis is `deleted_at`, not the ingested watermark: a tombstone's job is to report WHEN a
     * row went away, which the ingested axis says nothing about. `> watermark` (strictly) matches
     * the cursor's forward-only window; re-reporting a tombstone on a later run until the cursor
     * advances past it is idempotent for a downstream store. Ordered by `record_id` for a
     * deterministic, cross-platform-stable array. Mirror of iOS `tombstones(since:)`.
     */
    fun tombstones(watermark: Long): List<ExportTombstone> =
        db.query(
            """
            SELECT id, 'raw_sample' AS entity, deleted_at, tz_id FROM raw_samples WHERE deleted_at > ?
            UNION ALL
            SELECT id, 'interval_record' AS entity, deleted_at, tz_id FROM interval_records WHERE deleted_at > ?
            UNION ALL
            SELECT id, 'session' AS entity, deleted_at, tz_id FROM sessions WHERE deleted_at > ?
            ORDER BY id ASC;
            """.trimIndent(),
            listOf(watermark, watermark, watermark),
        ).map {
            ExportTombstone(
                recordId = it.requireString("id"), entity = it.requireString("entity"),
                deletedAt = it.requireDate("deleted_at"), tzId = it.requireString("tz_id"),
            )
        }

    fun session(id: String): Session? =
        db.query("SELECT * FROM sessions WHERE id = ?;", listOf(id)).firstOrNull()?.let { readSession(it) }

    // MARK: - Identity lookups

    private fun firstId(table: String, metricId: String, externalId: String, sourceId: String): String? =
        db.query(
            "SELECT id FROM $table WHERE metric_id = ? AND external_id = ? AND source_id = ? LIMIT 1;",
            listOf(metricId, externalId, sourceId),
        ).firstOrNull()?.getString("id")

    private fun firstSessionId(kind: SessionKind, externalId: String, sourceId: String): String? =
        db.query(
            "SELECT id FROM sessions WHERE kind = ? AND external_id = ? AND source_id = ? LIMIT 1;",
            listOf(kind.code, externalId, sourceId),
        ).firstOrNull()?.getString("id")

    // MARK: - Row readers

    companion object {
        fun readRawSample(r: Row): RawSample =
            RawSample(
                id = r.requireString("id"), metricId = r.requireString("metric_id"),
                value = r.requireDouble("value"), unit = r.requireString("unit"),
                originalValue = r.requireDouble("original_value"), originalUnit = r.requireString("original_unit"),
                startAt = r.requireDate("start_at"), endAt = r.getDate("end_at"), tzId = r.requireString("tz_id"),
                provenance = Rows.readProvenance(r), updatedAt = r.requireDate("updated_at"),
                originDeviceId = r.requireString("origin_device_id"), deletedAt = r.getDate("deleted_at"),
            )

        fun readIntervalRecord(r: Row): IntervalRecord =
            IntervalRecord(
                id = r.requireString("id"), metricId = r.requireString("metric_id"),
                value = r.requireDouble("value"), unit = r.requireString("unit"),
                startAt = r.requireDate("start_at"), endAt = r.requireDate("end_at"), tzId = r.requireString("tz_id"),
                aggregation = Aggregation.fromCode(r.requireString("aggregation")),
                coverage = r.requireDouble("coverage"), provenance = Rows.readProvenance(r),
                updatedAt = r.requireDate("updated_at"), originDeviceId = r.requireString("origin_device_id"),
                deletedAt = r.getDate("deleted_at"),
            )

        fun readSession(r: Row): Session =
            Session(
                id = r.requireString("id"), kind = SessionKind.fromCode(r.requireString("kind")),
                subtype = r.getString("subtype"), startAt = r.requireDate("start_at"), endAt = r.requireDate("end_at"),
                tzId = r.requireString("tz_id"), localNight = r.getString("local_night"),
                detail = JsonCoding.decodeOrNull<SessionDetail>(r.getString("detail")) ?: SessionDetail(),
                provenance = Rows.readProvenance(r), updatedAt = r.requireDate("updated_at"),
                originDeviceId = r.requireString("origin_device_id"), deletedAt = r.getDate("deleted_at"),
            )
    }
}
