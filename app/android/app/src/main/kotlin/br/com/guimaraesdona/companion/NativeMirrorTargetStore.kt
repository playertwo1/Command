package br.com.guimaraesdona.companion

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Contrato de persistência do alvo ativo de espelhamento no lado nativo.
 */
interface MirrorTargetStore {
    fun load(): MirrorTargetConfig?
    fun save(target: MirrorTargetConfig)
    fun clear()
}

/**
 * Armazena metadados do PC alvo em `SharedPreferences` (`MODE_PRIVATE`) e cifra
 * `controlCredential` (e `apiKey`) usando uma chave AES-256-GCM no Android Keystore.
 * Nunca grava `controlCredential` em texto puro.
 */
class AndroidMirrorTargetStore(
    context: Context,
) : MirrorTargetStore {
    private val appContext = context.applicationContext

    companion object {
        private const val PREFS_NAME = "command_notification_mirror_target"
        private const val KEY_BASE_URL = "base_url"
        private const val KEY_CERT_PIN = "control_certificate_pin"
        private const val KEY_ACCEPT_LANGUAGE = "accept_language"
        private const val KEY_ENC_CREDENTIAL = "enc_control_credential"
        private const val KEY_ENC_API_KEY = "enc_api_key"

        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val KEY_ALIAS = "command_notification_mirror_aes_key"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_IV_LENGTH_BYTES = 12
        private const val GCM_TAG_LENGTH_BITS = 128
    }

    private fun prefs() = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    override fun load(): MirrorTargetConfig? {
        val p = prefs()
        val baseUrl = p.getString(KEY_BASE_URL, null)?.trim()
        if (baseUrl.isNullOrEmpty()) return null
        val certPin = p.getString(KEY_CERT_PIN, null)?.trim()?.takeIf { it.isNotEmpty() }
        val acceptLanguage = p.getString(KEY_ACCEPT_LANGUAGE, null)?.trim().orEmpty().ifEmpty { "pt-BR" }
        val credential = p.getString(KEY_ENC_CREDENTIAL, null)?.let(::decryptSafe)
        val apiKey = p.getString(KEY_ENC_API_KEY, null)?.let(::decryptSafe)
        return MirrorTargetConfig(
            baseUrl = baseUrl,
            controlCertificatePin = certPin,
            apiKey = apiKey,
            acceptLanguage = acceptLanguage,
            controlCredential = credential,
        )
    }

    override fun save(target: MirrorTargetConfig) {
        val baseUrl = target.normalizedBaseUrl
        if (baseUrl.isEmpty()) {
            clear()
            return
        }
        val editor = prefs().edit()
            .putString(KEY_BASE_URL, baseUrl)
            .putString(KEY_ACCEPT_LANGUAGE, target.normalizedAcceptLanguage)

        val pin = target.normalizedPin
        if (pin != null) {
            editor.putString(KEY_CERT_PIN, pin)
        } else {
            editor.remove(KEY_CERT_PIN)
        }

        val credential = target.normalizedCredential
        if (credential != null) {
            val encrypted = encryptSafe(credential)
            if (encrypted != null) {
                editor.putString(KEY_ENC_CREDENTIAL, encrypted)
            } else {
                editor.remove(KEY_ENC_CREDENTIAL)
            }
        } else {
            editor.remove(KEY_ENC_CREDENTIAL)
        }

        val apiKey = target.normalizedApiKey
        if (apiKey != null) {
            val encrypted = encryptSafe(apiKey)
            if (encrypted != null) {
                editor.putString(KEY_ENC_API_KEY, encrypted)
            } else {
                editor.remove(KEY_ENC_API_KEY)
            }
        } else {
            editor.remove(KEY_ENC_API_KEY)
        }

        editor.apply()
    }

    override fun clear() {
        prefs().edit().clear().apply()
    }

    private fun getOrCreateKey(): SecretKey {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        val existing = keyStore.getKey(KEY_ALIAS, null) as? SecretKey
        if (existing != null) return existing

        val keyGenerator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        keyGenerator.init(spec)
        return keyGenerator.generateKey()
    }

    private fun encryptSafe(plaintext: String): String? {
        return try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
            val iv = cipher.iv
            val ciphertext = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
            val combined = ByteArray(iv.size + ciphertext.size)
            System.arraycopy(iv, 0, combined, 0, iv.size)
            System.arraycopy(ciphertext, 0, combined, iv.size, ciphertext.size)
            Base64.encodeToString(combined, Base64.NO_WRAP)
        } catch (_: Exception) {
            null
        }
    }

    private fun decryptSafe(encoded: String): String? {
        return try {
            val combined = Base64.decode(encoded, Base64.NO_WRAP)
            if (combined.size <= GCM_IV_LENGTH_BYTES) return null
            val iv = combined.copyOfRange(0, GCM_IV_LENGTH_BYTES)
            val ciphertext = combined.copyOfRange(GCM_IV_LENGTH_BYTES, combined.size)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(
                Cipher.DECRYPT_MODE,
                getOrCreateKey(),
                GCMParameterSpec(GCM_TAG_LENGTH_BITS, iv),
            )
            String(cipher.doFinal(ciphertext), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }
}
