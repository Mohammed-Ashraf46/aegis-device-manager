package com.aegis.device_app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Native (Kotlin) implementation of the vault container decryption so that
 * `vault_files` works even when the Flutter UI engine is closed.
 *
 * Container format (mirrors `vault_crypto.dart`):
 *  - v1: "AEGV" | version=1 | keyVersion | nonceLen(12) | nonce(12) | tag(16) | ciphertext
 *        AAD = "AEGV" || 1 || keyVersion
 *  - v2: "AEGV" | version=2 | keyVersion | nonceLen(12) | reserved(0) | chunkSize(u32 BE)
 *        then chunks: plainLen(u32 BE) | flags(1) | nonce(12) | tag(16) | ciphertext
 *        AAD = "AEGV" || 2 || keyVersion || u64BE(chunkIndex) || flags
 */
object VaultDecryptor {

    private val MAGIC = byteArrayOf(0x41, 0x45, 0x47, 0x56) // "AEGV"
    private const val NONCE_LENGTH = 12
    private const val MAC_LENGTH = 16
    private const val V1_HEADER_LENGTH = 4 + 1 + 1 + 1 + NONCE_LENGTH + MAC_LENGTH // 35

    /** Returns the raw vault key bytes, or null when none is stored. */
    fun readAccessibleKey(ctx: Context): ByteArray? {
        // 1) Copy saved by Dart into the engine SharedPreferences (latest path).
        val saved = EngineStore.vaultKey(ctx)
        if (saved.isNotEmpty()) {
            try {
                return Base64.decode(saved, Base64.NO_WRAP)
            } catch (_: Exception) {
            }
        }
        // 2) Legacy path: the key lives in flutter_secure_storage's encrypted
        //    SharedPreferences ("FlutterSecureStorage"). Reading it directly
        //    lets existing devices work without opening the app first.
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
            try {
                val spec = KeyGenParameterSpec.Builder(
                    MasterKey.DEFAULT_MASTER_KEY_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
                )
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setKeySize(256)
                    .build()
                val masterKey = MasterKey.Builder(ctx).setKeyGenParameterSpec(spec).build()
                val prefs = EncryptedSharedPreferences.create(
                    ctx,
                    "FlutterSecureStorage",
                    masterKey,
                    EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                    EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
                )
                // flutter_secure_storage prefixes keys with a constant.
                val stored = prefs.getString(
                    "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIHNlY3VyZSBzdG9yYWdlCg_aegis.vault.accessKey",
                    null,
                )
                if (stored != null && stored.isNotEmpty()) {
                    val decoded = Base64.decode(stored, Base64.NO_WRAP)
                    if (decoded.isNotEmpty()) return decoded
                }
            } catch (_: Exception) {
            }
        }
        return null
    }

    /**
     * Decrypts a `.aegv` container (v1 or v2). Returns null on any error
     * (wrong key, tampered, unsupported version…).
     */
    fun decrypt(container: ByteArray, key: ByteArray): ByteArray? {
        return try {
            if (container.size < 7) return null
            for (i in 0 until 4) if (container[i] != MAGIC[i]) return null
            val ver = container[4].toInt() and 0xFF
            when (ver) {
                1 -> decryptV1(container, key)
                2 -> decryptV2(container, key)
                else -> null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun decryptV1(container: ByteArray, key: ByteArray): ByteArray? {
        if (container.size < V1_HEADER_LENGTH) return null
        val keyVersion = container[5].toInt() and 0xFF
        val nonceLen = container[6].toInt() and 0xFF
        if (nonceLen != NONCE_LENGTH) return null
        val nonce = container.copyOfRange(7, 7 + NONCE_LENGTH)
        val tag = container.copyOfRange(7 + NONCE_LENGTH, 7 + NONCE_LENGTH + MAC_LENGTH)
        val cipher = container.copyOfRange(V1_HEADER_LENGTH, container.size)
        val aad = ByteArray(6)
        System.arraycopy(MAGIC, 0, aad, 0, 4)
        aad[4] = 1
        aad[5] = keyVersion.toByte()
        return gcmDecrypt(key, nonce, tag, cipher, aad)
    }

    private fun decryptV2(container: ByteArray, key: ByteArray): ByteArray? {
        if (container.size < 12) return null
        val keyVersion = container[5].toInt() and 0xFF
        val nonceLen = container[6].toInt() and 0xFF
        if (nonceLen != NONCE_LENGTH) return null
        val chunkSize = readU32(container, 8)
        if (chunkSize <= 0) return null
        val out = java.io.ByteArrayOutputStream()
        var offset = 12
        var chunkIndex = 0
        var sawFinal = false
        while (offset < container.size) {
            if (offset + 4 + 1 + NONCE_LENGTH + MAC_LENGTH > container.size) return null
            val plainLen = readU32(container, offset)
            if (plainLen < 0 || plainLen > chunkSize) return null
            val flags = container[offset + 4]
            val nonceStart = offset + 5
            val macStart = nonceStart + NONCE_LENGTH
            val dataStart = macStart + MAC_LENGTH
            if (dataStart + plainLen > container.size) return null
            val nonce = container.copyOfRange(nonceStart, macStart)
            val tag = container.copyOfRange(macStart, dataStart)
            val cipher = container.copyOfRange(dataStart, dataStart + plainLen)
            val aad = aadV2(keyVersion, chunkIndex, flags.toInt() and 0xFF)
            val clear = gcmDecrypt(key, nonce, tag, cipher, aad) ?: return null
            out.write(clear)
            offset = dataStart + plainLen
            chunkIndex++
            if ((flags.toInt() and 0x01) != 0) {
                sawFinal = true
                if (offset != container.size) return null
                break
            }
        }
        if (!sawFinal) return null
        return out.toByteArray()
    }

    private fun aadV2(keyVersion: Int, chunkIndex: Int, flags: Int): ByteArray {
        val out = ByteArray(15)
        System.arraycopy(MAGIC, 0, out, 0, 4)
        out[4] = 2
        out[5] = keyVersion.toByte()
        var idx = chunkIndex.toLong()
        for (i in 13 downTo 6) {
            out[i] = (idx and 0xFF).toByte()
            idx = idx ushr 8
        }
        out[14] = flags.toByte()
        return out
    }

    private fun gcmDecrypt(
        key: ByteArray,
        nonce: ByteArray,
        tag: ByteArray,
        cipherText: ByteArray,
        aad: ByteArray,
    ): ByteArray? {
        return try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            val spec = SecretKeySpec(key, "AES")
            cipher.init(Cipher.DECRYPT_MODE, spec, GCMParameterSpec(128, nonce))
            cipher.updateAAD(aad)
            val input = ByteArray(cipherText.size + tag.size)
            System.arraycopy(cipherText, 0, input, 0, cipherText.size)
            System.arraycopy(tag, 0, input, cipherText.size, tag.size)
            cipher.doFinal(input)
        } catch (_: Exception) {
            null
        }
    }

    private fun readU32(bytes: ByteArray, offset: Int): Int {
        return ((bytes[offset].toInt() and 0xFF) shl 24) or
            ((bytes[offset + 1].toInt() and 0xFF) shl 16) or
            ((bytes[offset + 2].toInt() and 0xFF) shl 8) or
            (bytes[offset + 3].toInt() and 0xFF)
    }
}