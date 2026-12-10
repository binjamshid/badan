package net.albayyan.badan.storage

import android.database.Cursor
import net.albayyan.badan.storage.sqlite.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException

/** Host tests use synthetic keys/handles only; no native cipher or Android Keystore operations. */
class SensitiveDatabaseLifecycleTest {
    @get:Rule val temp = TemporaryFolder()
    private class Keys : SensitiveDatabaseKeyStore {
        var generation = 1
        var deletions = 0
        var allowCreate: Boolean? = null
        var failLoad = false
        override fun loadOrCreate(allowCreate: Boolean): ByteArray {
            this.allowCreate = allowCreate
            if (failLoad) throw IOException("synthetic unavailable key")
            return ByteArray(32) { generation.toByte() }
        }
        override fun delete() { deletions++; generation++ }
    }
    private class Files : SensitiveFileOperations {
        var failedDelete: String? = null
        override fun syncFile(file: File) = Unit
        override fun syncDirectory(directory: File) = Unit
        override fun replaceAtomically(candidate: File, original: File): Unit = error("Unexpected migration")
        override fun delete(file: File) {
            if (file.name == failedDelete) throw IOException("synthetic deletion denied")
            check(!file.exists() || file.delete())
        }
    }
    private class Handle(val generation: Int) : SqliteHandle {
        var closed = false
        var writes = 0
        override fun execute(sql: String, args: List<Any?>) { check(!closed); writes++ }
        override fun query(sql: String, args: Array<String>?): Cursor = error("Unused host cursor")
        override fun beginTransaction() { check(!closed) }
        override fun setTransactionSuccessful() = Unit
        override fun endTransaction() = Unit
        override fun close() { closed = true }
    }
    private class Codec : SensitiveMigrationCodec {
        override fun exportEncrypted(source: File, candidate: File, key: ByteArray): Unit = error("Unexpected migration")
        override fun verifyEncrypted(candidate: File, key: ByteArray) = Unit
    }
    private fun fixture(keys: Keys, files: Files, handles: MutableList<Handle>): SensitiveDatabaseStore =
        SensitiveDatabaseStore(temp.root, keys, files, Codec()) { file, key ->
            if (!file.exists()) file.writeBytes(ByteArray(32) { 42 })
            Handle(key[0].toInt()).also { handles += it }
        }
    private fun expectFailure(block: () -> Unit) {
        try { block(); fail("Expected failure") } catch (expected: IOException) {
        } catch (expected: IllegalStateException) { }
    }

    @Test fun `restart loads existing key without permission to replace it`() {
        val keys = Keys()
        val handles = mutableListOf<Handle>()
        val store = fixture(keys, Files(), handles)
        val conn = store.connection()
        assertEquals(true, keys.allowCreate)
        conn.closeHandle()
        conn.reopen()
        assertEquals(false, keys.allowCreate)
        assertEquals(listOf(1, 1), handles.map { it.generation })
        conn.closeHandle()
    }

    @Test fun `key load failure preserves encrypted files and never opens fallback`() {
        val file = temp.newFile("badan_sensitive.db").apply { writeBytes(ByteArray(32) { 43 }) }
        val before = file.readBytes()
        val keys = Keys().apply { failLoad = true }
        val handles = mutableListOf<Handle>()
        expectFailure { fixture(keys, Files(), handles).connection() }
        assertEquals(false, keys.allowCreate)
        assertArrayEquals(before, file.readBytes())
        assertTrue(handles.isEmpty())
        assertEquals(0, keys.deletions)
    }

    @Test fun `purge removes sidecars and candidate before rotating key and retains wrapper`() {
        val keys = Keys()
        val handles = mutableListOf<Handle>()
        val store = fixture(keys, Files(), handles)
        val conn = store.connection()
        val repositoryConnection = conn
        for (suffix in listOf("-wal", "-shm", "-journal", ".cipher-migrating", ".cipher-migrating-wal")) {
            File(temp.root, "badan_sensitive.db$suffix").writeBytes(byteArrayOf(4))
        }
        conn.replaceHandle({ store.purge() }, { conn.execute("synthetic schema") })
        assertSame(conn, repositoryConnection)
        repositoryConnection.execute("synthetic repository write")
        assertTrue(handles.first().closed)
        assertEquals(listOf(1, 2), handles.map { it.generation })
        assertEquals(1, keys.deletions)
        assertEquals(2, handles.last().writes)
        assertFalse(File(temp.root, "badan_sensitive.purging").exists())
        assertFalse(File(temp.root, "badan_sensitive.db-wal").exists())
        assertFalse(File(temp.root, "badan_sensitive.db.cipher-migrating").exists())
        conn.closeHandle()
    }

    @Test fun `failed purge keeps key and closes repositories then restart completes deletion`() {
        val keys = Keys()
        val handles = mutableListOf<Handle>()
        val files = Files().apply { failedDelete = "badan_sensitive.db-wal" }
        val store = fixture(keys, files, handles)
        val conn = store.connection()
        File(temp.root, "badan_sensitive.db-wal").writeBytes(byteArrayOf(9))
        expectFailure { conn.replaceHandle({ store.purge() }, {}) }
        assertEquals(0, keys.deletions)
        assertTrue(File(temp.root, "badan_sensitive.db-wal").exists())
        assertTrue(File(temp.root, "badan_sensitive.purging").exists())
        expectFailure { conn.execute("must remain closed") }
        files.failedDelete = null
        conn.reopen()
        assertEquals(1, keys.deletions)
        assertEquals(2, handles.last().generation)
        assertFalse(File(temp.root, "badan_sensitive.purging").exists())
        conn.closeHandle()
    }
}
