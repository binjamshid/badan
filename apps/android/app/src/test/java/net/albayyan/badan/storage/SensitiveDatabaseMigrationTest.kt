package net.albayyan.badan.storage

import net.albayyan.badan.storage.sqlite.SensitiveDatabaseMigrator
import net.albayyan.badan.storage.sqlite.SensitiveFileOperations
import net.albayyan.badan.storage.sqlite.SensitiveMigrationCodec
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/** Synthetic file/state-machine tests. These do not claim native encryption/Keystore coverage. */
class SensitiveDatabaseMigrationTest {
    @get:Rule val temp = TemporaryFolder()
    private val key = ByteArray(32) { it.toByte() }
    private val plaintext = "SQLite format 3\u0000synthetic-medication-only".toByteArray()
    private val encrypted = ByteArray(64) { (it + 37).toByte() }

    private class LocalFiles : SensitiveFileOperations {
        val events = mutableListOf<String>()
        var failSync = false
        var failReplace = false
        var failAfterReplace = false
        var replaced = false
        override fun syncFile(file: File) {
            events += "sync-file"
            if (failSync) throw IOException("synthetic no-space")
        }
        override fun syncDirectory(directory: File) {
            events += "sync-directory"
            if (replaced && failAfterReplace) throw IOException("synthetic interrupted directory sync")
        }
        override fun replaceAtomically(candidate: File, original: File) {
            events += "replace"
            if (failReplace) throw IOException("synthetic atomic replacement failure")
            Files.move(candidate.toPath(), original.toPath(), StandardCopyOption.ATOMIC_MOVE,
                StandardCopyOption.REPLACE_EXISTING)
            replaced = true
        }
        override fun delete(file: File) { check(!file.exists() || file.delete()) }
    }

    private inner class Codec : SensitiveMigrationCodec {
        var exports = 0
        var failExport = false
        var failVerify = false
        var outputPlaintext = false
        var leaveWal = false
        override fun exportEncrypted(source: File, candidate: File, key: ByteArray) {
            exports++
            assertArrayEquals(plaintext, source.readBytes())
            candidate.writeBytes(if (outputPlaintext) plaintext else encrypted)
            if (leaveWal) File(source.path + "-wal").writeBytes(byteArrayOf(1))
            if (failExport) throw IOException("synthetic interrupted export")
        }
        override fun verifyEncrypted(candidate: File, key: ByteArray) {
            assertArrayEquals(encrypted, candidate.readBytes())
            if (failVerify) throw IOException("synthetic wrong-key verification")
        }
    }

    private fun source() = temp.newFile("badan_sensitive.db").apply { writeBytes(plaintext) }
    private fun expectFailure(block: () -> Unit) {
        try { block(); fail("Expected fail-closed operation") } catch (expected: IOException) {
            // Synthetic I/O fault.
        } catch (expected: IllegalStateException) {
            // Validation must stop installation.
        }
    }

    @Test fun `migration validates and syncs before atomic installation`() {
        val source = source()
        val files = LocalFiles()
        val codec = Codec()
        SensitiveDatabaseMigrator(codec, files).migrateIfNeeded(source, key)
        assertArrayEquals(encrypted, source.readBytes())
        assertFalse(SensitiveDatabaseMigrator.isPlaintext(source))
        assertEquals(listOf("sync-file", "sync-file", "sync-directory", "replace", "sync-directory"), files.events)
        assertEquals(1, codec.exports)
    }

    @Test fun `process interruption during export leaves original and restart retries`() {
        val source = source()
        val codec = Codec().apply { failExport = true }
        val migrator = SensitiveDatabaseMigrator(codec, LocalFiles())
        expectFailure { migrator.migrateIfNeeded(source, key) }
        assertArrayEquals(plaintext, source.readBytes())
        assertTrue(SensitiveDatabaseMigrator.candidateFor(source).exists())
        codec.failExport = false
        migrator.migrateIfNeeded(source, key)
        assertArrayEquals(encrypted, source.readBytes())
        assertEquals(2, codec.exports)
    }

    @Test fun `wrong-key verification never replaces or destroys original`() {
        val source = source()
        val files = LocalFiles()
        expectFailure { SensitiveDatabaseMigrator(Codec().apply { failVerify = true }, files)
            .migrateIfNeeded(source, key) }
        assertArrayEquals(plaintext, source.readBytes())
        assertFalse(files.replaced)
    }

    @Test fun `disk exhaustion before replacement leaves original intact`() {
        val source = source()
        val files = LocalFiles().apply { failSync = true }
        expectFailure { SensitiveDatabaseMigrator(Codec(), files).migrateIfNeeded(source, key) }
        assertArrayEquals(plaintext, source.readBytes())
        assertFalse(files.replaced)
    }

    @Test fun `failed atomic replacement retains both recoverable files`() {
        val source = source()
        val files = LocalFiles().apply { failReplace = true }
        expectFailure { SensitiveDatabaseMigrator(Codec(), files).migrateIfNeeded(source, key) }
        assertArrayEquals(plaintext, source.readBytes())
        assertArrayEquals(encrypted, SensitiveDatabaseMigrator.candidateFor(source).readBytes())
    }

    @Test fun `interruption after atomic replacement restarts on encrypted original`() {
        val source = source()
        val codec = Codec()
        val files = LocalFiles().apply { failAfterReplace = true }
        expectFailure { SensitiveDatabaseMigrator(codec, files).migrateIfNeeded(source, key) }
        assertArrayEquals(encrypted, source.readBytes())
        SensitiveDatabaseMigrator(codec, LocalFiles()).migrateIfNeeded(source, key)
        assertEquals(1, codec.exports)
    }

    @Test fun `plaintext output and unsettled legacy WAL prevent installation`() {
        val source = source()
        val files = LocalFiles()
        expectFailure { SensitiveDatabaseMigrator(Codec().apply { outputPlaintext = true }, files)
            .migrateIfNeeded(source, key) }
        assertArrayEquals(plaintext, source.readBytes())
        assertFalse(SensitiveDatabaseMigrator.candidateFor(source).exists())
        expectFailure { SensitiveDatabaseMigrator(Codec().apply { leaveWal = true }, files)
            .migrateIfNeeded(source, key) }
        assertArrayEquals(plaintext, source.readBytes())
        assertFalse(files.replaced)
    }

    @Test fun `encrypted unknown-key file is never treated as plaintext`() {
        val source = temp.newFile("foreign.db").apply { writeBytes(encrypted) }
        val codec = Codec()
        SensitiveDatabaseMigrator(codec, LocalFiles()).migrateIfNeeded(source, key)
        assertArrayEquals(encrypted, source.readBytes())
        assertEquals(0, codec.exports)
    }
}
