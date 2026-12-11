package net.albayyan.badan

import android.Manifest
import android.app.Application
import android.app.NotificationManager
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.work.Data
import androidx.work.testing.TestListenableWorkerBuilder
import kotlinx.coroutines.runBlocking
import net.albayyan.badan.app.AppEnvironment
import net.albayyan.badan.core.AppLanguage
import net.albayyan.badan.core.FixedClock
import net.albayyan.badan.core.MILLIS_PER_DAY
import net.albayyan.badan.domain.*
import net.albayyan.badan.domain.derivation.SleepIntelligenceEngine
import net.albayyan.badan.domain.ingestion.IngestionPipeline
import net.albayyan.badan.ontology.MetricRegistry
import net.albayyan.badan.platform.health.*
import net.albayyan.badan.platform.notifications.NotificationClass
import net.albayyan.badan.platform.notifications.DecisionNotificationWorker
import net.albayyan.badan.storage.Database
import net.albayyan.badan.storage.SyntheticDatabaseFixture
import net.albayyan.badan.storage.repositories.*
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import java.io.File
import java.time.Instant
import java.util.TimeZone

/** Actual repository/pipeline/environment wiring, using synthetic files and a test-only DB opener. */
@RunWith(RobolectricTestRunner::class)
class AuditAndroidRegressionTest {
    private lateinit var context: Context
    private lateinit var database: Database
    private lateinit var directory: File
    private lateinit var registry: MetricRegistry
    private lateinit var measurements: MeasurementRepository
    private lateinit var catalog: CatalogRepository
    private lateinit var pipeline: IngestionPipeline
    private val clock = FixedClock(Instant.parse("2026-10-09T12:00:00Z").toEpochMilli())
    private lateinit var previousZone: TimeZone

    @Before fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        context.getSharedPreferences("badan.prefs", Context.MODE_PRIVATE).edit().clear().commit()
        context.getSystemService(NotificationManager::class.java).cancelAll()
        shadowOf(context as Application).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        previousZone = TimeZone.getDefault()
        TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
        directory = File(context.cacheDir, "audit_${System.nanoTime()}")
        database = SyntheticDatabaseFixture.create(directory)
        registry = MetricRegistry(context.assets)
        measurements = MeasurementRepository(database.main)
        catalog = CatalogRepository(database.main)
        pipeline = IngestionPipeline(measurements, catalog, ReconciliationRepository(database.main),
            registry, clock, "synthetic-device", RouteRepository(database.main))
    }

    @After fun tearDown() {
        AppEnvironment.forgetSharedForTests()
        database.main.closeHandle()
        database.sensitive.closeHandle()
        directory.deleteRecursively()
        TimeZone.setDefault(previousZone)
    }

    private open class Store : HealthStorePort {
        var samples = emptyList<SampleDto>()
        var intervals = emptyList<IntervalDto>()
        var sessions = emptyList<SessionDto>()
        var routes = emptyList<RouteDto>()
        var deletions = emptyList<HealthRecordDeletion>()
        override fun availability() = HealthAvailability.available
        override fun sourceDescriptors() = listOf(SourceDescriptor("synthetic.hc", "Synthetic", SourceType.HEALTH_CONNECT, priority = 1))
        override fun readSamples(range: HealthDateRange) = samples
        override fun readIntervals(range: HealthDateRange) = intervals
        override fun readSessions(range: HealthDateRange) = sessions
        override fun readRoutes(range: HealthDateRange) = routes
        override fun readDeletions() = deletions
        override suspend fun grantedPermissions() = HealthConnectAdapter.permissions
    }

    private fun sample(id: String, metric: String = MetricId.heartRate, at: Long = clock.now() - 3 * MILLIS_PER_DAY) =
        SampleDto(metric, if (metric == MetricId.weight) 72.0 else 60.0,
            if (metric == MetricId.weight) "kg" else "bpm", at, tz = "UTC", sourceId = "synthetic.hc", externalId = id)

    private fun session(id: String, kind: SessionKind) = SessionDto(kind, start = clock.now() - 9 * 3_600_000,
        end = clock.now() - 2 * 3_600_000, tz = "UTC", sourceId = "synthetic.hc", externalId = id,
        timeAsleepSeconds = if (kind.isSleep) 25_200.0 else null, timeInBedSeconds = if (kind.isSleep) 25_200.0 else null,
        stages = if (kind.isSleep) listOf(StageDto(SleepStage.LIGHT, clock.now() - 9 * 3_600_000, clock.now() - 2 * 3_600_000)) else emptyList())

    @Test fun deletionRemovesSeriesChildrenWorkoutRoutesAndSleepRollupsFromLiveReads() {
        val store = Store()
        val sleep = session("sleep", SessionKind.SLEEP_PRIMARY)
        val workout = session("workout", SessionKind.WORKOUT)
        store.samples = listOf(sample("hr-series#1"), sample("hr-series#2"), sample("unrelated"))
        store.intervals = listOf(IntervalDto(MetricId.steps, 500.0, "count", clock.now() - MILLIS_PER_DAY,
            clock.now(), "UTC", Aggregation.SUM, "synthetic.hc", externalId = "steps"))
        store.sessions = listOf(sleep, workout)
        store.routes = listOf(RouteDto("workout", "route:workout", "synthetic.hc", start = workout.start,
            end = workout.end, tz = "UTC", consentSnapshot = "granted", points = listOf(RoutePointDto(0, 1.0, 2.0, timestamp = workout.start))))
        val range = HealthDateRange(clock.now() - 2 * MILLIS_PER_DAY, clock.now())
        pipeline.ingest(store, range)
        val route = RouteRepository(database.main).routes(measurements.sessions(SessionKind.WORKOUT).single().id).single()
        assertFalse(measurements.intervalRecords(MetricId.timeAsleep).isEmpty())
        store.samples = emptyList(); store.intervals = emptyList(); store.sessions = emptyList(); store.routes = emptyList()
        store.deletions = listOf(
            HealthRecordDeletion("hr-series", MetricId.heartRate, HcTypeMap.Shape.SAMPLE),
            HealthRecordDeletion("steps", MetricId.steps, HcTypeMap.Shape.INTERVAL),
            HealthRecordDeletion("sleep", shape = HcTypeMap.Shape.SLEEP_SESSION),
            HealthRecordDeletion("workout", shape = HcTypeMap.Shape.WORKOUT_SESSION))
        pipeline.ingest(store, range)
        assertEquals(listOf("unrelated"), measurements.rawSamples(MetricId.heartRate).map { it.provenance.externalId })
        assertTrue(measurements.intervalRecords(MetricId.steps).isEmpty())
        assertTrue(measurements.intervalRecords(MetricId.timeAsleep).isEmpty())
        assertTrue(measurements.sessions().isEmpty())
        assertNull(RouteRepository(database.main).route(route.id))
        assertTrue(RouteRepository(database.main).points(route.id).isEmpty())
        assertTrue(measurements.tombstones(0).size >= 5)
        pipeline.ingest(store, range) // repeated delete is idempotent
        assertEquals(1, measurements.rawSamples(MetricId.heartRate).size)
    }

    @Test fun cursorFailureRollsBackAllWritesAndSuccessfulRetryRevivesDeletedIdentity() {
        val anchors = ReadAnchorRepository(database.main)
        anchors.setToken("healthConnect", "HeartRateRecord", "old", clock.now())
        val store = object : Store() {
            var failCommit = true
            override fun commitPendingReadState() {
                anchors.setToken("healthConnect", "HeartRateRecord", "new", clock.now())
                if (failCommit) error("synthetic commit failure")
            }
        }
        store.samples = listOf(sample("record"))
        val range = HealthDateRange(clock.now() - 2 * MILLIS_PER_DAY, clock.now())
        assertTrue(runCatching { pipeline.ingest(store, range) }.isFailure)
        assertTrue(measurements.rawSamples(MetricId.heartRate).isEmpty())
        assertEquals("old", anchors.token("healthConnect", "HeartRateRecord"))
        store.failCommit = false
        pipeline.ingest(store, range)
        assertEquals("new", anchors.token("healthConnect", "HeartRateRecord"))
        store.deletions = listOf(HealthRecordDeletion("record", MetricId.heartRate, HcTypeMap.Shape.SAMPLE))
        pipeline.ingest(store, range) // deletion + replacement makes the same existing row live again
        assertEquals(1, measurements.rawSamples(MetricId.heartRate).size)
        assertNull(measurements.rawSamples(MetricId.heartRate).single().deletedAt)
    }

    @Test fun sleepReadsOnlyScoreDimensionAndManifestsExcludeReducedActivityLoads() {
        val store = Store().apply { sessions = listOf(session("sleep", SessionKind.SLEEP_PRIMARY)) }
        pipeline.ingest(store, HealthDateRange(clock.now() - MILLIS_PER_DAY, clock.now()))
        val derivation = DerivationRepository(database.main)
        derivation.upsertBaseline(Baseline("baseline", MetricId.timeAsleep, windowDays = 14,
            center = 25_200.0, spread = 0.0, bandLow = 25_200.0, bandHigh = 25_200.0, nPoints = 14,
            provisional = true, algorithmVersion = "0.1.0", validFrom = clock.now(), computedAt = clock.now(), unit = "s"))
        val engine = SleepIntelligenceEngine(derivation, measurements, clock, "synthetic")
        for ((value, unit) in listOf(5000.0 to "count", 1500.0 to "kJ", 10.0 to "score_0_100")) {
            clock.advance(1)
            val id = "effort-$unit"
            derivation.appendDerived(DerivedValue(id, "effort.day", value, unit, "day:2026-10-08", algorithmId = "effort.day",
                algorithmVersion = "0.1.0", computedAt = clock.now(), updatedAt = clock.now(), originDeviceId = "synthetic"))
            engine.recompute(clock.now(), "UTC")
            val need = derivation.latestDerived(MetricId.sleepNeed, "day:2026-10-09")!!
            val full = unit == registry.definition(MetricId.effortDay)!!.canonicalUnit
            assertEquals(if (full) 25_620.0 else 25_200.0, need.value, 1e-9)
            assertEquals(if (full) 1.0 else 0.5, need.confidence!!, 1e-9)
            assertEquals(full, derivation.manifest(need.inputManifestId!!)!!.inputs.any { it.recordId == id })
        }
    }

    @Test fun coldConfigurationRetainsPersistedConsentWithoutSeedingAndQuietHoursSuppressDelivery() = runBlocking {
        val cls = NotificationClass.HYDRATION
        ProfileRepository(database.main).save(CustomizationProfile(language = AppLanguage.AR,
            notifications = NotificationPreference(classOptIn = mapOf(cls.code to true), quietHours = NotificationQuietHours(0, 0))))
        val env = AppEnvironment(context, database, clock)
        assertFalse(env.isNotificationClassEnabled(cls)) // cold placeholder
        env.initializeConfiguration()
        assertTrue(env.isNotificationClassEnabled(cls))
        assertEquals(AppLanguage.AR, env.language)
        assertTrue(catalog.sources().isEmpty()) // worker config load never seeds demo
        val row = env.notificationDeliveries.record(cls, clock.now(), NotificationOutcome.SCHEDULED, clock.now(), "synthetic")
        env.profile = env.profile.copy(notifications = env.profile.notifications.copy(quietHours = NotificationQuietHours(11, 13)))
        assertFalse(env.deliverDecisionNotification(cls, row.id, row.scheduledFor))
        assertEquals(NotificationOutcome.SUPPRESSED, env.notificationDeliveries.recent().single().outcome)
        assertFalse(env.deliverDecisionNotification(cls, row.id, row.scheduledFor))
    }


    @Test fun coldDeliveryWorkerLoadsSavedConsentAndLanguageAndPostsAtMostOnce() = runBlocking {
        val cls = NotificationClass.HYDRATION
        ProfileRepository(database.main).save(CustomizationProfile(language = AppLanguage.AR,
            notifications = NotificationPreference(classOptIn = mapOf(cls.code to true), quietHours = NotificationQuietHours(0, 0))))
        val env = AppEnvironment(context, database, clock)
        val row = env.notificationDeliveries.record(cls, clock.now(), NotificationOutcome.SCHEDULED, clock.now(), "synthetic")
        val input = Data.Builder().putString(DecisionNotificationWorker.KEY_CLASS, cls.code)
            .putString(DecisionNotificationWorker.KEY_LANGUAGE, "en") // stale enqueue language
            .putString(DecisionNotificationWorker.KEY_RESERVATION, row.id)
            .putLong(DecisionNotificationWorker.KEY_FIRE_AT, row.scheduledFor).build()
        val worker = TestListenableWorkerBuilder<DecisionNotificationWorker>(context).setInputData(input).build()
        worker.doWork()
        assertEquals(AppLanguage.AR, env.language)
        assertEquals(NotificationOutcome.DELIVERED, env.notificationDeliveries.recent().single().outcome)
        assertEquals(1, context.getSystemService(NotificationManager::class.java).activeNotifications.size)
        worker.doWork()
        assertEquals(1, context.getSystemService(NotificationManager::class.java).activeNotifications.size)
        assertTrue(catalog.sources().isEmpty())
    }

    @Test fun quietHoursChangeCancelsAnExistingReservationAndDelayedDeliveryHonorsCurrentWindow() = runBlocking {
        val cls = NotificationClass.MORNING_READINESS_SUMMARY
        val env = AppEnvironment(context, database, clock)
        env.initializeConfiguration()
        env.profile = env.profile.copy(notifications = NotificationPreference(classOptIn = mapOf(cls.code to true),
            quietHours = NotificationQuietHours(0, 0)))
        val fireAt = Instant.parse("2026-10-10T08:00:00Z").toEpochMilli()
        val row = env.notificationDeliveries.record(cls, fireAt, NotificationOutcome.SCHEDULED, clock.now(), "synthetic")
        env.profile = env.profile.copy(notifications = env.profile.notifications.copy(quietHours = NotificationQuietHours(7, 9)))
        env.reconcileDecisionNotificationsBlocking()
        assertEquals(NotificationOutcome.CANCELLED, env.notificationDeliveries.recent().first { it.id == row.id }.outcome)
        clock.instant = Instant.parse("2026-10-10T23:00:00Z").toEpochMilli()
        env.profile = env.profile.copy(notifications = env.profile.notifications.copy(quietHours = NotificationQuietHours(22, 7)))
        val delayed = env.notificationDeliveries.record(cls, fireAt, NotificationOutcome.SCHEDULED, clock.now(), "synthetic")
        assertFalse(env.deliverDecisionNotification(cls, delayed.id, fireAt))
        assertEquals(NotificationOutcome.SUPPRESSED, env.notificationDeliveries.recent().first { it.id == delayed.id }.outcome)
    }

    @Test fun unknownDeletionLeavesUnrelatedHistoricalScoresAndBandsLive() {
        val derivation = DerivationRepository(database.main)
        val old = DerivedValue("historical", MetricId.effortDay, 10.0, "score_0_100", "day:2026-09-01",
            algorithmId = "effort.day", algorithmVersion = "0.1.0", computedAt = clock.now(), updatedAt = clock.now(), originDeviceId = "synthetic")
        derivation.appendDerived(old)
        val store = Store().apply { deletions = listOf(HealthRecordDeletion("never-local", MetricId.heartRate, HcTypeMap.Shape.SAMPLE)) }
        pipeline.ingest(store, HealthDateRange(clock.now() - MILLIS_PER_DAY, clock.now()))
        assertEquals(old, derivation.latestDerived(MetricId.effortDay, old.periodKey))
        assertTrue(derivation.queuedRecomputationPeriods().isEmpty())
    }

    @Test fun deletedFactsWithdrawDependentHistoryQueueItsDateAndPreserveUnrelatedRows() {
        val store = Store().apply { samples = listOf(sample("delete-me")) }
        val range = HealthDateRange(clock.now() - MILLIS_PER_DAY, clock.now())
        pipeline.ingest(store, range)
        val fact = measurements.rawSamples(MetricId.heartRate).single()
        val derivation = DerivationRepository(database.main)
        derivation.insertManifest(InputManifest("affected", listOf(InputManifest.Input(fact.id, MetricId.heartRate, fact.value))))
        val affected = DerivedValue("affected-score", MetricId.effortDay, 10.0, "score_0_100", "day:2026-10-06",
            algorithmId = "effort.day", algorithmVersion = "0.1.0", inputManifestId = "affected", computedAt = clock.now(), updatedAt = clock.now(), originDeviceId = "synthetic")
        val unrelated = affected.copy(id = "other-day", periodKey = "day:2026-09-01", inputManifestId = null)
        derivation.appendDerived(affected); derivation.appendDerived(unrelated)
        store.samples = emptyList()
        store.deletions = listOf(HealthRecordDeletion("delete-me", MetricId.heartRate, HcTypeMap.Shape.SAMPLE))
        pipeline.ingest(store, range)
        assertNull(derivation.latestDerived(MetricId.effortDay, affected.periodKey))
        assertEquals(unrelated, derivation.latestDerived(MetricId.effortDay, unrelated.periodKey))
        assertEquals(listOf(affected.periodKey), derivation.queuedRecomputationPeriods())
        assertEquals(2, database.main.query("SELECT * FROM derived_values;").size)
    }

    @Test fun syncRederivesQueuedHistoricalPeriodsBeyondItsRecentTwoDayWindow() = runBlocking {
        val oldDay = clock.now() - 3 * MILLIS_PER_DAY
        val store = Store().apply {
            samples = listOf(sample("historical-hr", at = oldDay))
            intervals = listOf(IntervalDto(MetricId.steps, 100.0, "count", oldDay - 3_600_000,
                oldDay, "UTC", Aggregation.SUM, "synthetic.hc", externalId = "surviving-steps"))
        }
        pipeline.ingest(store, HealthDateRange(oldDay - MILLIS_PER_DAY, clock.now()))
        val fact = measurements.rawSamples(MetricId.heartRate).single()
        val derivation = DerivationRepository(database.main)
        derivation.insertManifest(InputManifest("old-zone-input", listOf(InputManifest.Input(fact.id, MetricId.heartRate, fact.value))))
        derivation.appendDerived(DerivedValue("old-zone-score", MetricId.effortDay, 10.0, "score_0_100", "day:2026-10-06",
            algorithmId = "effort.day", algorithmVersion = "0.1.0", inputManifestId = "old-zone-input", computedAt = clock.now(), updatedAt = clock.now(), originDeviceId = "synthetic"))
        store.samples = emptyList()
        store.deletions = listOf(HealthRecordDeletion("historical-hr", MetricId.heartRate, HcTypeMap.Shape.SAMPLE))
        val env = AppEnvironment(context, database, clock, store)
        assertNotNull(env.syncHealthConnect(lookbackDays = 2))
        val current = derivation.latestDerived(MetricId.effortDay, "day:2026-10-06")!!
        assertEquals(100.0, current.value, 0.0)
        assertEquals("count", current.unit)
        assertNotEquals("old-zone-score", current.id)
        assertTrue(derivation.queuedRecomputationPeriods().isEmpty())
        assertNotNull(database.main.query("SELECT deleted_at FROM derived_values WHERE id = 'old-zone-score';").single().getDate("deleted_at"))
    }

    @Test fun failedConnectedResetRemainsRealOnRetryAndBootstrapNeverSeedsIt() = runBlocking {
        val store = object : Store() {
            var fail = true
            override fun readSamples(range: HealthDateRange): List<SampleDto> {
                check(!fail) { "Synthetic read failure" }
                return samples
            }
        }.apply { samples = listOf(sample("real-after-retry", MetricId.weight)) }
        val env = AppEnvironment(context, database, clock, store)
        env.initializeConfiguration()
        env.recordHealthConnectPermissions(HealthConnectAdapter.permissions)
        env.resetDemoData()
        assertNotNull(env.resetError)
        assertFalse(env.isDemoDataActive)
        assertTrue(catalog.sources().isEmpty())
        env.bootstrap()
        assertTrue(catalog.sources().isEmpty())
        store.fail = false
        env.resetDemoData()
        assertNull(env.resetError)
        assertFalse(env.isDemoDataActive)
        assertEquals(listOf("real-after-retry"), measurements.rawSamples(MetricId.weight).map { it.provenance.externalId })
    }

    @Test fun connectedResetReadsRealStorePreservesSettingsAndNeverSeedsSampleSources() = runBlocking {
        val store = Store().apply { samples = listOf(sample("real-weight", MetricId.weight)) }
        val env = AppEnvironment(context, database, clock, store)
        env.initializeConfiguration()
        env.recordHealthConnectPermissions(HealthConnectAdapter.permissions)
        env.resetDemoData()
        assertNull(env.resetError)
        assertFalse(env.isDemoDataActive)
        assertTrue(env.isHealthConnectedPersisted())
        assertEquals(listOf("real-weight"), env.measurements.rawSamples(MetricId.weight).map { it.provenance.externalId })
        assertEquals(listOf("synthetic.hc"), catalog.sources().map { it.id })
    }


    @Test fun ingestedPurgeClearsBaselineValidityAndHistoricalRecomputationBookkeeping() {
        AppEnvironment(context, database, clock) // production composition registers wipe contributions
        database.main.run("INSERT INTO baseline_invalidations (baseline_id, invalidated_at) VALUES (?, ?);", listOf("synthetic-band", clock.now()))
        database.main.run("INSERT INTO derivation_recompute_queue (period_key, requested_at) VALUES (?, ?);", listOf("day:2026-10-06", clock.now()))
        database.purgeIngestedData()
        assertTrue(database.main.query("SELECT * FROM baseline_invalidations;").isEmpty())
        assertTrue(database.main.query("SELECT * FROM derivation_recompute_queue;").isEmpty())
    }

    @Test fun baselineInvalidationMigrationRetainsEvidenceAndAllowsNewRowsAtTheSameInstant() {
        assertTrue(database.main.query("SELECT version FROM schema_migrations WHERE version = 13;").isNotEmpty())
        val derivation = DerivationRepository(database.main)
        val baseline = Baseline("before-delete", MetricId.restingHeartRate, windowDays = 14,
            center = 60.0, spread = 2.0, bandLow = 56.0, bandHigh = 64.0, nPoints = 14,
            provisional = false, algorithmVersion = "0.1.0", validFrom = clock.now(), computedAt = clock.now(), unit = "bpm")
        derivation.upsertBaseline(baseline)
        assertEquals(baseline, derivation.latestBaseline(MetricId.restingHeartRate))
        val withdrawn = listOf(MeasurementRepository.WithdrawnInput("removed-rhr", MetricId.restingHeartRate,
            clock.now() - MILLIS_PER_DAY, clock.now() - MILLIS_PER_DAY, "UTC"))
        measurements.invalidateDerivedAfterDeletion(withdrawn, clock.now())
        measurements.invalidateDerivedAfterDeletion(withdrawn, clock.now())
        assertNull(derivation.latestBaseline(MetricId.restingHeartRate))
        assertEquals(1, database.main.query("SELECT * FROM baseline_invalidations;").size)
        assertEquals(1, database.main.query("SELECT * FROM baselines;").size)
        derivation.upsertBaseline(baseline.copy(id = "after-delete", center = 62.0))
        assertEquals("after-delete", derivation.latestBaseline(MetricId.restingHeartRate)!!.id)
        assertEquals(2, database.main.query("SELECT * FROM baselines;").size)
    }

    @Test fun rmssdMappingAndLegacyCorrectionKeepMethodSeparateFromSdnnAndRetainProvenance() = runBlocking {
        assertEquals(MetricId.hrvRmssd, HcTypeMap.entry("HeartRateVariabilityRmssdRecord")!!.metricId)
        assertTrue(registry.definition(MetricId.hrvRmssd)!!.preciseLabel.contains("RMSSD"))
        assertTrue(registry.definition(MetricId.hrv)!!.preciseLabel.contains("SDNN"))
        assertFalse(registry.definition(MetricId.hrvRmssd)!!.baselineEligible)
        val store = Store().apply {
            intervals = listOf(IntervalDto(MetricId.hrv, 42.0, "ms", clock.now(), clock.now(), "UTC",
                Aggregation.LATEST, "synthetic.hc", externalId = "legacy-rmssd"))
        }
        pipeline.ingest(store, HealthDateRange(clock.now() - MILLIS_PER_DAY, clock.now()))
        val old = measurements.intervalRecords(MetricId.hrv).single()
        val derivation = DerivationRepository(database.main)
        derivation.upsertBaseline(Baseline("old-rmssd-band", MetricId.hrv, windowDays = 60,
            center = 42.0, spread = 2.0, bandLow = 38.0, bandHigh = 46.0, nPoints = 30,
            provisional = false, algorithmVersion = "0.1.0", validFrom = clock.now(), computedAt = clock.now(), unit = "ms"))
        val env = AppEnvironment(context, database, clock)
        env.initializeConfiguration()
        assertTrue(measurements.intervalRecords(MetricId.hrv).isEmpty())
        val corrected = measurements.intervalRecords(MetricId.hrvRmssd).single()
        assertEquals(old.id, corrected.id)
        assertEquals(old.provenance, corrected.provenance)
        assertEquals(42.0, corrected.value, 0.0)
        assertNull(derivation.latestBaseline(MetricId.hrv))
        val historical = database.main.query("SELECT * FROM baselines WHERE id = 'old-rmssd-band';").single()
        assertEquals("default", historical.requireString("covariate_context"))
        assertEquals(42.0, historical.requireDouble("center"), 0.0)
    }
}
