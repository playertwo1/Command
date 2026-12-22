package br.com.guimaraesdona.companion

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import androidx.core.content.ContextCompat

/**
 * Armazena a configuração opt-in de pausa de áudio do PC durante ligações no Android.
 * Desativado por padrão; nunca lê nem persiste números de telefone, contatos ou registros de chamadas.
 */
object CallAudioConfigStore {
    private const val PREFS_NAME = "command_call_audio"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_TRIGGER = "trigger"
    private const val KEY_PAUSE_MEDIA = "pause_media"
    private const val KEY_MUTE_SYSTEM_AUDIO = "mute_system_audio"
    private const val KEY_AUTO_RESUME = "auto_resume"

    const val TRIGGER_RINGING = "ringing"
    const val TRIGGER_ANSWERED = "answered"

    data class Config(
        val enabled: Boolean,
        val trigger: String,
        val pauseMedia: Boolean,
        val muteSystemAudio: Boolean,
        val autoResume: Boolean,
    ) {
        fun toMap(): Map<String, Any> = mapOf(
            "enabled" to enabled,
            "trigger" to trigger,
            "pauseMedia" to pauseMedia,
            "muteSystemAudio" to muteSystemAudio,
            "autoResume" to autoResume,
        )
    }

    fun getConfig(context: Context): Config {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val rawTrigger = prefs.getString(KEY_TRIGGER, TRIGGER_RINGING)
        val trigger = if (rawTrigger == TRIGGER_ANSWERED) TRIGGER_ANSWERED else TRIGGER_RINGING
        return Config(
            enabled = prefs.getBoolean(KEY_ENABLED, false),
            trigger = trigger,
            pauseMedia = prefs.getBoolean(KEY_PAUSE_MEDIA, true),
            muteSystemAudio = prefs.getBoolean(KEY_MUTE_SYSTEM_AUDIO, false),
            autoResume = prefs.getBoolean(KEY_AUTO_RESUME, true),
        )
    }

    fun isEnabled(context: Context): Boolean = getConfig(context).enabled

    fun saveConfig(
        context: Context,
        enabled: Boolean,
        trigger: String,
        pauseMedia: Boolean,
        muteSystemAudio: Boolean,
        autoResume: Boolean,
    ) {
        val normalizedTrigger = if (trigger.equals(TRIGGER_ANSWERED, ignoreCase = true)) {
            TRIGGER_ANSWERED
        } else {
            TRIGGER_RINGING
        }
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_ENABLED, enabled)
            .putString(KEY_TRIGGER, normalizedTrigger)
            .putBoolean(KEY_PAUSE_MEDIA, pauseMedia)
            .putBoolean(KEY_MUTE_SYSTEM_AUDIO, muteSystemAudio)
            .putBoolean(KEY_AUTO_RESUME, autoResume)
            .apply()
    }

    fun isPermissionGranted(context: Context): Boolean {
        return try {
            ContextCompat.checkSelfPermission(
                context.applicationContext,
                Manifest.permission.READ_PHONE_STATE,
            ) == PackageManager.PERMISSION_GRANTED
        } catch (_: Exception) {
            false
        }
    }
}
