package net.albayyan.badan.storage.sqlite

import android.system.Os
import android.system.OsConstants
import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption

internal interface SensitiveMigrationCodec {
    /** Checkpoint legacy WAL and close it before export. Original remains recoverable on failure. */
    fun exportEncrypted(source: File, candidate: File, key: ByteArray)
    fun verifyEncrypted(candidate: File, key: ByteArray)
}

internal interface SensitiveFileOperations {
    fun syncFile(file: File)
    fun syncDirectory(directory: File)
    fun replaceAtomically(candidate: File, original: File)
    fun delete(file: File)
}

internal object DurableSensitiveFileOperations : SensitiveFileOperations {
    override fun syncFile(file: File) { FileOutputStream(file, true).use { it.fd.sync() } }
    override fun syncDirectory(directory: File) {
        // O_DIRECTORY is not exposed by Android's public SDK stubs. Linux/Android permit a
        // read-only directory descriptor, which is sufficient for fsync of its entries.
        check(directory.isDirectory) { "Sensitive storage directory is unavailable" }
        val fd = Os.open(directory.path, OsConstants.O_RDONLY, 0)
        try { Os.fsync(fd) } finally { Os.close(fd) }
    }
    override fun replaceAtomically(candidate: File, original: File) {
        // Same-directory POSIX atomic replacement; do not implement this as delete + rename.
        Files.move(candidate.toPath(), original.toPath(), StandardCopyOption.ATOMIC_MOVE,
            StandardCopyOption.REPLACE_EXISTING)
    }
    override fun delete(file: File) {
        check(!file.exists() || file.delete()) { "Sensitive storage deletion failed" }
    }
}

/** No in-place rekey and no temporary plaintext copies. The original is retained until the
 * independently verified encrypted candidate is fsynced and atomically installed. The codec
 * settles the original WAL first, so no stale plaintext WAL can accompany the replacement.
 * Restart discards incomplete encrypted candidates and exports again from the original. */
internal class SensitiveDatabaseMigrator(
    private val codec: SensitiveMigrationCodec,
    private val files: SensitiveFileOperations = DurableSensitiveFileOperations,
) {
    fun migrateIfNeeded(original: File, key: ByteArray) {
        val candidate = candidateFor(original)
        // Fixed owned candidate name makes interrupted exports recoverable without scanning or
        // deleting unrelated files. After an atomic swap the original is already encrypted.
        if (!isPlaintext(original)) return
        for (file in databaseFiles(candidate)) files.delete(file)
        codec.exportEncrypted(original, candidate, key)
        if (isPlaintext(candidate)) {
            // Defense in depth for a codec/configuration error: never retain an additional
            // plaintext output. The original remains untouched and the open still fails closed.
            for (file in databaseFiles(candidate)) files.delete(file)
            files.syncDirectory(original.parentFile!!)
            error("Migration candidate is not encrypted")
        }
        check(candidate.length() > 0) { "Migration candidate is empty" }
        codec.verifyEncrypted(candidate, key)
        check(databaseFiles(original).drop(1).none { it.exists() }) { "Legacy database sidecars remain" }
        check(databaseFiles(candidate).drop(1).none { it.exists() }) { "Migration candidate sidecars remain" }
        files.syncFile(original) // Persist the settled legacy checkpoint before any replacement.
        files.syncFile(candidate)
        files.syncDirectory(original.parentFile!!)
        // Do not clean up a verified candidate when replacement/fsync throws: either original
        // or candidate remains recoverable. An ambiguous filesystem outcome is never a fallback.
        files.replaceAtomically(candidate, original)
        files.syncDirectory(original.parentFile!!)
    }

    companion object {
        fun candidateFor(original: File) = File(original.path + ".cipher-migrating")
        fun databaseFiles(file: File) = listOf("", "-wal", "-shm", "-journal").map { File(file.path + it) }
        fun isPlaintext(file: File): Boolean {
            if (!file.exists() || file.length() < 16) return false
            return file.inputStream().use { input ->
                val header = ByteArray(16)
                input.read(header) == 16 && header.contentEquals("SQLite format 3\u0000".toByteArray(Charsets.US_ASCII))
            }
        }
    }
}
