package net.albayyan.badan.storage

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import net.albayyan.badan.storage.sqlite.*
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.security.SecureRandom

/** Owner-coordinated device/emulator suite. Only random synthetic DBs and injected keys;
 * does not access the app's production database, account, records or Android Keystore. */
@RunWith(AndroidJUnit4::class)
class SqlCipherSensitiveStorageInstrumentedTest {
    private lateinit var directory: File
    private val connections = mutableListOf<SqliteConnection>()
    private class SyntheticKeys : SensitiveDatabaseKeyStore {
        var current = ByteArray(32).also { SecureRandom().nextBytes(it) }
        var deletions = 0
        override fun loadOrCreate(allowCreate: Boolean) = current.copyOf()
        override fun delete() { current.fill(0); current = ByteArray(32).also { SecureRandom().nextBytes(it) }; deletions++ }
    }

    @Before fun setUp() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        directory = File(context.cacheDir, "cipher_synthetic_${System.nanoTime()}")
        check(directory.mkdirs())
    }
    @After fun tearDown() {
        connections.forEach { it.closeHandle() }
        directory.deleteRecursively()
    }
    private fun remember(conn: SqliteConnection) = conn.also { connections += it }
    private fun assertFrameworkCannotRead(file: File) {
        // Do not use the framework's destructive default corruption handler on this fixture.
        var db: SQLiteDatabase? = null
        var failed = false
        try {
            db = SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READONLY,
                android.database.DatabaseErrorHandler { })
            db.rawQuery("SELECT count(*) FROM sqlite_master;", null).use { it.moveToFirst() }
        } catch (expected: android.database.sqlite.SQLiteException) { failed = true }
        finally { db?.close() }
        assertTrue("Framework SQLite must not read the encrypted schema", failed)
    }

    @Test fun freshSensitiveFileEncryptsBeforeSchemaWhileMainRemainsFrameworkSqlite() {
        val keys = SyntheticKeys()
        val database = Database(directory, SensitiveDatabaseStore(directory, keys))
        remember(database.main); remember(database.sensitive)
        database.sensitive.execute("CREATE TABLE synthetic (label TEXT);")
        database.sensitive.run("INSERT INTO synthetic VALUES (?);", listOf("synthetic-only-secret"))
        database.checkpointWal()
        assertTrue(SensitiveDatabaseMigrator.isPlaintext(File(directory, Database.MAIN_FILE)))
        assertFalse(SensitiveDatabaseMigrator.isPlaintext(File(directory, Database.SENSITIVE_FILE)))
        assertFrameworkCannotRead(File(directory, Database.SENSITIVE_FILE))
        assertFalse(File(directory, Database.SENSITIVE_FILE).readBytes().toString(Charsets.ISO_8859_1)
            .contains("synthetic-only-secret"))
    }

    @Test fun legacyPlaintextMigrationPreservesRowsSchemaAndUserVersion() {
        val file = File(directory, Database.SENSITIVE_FILE)
        val legacy = remember(SqliteConnection(file.path))
        legacy.execute("CREATE TABLE synthetic (id INTEGER PRIMARY KEY, label TEXT NOT NULL, payload BLOB);")
        legacy.run("INSERT INTO synthetic VALUES (?, ?, ?);", listOf(1L, "synthetic-medication", byteArrayOf(1, 2, 3)))
        legacy.execute("PRAGMA user_version = 7;")
        legacy.closeHandle()
        val keys = SyntheticKeys()
        val conn = remember(SensitiveDatabaseStore(directory, keys).connection())
        assertEquals("synthetic-medication", conn.query("SELECT label FROM synthetic;").single().getString("label"))
        assertArrayEquals(byteArrayOf(1, 2, 3), conn.query("SELECT payload FROM synthetic;").single().getBlob("payload"))
        assertEquals(7, conn.query("PRAGMA user_version;").single().getInt("user_version"))
        conn.closeHandle()
        assertFrameworkCannotRead(file)
        val reopened = remember(SensitiveDatabaseStore(directory, keys).connection())
        assertEquals(1L, reopened.query("SELECT count(*) AS n FROM synthetic;").single().getLong("n"))
    }

    @Test fun wrongKeyPreservesEncryptedDatabaseAndHasNoPlaintextFallback() {
        val keys = SyntheticKeys()
        val conn = remember(SensitiveDatabaseStore(directory, keys).connection())
        conn.execute("CREATE TABLE synthetic (label TEXT);")
        conn.run("INSERT INTO synthetic VALUES (?);", listOf("synthetic-only"))
        conn.closeHandle()
        val file = File(directory, Database.SENSITIVE_FILE)
        val before = file.readBytes()
        var rejected = false
        try { remember(SensitiveDatabaseStore(directory, SyntheticKeys()).connection()) }
        catch (expected: android.database.sqlite.SQLiteException) { rejected = true }
        assertTrue(rejected)
        assertArrayEquals(before, file.readBytes())
        val valid = remember(SensitiveDatabaseStore(directory, keys).connection())
        assertEquals("synthetic-only", valid.query("SELECT label FROM synthetic;").single().getString("label"))
    }

    @Test fun purgeRetainsRepositoryHandleAndRotatesSyntheticKey() {
        val keys = SyntheticKeys()
        val database = Database(directory, SensitiveDatabaseStore(directory, keys))
        remember(database.main); remember(database.sensitive)
        val repositoryHandle = database.sensitive
        repositoryHandle.execute("CREATE TABLE synthetic (label TEXT);")
        val oldKey = keys.current.copyOf()
        database.purgeSensitiveNamespace()
        assertSame(repositoryHandle, database.sensitive)
        assertEquals(1, keys.deletions)
        assertFalse(oldKey.contentEquals(keys.current))
        assertTrue(repositoryHandle.query("SELECT name FROM sqlite_master WHERE name = 'synthetic';").isEmpty())
        assertTrue(repositoryHandle.query("SELECT name FROM sqlite_master WHERE name = 'schema_migrations';").isNotEmpty())
        assertFrameworkCannotRead(File(directory, Database.SENSITIVE_FILE))
    }
}
