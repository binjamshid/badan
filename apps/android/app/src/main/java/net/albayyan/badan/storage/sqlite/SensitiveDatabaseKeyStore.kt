package net.albayyan.badan.storage.sqlite

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal interface SensitiveDatabaseKeyStore {
    /** Never mint a replacement for an existing encrypted database whose key was lost. */
    fun loadOrCreate(allowCreate: Boolean): ByteArray
    fun delete()
}

/** D-23/D-39. The 256-bit random database secret is stored only as an AES-GCM envelope.
 * Its non-exportable wrapping key lives in this application's Android Keystore (device/user
 * scoped). It needs no account, user password or network. OS/key invalidation fails closed. */
internal class KeystoreSensitiveDatabaseKeyStore(directory: File) : SensitiveDatabaseKeyStore {
    private val envelope = AtomicFile(File(directory, "badan_sensitive.key"))
    private val alias = "badan.sensitive." + MessageDigest.getInstance("SHA-256")
        .digest(directory.canonicalPath.toByteArray(Charsets.UTF_8))
        .joinToString("") { "%02x".format(it) }
    private val aad = alias.toByteArray(Charsets.UTF_8)

    @Synchronized
    override fun loadOrCreate(allowCreate: Boolean): ByteArray {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        if (envelope.baseFile.exists() || File(envelope.baseFile.path + ".bak").exists()) {
            val wrappingKey = store.getKey(alias, null) as? SecretKey
                ?: error("Sensitive database wrapping key is unavailable")
            // Fixed, bounded envelope: version + 12-byte IV + 32-byte key + 16-byte GCM tag.
            val bytes = envelope.openRead().use { input ->
                val result = ByteArray(61)
                var offset = 0
                while (offset < result.size) {
                    val count = input.read(result, offset, result.size - offset)
                    check(count > 0) { "Sensitive database key envelope is incomplete" }
                    offset += count
                }
                check(input.read() == -1 && result[0] == 1.toByte()) { "Invalid sensitive key envelope" }
                result
            }
            return Cipher.getInstance("AES/GCM/NoPadding").run {
                init(Cipher.DECRYPT_MODE, wrappingKey, GCMParameterSpec(128, bytes.copyOfRange(1, 13)))
                updateAAD(aad)
                doFinal(bytes.copyOfRange(13, bytes.size)).also {
                    check(it.size == 32) { "Invalid sensitive database key size" }
                }
            }
        }
        check(allowCreate) { "Sensitive database key is missing; encrypted data was preserved" }
        val wrappingKey = (store.getKey(alias, null) as? SecretKey) ?: KeyGenerator
            .getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
                init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setKeySize(256)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setRandomizedEncryptionRequired(true)
                    .build())
                generateKey()
            }
        val databaseKey = ByteArray(32).also { SecureRandom().nextBytes(it) }
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
                init(Cipher.ENCRYPT_MODE, wrappingKey)
                updateAAD(aad)
            }
            val encrypted = cipher.doFinal(databaseKey)
            check(cipher.iv.size == 12) { "Unsupported sensitive key IV" }
            val output = envelope.startWrite()
            try {
                output.write(byteArrayOf(1) + cipher.iv + encrypted)
                envelope.finishWrite(output)
            } catch (failure: Throwable) { envelope.failWrite(output); throw failure }
            return databaseKey
        } catch (failure: Throwable) { databaseKey.fill(0); throw failure }
    }

    @Synchronized
    override fun delete() {
        // Called only after every database, candidate and sidecar has been durably removed.
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        store.deleteEntry(alias)
        envelope.delete()
        check(!envelope.baseFile.exists() && !File(envelope.baseFile.path + ".bak").exists() &&
            !File(envelope.baseFile.path + ".new").exists()) { "Sensitive key envelope deletion failed" }
    }
}
