package net.albayyan.badan.storage.sqlite

import java.io.File
import java.io.FileOutputStream

/** Owns only the sensitive file, encrypted migration candidate and device-protected key.
 * A durable purge marker completes interrupted deletions before any later opening/key creation. */
internal interface SensitiveDatabaseAccess {
    fun connection(): SqliteConnection
    fun purge()
}

internal class SensitiveDatabaseStore(
    private val directory: File,
    private val keys: SensitiveDatabaseKeyStore = KeystoreSensitiveDatabaseKeyStore(directory),
    private val files: SensitiveFileOperations = DurableSensitiveFileOperations,
    private val codec: SensitiveMigrationCodec = SqlCipherMigrationCodec(),
    private val openCipher: (File, ByteArray) -> SqliteHandle = { file, key -> SqlCipherHandle(file, key) },
) : SensitiveDatabaseAccess {
    private val database = File(directory, "badan_sensitive.db")
    private val purgeMarker = File(directory, "badan_sensitive.purging")

    override fun connection(): SqliteConnection = SqliteConnection(database.path) { open() }

    private fun open(): SqliteHandle {
        if (purgeMarker.exists()) finishPurge()
        check(database.exists() || !SensitiveDatabaseMigrator.candidateFor(database).exists()) {
            "Sensitive migration candidate requires recovery; refusing empty replacement"
        }
        check(!database.exists() || database.length() > 0) { "Existing sensitive database is empty; refusing replacement" }
        val key = keys.loadOrCreate(allowCreate = !database.exists() || SensitiveDatabaseMigrator.isPlaintext(database))
        try {
            check(key.size == 32) { "Sensitive database key must be 256 bits" }
            // Persist the key envelope's directory entry before an encrypted page can be written.
            files.syncDirectory(directory)
            SensitiveDatabaseMigrator(codec, files).migrateIfNeeded(database, key)
            return openCipher(database, key)
        } finally { key.fill(0) }
    }

    override fun purge() {
        FileOutputStream(purgeMarker).use { output -> output.write(1); output.fd.sync() }
        files.syncDirectory(directory)
        finishPurge()
    }

    private fun finishPurge() {
        for (file in SensitiveDatabaseMigrator.databaseFiles(database) +
            SensitiveDatabaseMigrator.databaseFiles(SensitiveDatabaseMigrator.candidateFor(database))) files.delete(file)
        files.syncDirectory(directory)
        // Never destroy a key while any of its database files remain, even when deletion fails.
        keys.delete()
        files.syncDirectory(directory)
        files.delete(purgeMarker)
        files.syncDirectory(directory)
    }
}
