package net.albayyan.badan.storage.sqlite

import android.database.sqlite.SQLiteDatabase
import java.util.concurrent.locks.ReentrantReadWriteLock
import kotlin.concurrent.read
import kotlin.concurrent.write

/**
 * A thin wrapper over framework SQLite (main) or SQLCipher (sensitive) — the parity of the iOS
 * `SQLiteConnection` seam (ADR-0007). No ORM, no KSP: the plan's storage design is raw DDL with
 * explicit provenance columns and named indexes, run verbatim on both platforms. This wrapper is
 * the single seam a future Room/SQLCipher swap targets.
 *
 * Bind-arg convention (for `run`): pass `Long` (incl. epoch-millis and 0/1 booleans — use
 * [Sql.bool]), `Double`, `String`, or `null`. Never `Int`/`Boolean` directly. Read args are
 * stringified (SQLite applies column affinity), so reads never bind null (use literal `IS NULL`).
 *
 * Locking: a [ReentrantReadWriteLock] guards the mutable [db] handle rather than a single
 * `@Synchronized` monitor, so concurrent [query] calls (readers) don't serialize against each
 * other — matching the concurrent-reader guarantee WAL was turned on for. Writes ([execute],
 * [run], [transaction]) and lifecycle transitions ([closeHandle], [reopen]) still take the
 * exclusive write lock.
 */
class SqliteConnection internal constructor(val path: String, private val opener: () -> SqliteHandle) {
    constructor(path: String) : this(path, { FrameworkSqliteHandle(path) })

    private var db: SqliteHandle? = opener()
    private val lock = ReentrantReadWriteLock()

    private fun handle(): SqliteHandle = checkNotNull(db) { "Database connection is closed" }

    fun execute(sql: String) = lock.write { handle().execute(sql, emptyList()) }

    fun run(sql: String, args: List<Any?> = emptyList()) = lock.write {
        handle().execute(sql, args)
    }

    fun query(sql: String, args: List<Any?> = emptyList()): List<Row> = lock.read {
        val selectionArgs = if (args.isEmpty()) null else args.map { it.toString() }.toTypedArray()
        val rows = ArrayList<Row>()
        handle().query(sql, selectionArgs).use { c ->
            val cols = c.columnNames
            while (c.moveToNext()) rows.add(Row.from(c, cols))
        }
        rows
    }

    fun <T> transaction(block: () -> T): T = lock.write {
        val active = handle()
        active.beginTransaction()
        try {
            val result = block()
            active.setTransactionSuccessful()
            result
        } finally {
            active.endTransaction()
        }
    }

    /** Close the handle (so the file can be deleted) without destroying this object, so
     *  repositories holding a reference stay valid across a purge/reset (mirror of iOS). */
    fun closeHandle() = lock.write { db?.close(); db = null }

    fun reopen() = lock.write {
        check(db == null) { "Close the database before reopening it" }
        db = opener()
    }

    /** Hold the lifecycle lock through deletion, key rotation and schema recreation. A failure
     * leaves this same repository-facing object closed, never backed by a plaintext fallback. */
    internal fun replaceHandle(cleanup: () -> Unit, initialize: () -> Unit) = lock.write {
        db?.close()
        db = null
        cleanup()
        db = opener()
        try { initialize() } catch (failure: Throwable) {
            db?.close()
            db = null
            throw failure
        }
    }
}

internal interface SqliteHandle {
    fun execute(sql: String, args: List<Any?>)
    fun query(sql: String, args: Array<String>?): android.database.Cursor
    fun beginTransaction()
    fun setTransactionSuccessful()
    fun endTransaction()
    fun close()
}

private class FrameworkSqliteHandle(path: String) : SqliteHandle {
    private val db = SQLiteDatabase.openOrCreateDatabase(path, null).also {
        try {
            it.enableWriteAheadLogging()
            it.execSQL("PRAGMA synchronous = NORMAL;")
            it.execSQL("PRAGMA foreign_keys = ON;")
        } catch (failure: Throwable) { it.close(); throw failure }
    }
    override fun execute(sql: String, args: List<Any?>) {
        if (args.isEmpty()) db.execSQL(sql) else db.execSQL(sql, args.toTypedArray())
    }
    override fun query(sql: String, args: Array<String>?) = db.rawQuery(sql, args)
    override fun beginTransaction() = db.beginTransaction()
    override fun setTransactionSuccessful() = db.setTransactionSuccessful()
    override fun endTransaction() = db.endTransaction()
    override fun close() = db.close()
}

/** Bind-arg helpers matching the iOS `SQLValue` conveniences. */
object Sql {
    fun bool(value: Boolean): Long = if (value) 1L else 0L
}
