package net.albayyan.badan.storage

import net.albayyan.badan.storage.sqlite.SensitiveDatabaseAccess
import net.albayyan.badan.storage.sqlite.SensitiveDatabaseMigrator
import net.albayyan.badan.storage.sqlite.SqliteConnection
import java.io.File

/** Repository integration fixtures only. Production Database(File) always selects SQLCipher. */
internal object SyntheticDatabaseFixture {
    fun create(directory: File): Database = Database(directory, object : SensitiveDatabaseAccess {
        private val file = File(directory, Database.SENSITIVE_FILE)
        override fun connection() = SqliteConnection(file.path)
        override fun purge() {
            for (owned in SensitiveDatabaseMigrator.databaseFiles(file)) {
                check(!owned.exists() || owned.delete())
            }
        }
    })
}
