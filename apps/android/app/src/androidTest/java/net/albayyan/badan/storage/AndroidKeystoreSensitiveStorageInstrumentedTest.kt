package net.albayyan.badan.storage

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import net.albayyan.badan.storage.sqlite.DurableSensitiveFileOperations
import net.albayyan.badan.storage.sqlite.KeystoreSensitiveDatabaseKeyStore
import net.albayyan.badan.storage.sqlite.SensitiveDatabaseKeyStore
import net.albayyan.badan.storage.sqlite.SensitiveDatabaseMigrator
import net.albayyan.badan.storage.sqlite.SensitiveDatabaseStore
import net.albayyan.badan.storage.sqlite.SensitiveFileOperations
import net.albayyan.badan.storage.sqlite.SqliteConnection
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID

/** Task-owned emulator acceptance only. Each test creates one random cache directory and uses
 * only its path-derived alias. No production path, existing alias enumeration, account/settings
 * operation or health record is involved. Assertions never render database secrets/key bytes. */
@RunWith(AndroidJUnit4::class)
class AndroidKeystoreSensitiveStorageInstrumentedTest {
    private lateinit var directory: File
    private lateinit var keys: KeystoreSensitiveDatabaseKeyStore
    private val connections = mutableListOf<SqliteConnection>()
    private val secretsToClear = mutableListOf<ByteArray>()
    private val databaseFile: File get() = File(directory, Database.SENSITIVE_FILE)
    private val envelopeFile: File get() = File(directory, "badan_sensitive.key")
    private val purgeMarker: File get() = File(directory, "badan_sensitive.purging")

    @Before fun setUp() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        directory = File(context.cacheDir, "badan_keystore_acceptance_${UUID.randomUUID()}")
        check(directory.mkdir()) { "Fresh acceptance fixture directory could not be created" }
        check(directory.canonicalFile.parentFile == context.cacheDir.canonicalFile)
        keys = KeystoreSensitiveDatabaseKeyStore(directory)
        assertFalse("Fresh fixture must not already own a Keystore alias", platformStore().containsAlias(fixtureAlias()))
    }

    @After fun tearDown() {
        try {
            connections.forEach { it.closeHandle() }
            if (::directory.isInitialized) {
                // No recursive cleanup outside this exact fresh cache directory. Remove owned
                // databases/sidecars first, then the path-scoped wrapping key and envelope.
                directory.listFiles()?.filter { it.name.startsWith(Database.SENSITIVE_FILE) }?.forEach {
                    check(it.isFile && it.delete()) { "Owned acceptance database cleanup failed" }
                }
                if (::keys.isInitialized) keys.delete()
                assertFalse("Owned wrapping alias must be removed", platformStore().containsAlias(fixtureAlias()))
                check(directory.deleteRecursively()) { "Owned acceptance fixture cleanup failed" }
            }
        } finally {
            secretsToClear.forEach { it.fill(0) }
        }
    }

    private fun platformStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private fun fixtureAlias() = "badan.sensitive." + MessageDigest.getInstance("SHA-256")
        .digest(directory.canonicalPath.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
    private fun retain(secret: ByteArray) = secret.also { secretsToClear += it }
    private fun remember(conn: SqliteConnection) = conn.also { connections += it }
    private fun remember(database: Database) = database.also { remember(it.main); remember(it.sensitive) }
    private fun readKey() = retain(keys.loadOrCreate(allowCreate = false))
    private fun writeDurably(file: File, bytes: ByteArray) {
        FileOutputStream(file).use { output -> output.write(bytes); output.fd.sync() }
        DurableSensitiveFileOperations.syncDirectory(directory)
    }
    private fun createEncryptedFixture(): SqliteConnection {
        val conn = remember(SensitiveDatabaseStore(directory, keys).connection())
        conn.execute("CREATE TABLE acceptance_fixture (label TEXT NOT NULL);")
        conn.run("INSERT INTO acceptance_fixture VALUES (?);", listOf("synthetic-keystore-fixture"))
        conn.closeHandle()
        assertFalse(SensitiveDatabaseMigrator.isPlaintext(databaseFile))
        return conn
    }
    private fun assertSyntheticRow(conn: SqliteConnection) {
        assertEquals("synthetic-keystore-fixture",
            conn.query("SELECT label FROM acceptance_fixture;").single().getString("label"))
    }
    private fun expectKeyRejected(block: () -> Unit) {
        var rejected = false
        try { block() }
        catch (expected: GeneralSecurityException) { rejected = true }
        catch (expected: IllegalStateException) { rejected = true }
        assertTrue("Unavailable or invalid envelope must fail closed", rejected)
    }

    @Test fun platformKeystoreReloadsSameDeviceKeyAndReopensEncryptedFixture() {
        val first = retain(keys.loadOrCreate(allowCreate = true))
        assertEquals(32, first.size)
        val envelope = envelopeFile.readBytes()
        assertEquals(61, envelope.size)
        assertFalse("Envelope must not contain the plaintext database secret",
            envelope.asList().windowed(first.size).any { window -> window.toByteArray().contentEquals(first) })
        val wrappingKey = checkNotNull(platformStore().getKey(fixtureAlias(), null))
        assertNull("Platform wrapping key must be non-exportable", wrappingKey.encoded)

        val reloaded = retain(KeystoreSensitiveDatabaseKeyStore(directory).loadOrCreate(allowCreate = false))
        assertTrue("Restart must reload the same database secret", first.contentEquals(reloaded))
        assertTrue("Restart must retain the existing envelope", envelope.contentEquals(envelopeFile.readBytes()))
        createEncryptedFixture()
        val reopened = remember(SensitiveDatabaseStore(directory, KeystoreSensitiveDatabaseKeyStore(directory)).connection())
        assertSyntheticRow(reopened)
    }

    @Test fun corruptedEnvelopeRejectsOpenWithoutDestroyingSyntheticEncryptedDatabase() {
        createEncryptedFixture()
        val beforeDatabase = databaseFile.readBytes()
        val originalEnvelope = envelopeFile.readBytes()
        val corrupted = originalEnvelope.copyOf().apply { this[lastIndex] = (this[lastIndex].toInt() xor 1).toByte() }
        writeDurably(envelopeFile, corrupted)

        expectKeyRejected { remember(SensitiveDatabaseStore(directory, KeystoreSensitiveDatabaseKeyStore(directory)).connection()) }
        assertTrue("Corrupt envelope must not alter the encrypted database", beforeDatabase.contentEquals(databaseFile.readBytes()))
        assertTrue("Failure must not replace the rejected envelope", corrupted.contentEquals(envelopeFile.readBytes()))
        assertTrue(platformStore().containsAlias(fixtureAlias()))
        writeDurably(envelopeFile, originalEnvelope)
        assertSyntheticRow(remember(SensitiveDatabaseStore(directory, keys).connection()))
    }

    @Test fun missingEnvelopeRejectsOpenWithoutReplacingKeyOrDestroyingEncryptedDatabase() {
        createEncryptedFixture()
        val beforeDatabase = databaseFile.readBytes()
        val originalEnvelope = envelopeFile.readBytes()
        assertFalse(File(envelopeFile.path + ".bak").exists())
        assertFalse(File(envelopeFile.path + ".new").exists())
        check(envelopeFile.delete())
        DurableSensitiveFileOperations.syncDirectory(directory)

        expectKeyRejected { remember(SensitiveDatabaseStore(directory, KeystoreSensitiveDatabaseKeyStore(directory)).connection()) }
        assertFalse("Missing envelope must not be silently regenerated", envelopeFile.exists())
        assertTrue("Missing envelope must not alter encrypted data", beforeDatabase.contentEquals(databaseFile.readBytes()))
        assertTrue(platformStore().containsAlias(fixtureAlias()))
        // The saved synthetic envelope still decrypts with the original, unchanged wrapping key.
        writeDurably(envelopeFile, originalEnvelope)
        assertSyntheticRow(remember(SensitiveDatabaseStore(directory, keys).connection()))
    }

    private inner class ObservedKeys : SensitiveDatabaseKeyStore {
        var deletions = 0
        override fun loadOrCreate(allowCreate: Boolean) = keys.loadOrCreate(allowCreate)
        override fun delete() {
            val candidate = SensitiveDatabaseMigrator.candidateFor(databaseFile)
            assertTrue("Delete the key only after its owned database files",
                (SensitiveDatabaseMigrator.databaseFiles(databaseFile) + SensitiveDatabaseMigrator.databaseFiles(candidate))
                    .none { it.exists() })
            keys.delete()
            deletions++
            assertFalse("Purge must delete its Keystore entry before reinitialization", platformStore().containsAlias(fixtureAlias()))
            assertFalse(envelopeFile.exists())
        }
    }

    @Test fun purgeDeletesPlatformKeyRotatesAndReopensSameRepositoryHandle() {
        val observed = ObservedKeys()
        val database = remember(Database(directory, SensitiveDatabaseStore(directory, observed)))
        val repositoryHandle = database.sensitive
        repositoryHandle.execute("CREATE TABLE acceptance_fixture (label TEXT NOT NULL);")
        repositoryHandle.run("INSERT INTO acceptance_fixture VALUES (?);", listOf("synthetic-keystore-fixture"))
        val originalKey = readKey()

        database.purgeSensitiveNamespace()
        assertSame(repositoryHandle, database.sensitive)
        assertEquals(1, observed.deletions)
        assertFalse("Purge must rotate the database secret", originalKey.contentEquals(readKey()))
        assertFalse(purgeMarker.exists())
        assertTrue(repositoryHandle.query("SELECT name FROM sqlite_master WHERE name = 'acceptance_fixture';").isEmpty())
        assertTrue(repositoryHandle.query("SELECT name FROM sqlite_master WHERE name = 'schema_migrations';").isNotEmpty())
        assertFalse(SensitiveDatabaseMigrator.isPlaintext(databaseFile))
        repositoryHandle.closeHandle()
        repositoryHandle.reopen()
        assertTrue(repositoryHandle.query("SELECT name FROM sqlite_master WHERE name = 'schema_migrations';").isNotEmpty())
    }

    private class InterruptedFiles(private val blockedFile: File) : SensitiveFileOperations by DurableSensitiveFileOperations {
        override fun delete(file: File) {
            if (file == blockedFile) throw IOException("Synthetic interruption before candidate deletion")
            DurableSensitiveFileOperations.delete(file)
        }
    }

    @Test fun interruptedPurgeKeepsPlatformKeyUntilRestartFinishesOwnedDeletion() {
        val candidate = SensitiveDatabaseMigrator.candidateFor(databaseFile)
        val observed = ObservedKeys()
        val database = remember(Database(directory,
            SensitiveDatabaseStore(directory, observed, InterruptedFiles(candidate))))
        database.sensitive.execute("CREATE TABLE acceptance_fixture (label TEXT NOT NULL);")
        val originalKey = readKey()
        // Opaque synthetic migration debris, never a plaintext health-data copy.
        writeDurably(candidate, ByteArray(64).also { SecureRandom().nextBytes(it) })

        var interrupted = false
        try { database.purgeSensitiveNamespace() }
        catch (expected: IOException) { interrupted = true }
        assertTrue("Injected interruption must prevent purge completion", interrupted)
        assertEquals(0, observed.deletions)
        assertTrue(candidate.exists())
        assertTrue(purgeMarker.exists())
        assertTrue(platformStore().containsAlias(fixtureAlias()))
        assertTrue("Key must survive while deletion is incomplete", originalKey.contentEquals(readKey()))
        expectKeyRejected { database.sensitive.execute("SELECT 1;") }
        database.main.closeHandle()

        // A fresh production constructor discovers the durable marker before opening/keying.
        val restarted = remember(Database(directory))
        assertFalse(candidate.exists())
        assertFalse(purgeMarker.exists())
        assertFalse("Completed restart recovery must rotate the database secret", originalKey.contentEquals(readKey()))
        assertTrue(restarted.sensitive.query("SELECT name FROM sqlite_master WHERE name = 'acceptance_fixture';").isEmpty())
        assertTrue(restarted.sensitive.query("SELECT name FROM sqlite_master WHERE name = 'schema_migrations';").isNotEmpty())
        assertFalse(SensitiveDatabaseMigrator.isPlaintext(databaseFile))
    }
}
