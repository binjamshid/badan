package net.albayyan.badan.storage.sqlite

import android.database.Cursor
import net.zetetic.database.DatabaseErrorHandler
import net.zetetic.database.Logger
import net.zetetic.database.NoopTarget
import net.zetetic.database.sqlcipher.SQLiteDatabase
import java.io.File

/** SQLCipher's default corruption handler deletes files. Never use it for sensitive storage:
 * wrong-key/corruption errors must preserve data, and must not be logged with SQL/bind values. */
internal object SqlCipherRuntime {
    private val preserveFiles = DatabaseErrorHandler { _, _ -> }
    private val loaded: Unit by lazy {
        System.loadLibrary("sqlcipher")
        Logger.setTarget(NoopTarget())
    }

    fun open(file: File, password: ByteArray, flags: Int): SQLiteDatabase {
        loaded
        return SQLiteDatabase.openDatabase(file.path, password, null, flags, preserveFiles, null)
    }

    fun verify(db: SQLiteDatabase) {
        db.rawQuery("PRAGMA cipher_version;", null as Array<String>?).use {
            check(it.moveToFirst() && !it.getString(0).isNullOrBlank()) { "SQLCipher is unavailable" }
        }
        db.rawQuery("PRAGMA cipher_status;", null as Array<String>?).use {
            check(it.moveToFirst() && it.getInt(0) == 1) { "Sensitive database handle is not encrypted" }
        }
        // Key is supplied to openDatabase before any schema/page access. A successful open by
        // itself does not prove the key; force a page read before exposing the connection.
        db.rawQuery("SELECT count(*) FROM sqlite_master;", null as Array<String>?).use {
            check(it.moveToFirst()) { "Sensitive database schema is unreadable" }
        }
    }
}

internal class SqlCipherHandle(file: File, key: ByteArray) : SqliteHandle {
    // SQLCipher retains the supplied byte array to key new pooled connections. Keep a private
    // copy for exactly the handle lifetime; zeroing it immediately after open breaks WAL readers.
    private val password = key.copyOf()
    private val db = try {
        SqlCipherRuntime.open(file, password, SQLiteDatabase.OPEN_READWRITE or SQLiteDatabase.CREATE_IF_NECESSARY)
            .also { active ->
                try {
                    SqlCipherRuntime.verify(active)
                    active.execSQL("PRAGMA temp_store = MEMORY;")
                    active.execSQL("PRAGMA cipher_memory_security = ON;")
                    active.enableWriteAheadLogging()
                    active.execSQL("PRAGMA synchronous = FULL;")
                    active.setForeignKeyConstraintsEnabled(true)
                } catch (failure: Throwable) { active.close(); throw failure }
            }
    } catch (failure: Throwable) { password.fill(0); throw failure }

    override fun execute(sql: String, args: List<Any?>) {
        if (args.isEmpty()) db.execSQL(sql) else db.execSQL(sql, args.toTypedArray())
    }
    override fun query(sql: String, args: Array<String>?): Cursor = db.rawQuery(sql, args)
    override fun beginTransaction() = db.beginTransaction()
    override fun setTransactionSuccessful() = db.setTransactionSuccessful()
    override fun endTransaction() = db.endTransaction()
    override fun close() { try { db.close() } finally { password.fill(0) } }
}

internal class SqlCipherMigrationCodec : SensitiveMigrationCodec {
    override fun exportEncrypted(source: File, candidate: File, key: ByteArray) {
        // Opening plaintext is confined to migration; callers never receive this handle. Settle
        // WAL before copying so an interruption leaves a self-contained recoverable original,
        // and the final atomic replacement cannot replay plaintext-era sidecars. No rekey.
        val original = SqlCipherRuntime.open(source, ByteArray(0),
            SQLiteDatabase.OPEN_READWRITE or SQLiteDatabase.CREATE_IF_NECESSARY)
        val before: Snapshot
        try {
            original.execSQL("PRAGMA temp_store = MEMORY;")
            checkIntegrity(original)
            original.rawQuery("PRAGMA wal_checkpoint(TRUNCATE);", null as Array<String>?).use {
                check(it.moveToFirst() && it.getInt(0) == 0 && it.getInt(1) == it.getInt(2)) {
                    "Legacy database WAL is busy"
                }
            }
            // Do not change the original's journal mode: switching WAL to DELETE can create a
            // new plaintext rollback journal. The last handle's normal close checkpoints and
            // removes its settled WAL/SHM. The migrator refuses replacement if any remain (for
            // example another process still owns a handle). Only the encrypted target is written.
            before = snapshot(original)
            // Both the path and binary key are bound parameters, never interpolated/logged.
            original.execSQL("ATTACH DATABASE ? AS cipher_target KEY ?;", arrayOf(candidate.path, key))
            try {
                original.rawQuery("PRAGMA cipher_target.cipher_status;", null as Array<String>?).use {
                    check(it.moveToFirst() && it.getInt(0) == 1) { "Sensitive export target is not encrypted" }
                }
                original.execSQL("PRAGMA cipher_target.synchronous = FULL;")
                original.rawQuery("SELECT sqlcipher_export('cipher_target');", null as Array<String>?).use {
                    check(it.moveToFirst()) { "Sensitive database export failed" }
                }
                // sqlcipher_export deliberately does not copy user_version.
                original.execSQL("PRAGMA cipher_target.user_version = ${before.userVersion};")
            } finally { original.execSQL("DETACH DATABASE cipher_target;") }
        } finally { original.close() }

        withEncrypted(candidate, key) {
            checkIntegrity(it)
            check(snapshot(it) == before) { "Sensitive database migration content mismatch" }
        }
    }

    override fun verifyEncrypted(candidate: File, key: ByteArray) {
        withEncrypted(candidate, key) { checkIntegrity(it) }
    }

    private fun <T> withEncrypted(file: File, key: ByteArray, block: (SQLiteDatabase) -> T): T {
        val password = key.copyOf()
        try {
            val db = SqlCipherRuntime.open(file, password, SQLiteDatabase.OPEN_READONLY)
            try {
                SqlCipherRuntime.verify(db)
                db.execSQL("PRAGMA temp_store = MEMORY;")
                return block(db)
            } finally { db.close() }
        } finally { password.fill(0) }
    }

    private fun checkIntegrity(db: SQLiteDatabase) {
        db.rawQuery("PRAGMA integrity_check;", null as Array<String>?).use {
            check(it.moveToFirst() && it.getString(0) == "ok" && !it.moveToNext()) {
                "Sensitive database integrity check failed"
            }
        }
    }

    private data class Snapshot(val schema: List<List<String?>>, val counts: Map<String, Long>, val userVersion: Int)

    private fun snapshot(db: SQLiteDatabase): Snapshot {
        val schema = mutableListOf<List<String?>>()
        val tables = mutableListOf<String>()
        db.rawQuery("SELECT type, name, tbl_name, sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name;",
            null as Array<String>?).use { cursor ->
            while (cursor.moveToNext()) {
                schema += (0..3).map { cursor.getString(it) }
                if (cursor.getString(0) == "table") tables += cursor.getString(1)
            }
        }
        val counts = tables.associateWith { table ->
            val quoted = "\"" + table.replace("\"", "\"\"") + "\""
            db.rawQuery("SELECT COUNT(*) FROM $quoted;", null as Array<String>?).use {
                check(it.moveToFirst()) { "Sensitive migration table is unreadable" }
                it.getLong(0)
            }
        }
        val version = db.rawQuery("PRAGMA user_version;", null as Array<String>?).use {
            check(it.moveToFirst()); it.getInt(0)
        }
        return Snapshot(schema, counts, version)
    }
}
