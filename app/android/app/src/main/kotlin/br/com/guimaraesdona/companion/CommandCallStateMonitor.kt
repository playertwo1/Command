package br.com.guimaraesdona.companion

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.telephony.TelephonyCallback
import android.telephony.TelephonyManager
import androidx.annotation.RequiresApi
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * Monitora mudanças de estado de ligação (`ringing`, `offhook`, `idle`) usando
 * `TelephonyCallback.CallStateListener` no Android 12+ (API 31+) enquanto o app
 * está ativo e deduplica transições recebidas junto com `CommandPhoneStateReceiver`.
 *
 * Privacidade: nunca lê, registra ou transmite números de telefone, contatos ou áudio.
 */
object CommandCallStateMonitor {
    private const val DEDUPE_WINDOW_MS = 1_500L

    private val lock = Any()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var foregroundListener: ((Map<String, Any>) -> Unit)? = null
    private var registeredCallback: Any? = null
    private var registeredTelephonyManager: TelephonyManager? = null
    private var lastState: String? = null
    private var lastEventTimeMs: Long = 0L

    fun setForegroundListener(listener: ((Map<String, Any>) -> Unit)?) {
        synchronized(lock) {
            foregroundListener = listener
        }
    }

    /**
     * Sincroniza o registro de `TelephonyCallback` (API 31+) com o estado atual de opt-in
     * e permissão `READ_PHONE_STATE`. Em caso de revogação, desregistra sem erro.
     */
    fun sync(context: Context) {
        val appContext = context.applicationContext
        val shouldListen = CallAudioConfigStore.isEnabled(appContext) &&
            CallAudioConfigStore.isPermissionGranted(appContext)

        if (!shouldListen) {
            unregister()
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            registerApi31(appContext)
        }
    }

    fun unregister() {
        synchronized(lock) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val tm = registeredTelephonyManager
                val cb = registeredCallback as? TelephonyCallback
                if (tm != null && cb != null) {
                    try {
                        tm.unregisterTelephonyCallback(cb)
                    } catch (_: Exception) {
                        // Degradação graciosa caso o serviço já tenha sido desconectado.
                    }
                }
            }
            registeredCallback = null
            registeredTelephonyManager = null
        }
    }

    @RequiresApi(Build.VERSION_CODES.S)
    private fun registerApi31(appContext: Context) {
        synchronized(lock) {
            if (registeredCallback != null) return
            try {
                val tm = appContext.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
                    ?: return
                val callback = object : TelephonyCallback(), TelephonyCallback.CallStateListener {
                    override fun onCallStateChanged(state: Int) {
                        val normalized = when (state) {
                            TelephonyManager.CALL_STATE_RINGING -> "ringing"
                            TelephonyManager.CALL_STATE_OFFHOOK -> "offhook"
                            TelephonyManager.CALL_STATE_IDLE -> "idle"
                            else -> return
                        }
                        onCallStateChanged(appContext, normalized)
                    }
                }
                tm.registerTelephonyCallback(appContext.mainExecutor, callback)
                registeredTelephonyManager = tm
                registeredCallback = callback
            } catch (_: SecurityException) {
                // Permissão revogada entre a checagem e o registro.
                registeredCallback = null
                registeredTelephonyManager = null
            } catch (_: Exception) {
                registeredCallback = null
                registeredTelephonyManager = null
            }
        }
    }

    fun onCallStateChanged(context: Context, normalizedState: String) {
        val appContext = context.applicationContext
        if (normalizedState != "ringing" &&
            normalizedState != "offhook" &&
            normalizedState != "idle"
        ) {
            return
        }

        val config = CallAudioConfigStore.getConfig(appContext)
        if (!config.enabled || !CallAudioConfigStore.isPermissionGranted(appContext)) {
            unregister()
            return
        }

        // Sem rede ativa: evita acordar o motor Flutter à toa.
        if (!isNetworkAvailable(appContext)) {
            return
        }

        val nowMs = System.currentTimeMillis()
        val listener: ((Map<String, Any>) -> Unit)?
        synchronized(lock) {
            if (lastState == normalizedState && nowMs - lastEventTimeMs < DEDUPE_WINDOW_MS) {
                return
            }
            // Ignora emissão inicial de idle logo ao registrar o callback quando não houve ligação.
            if (lastState == null && normalizedState == "idle") {
                lastState = normalizedState
                lastEventTimeMs = nowMs
                return
            }
            lastState = normalizedState
            lastEventTimeMs = nowMs
            listener = foregroundListener
        }

        val payload = mapOf<String, Any>(
            "state" to normalizedState,
            "trigger" to config.trigger,
            "pauseMedia" to config.pauseMedia,
            "muteSystemAudio" to config.muteSystemAudio,
            "autoResume" to config.autoResume,
            "timestamp" to formatUtcIso8601(nowMs),
            "eventTimeMs" to nowMs,
        )

        if (listener != null) {
            mainHandler.post { listener(payload) }
        } else {
            BackgroundFlutterBridge.forwardCallState(appContext, payload)
        }
    }

    private fun isNetworkAvailable(context: Context): Boolean {
        return try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val network = cm.activeNetwork ?: return false
                val caps = cm.getNetworkCapabilities(network) ?: return false
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) ||
                    caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            } else {
                @Suppress("DEPRECATION")
                cm.activeNetworkInfo?.isConnected == true
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun formatUtcIso8601(epochMs: Long): String {
        val formatter = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
        formatter.timeZone = TimeZone.getTimeZone("UTC")
        return formatter.format(Date(epochMs))
    }
}
