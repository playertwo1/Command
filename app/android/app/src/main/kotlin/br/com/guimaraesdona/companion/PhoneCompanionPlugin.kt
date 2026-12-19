package br.com.guimaraesdona.companion

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * BroadcastReceiver invocado pelo botão "Parar alarme" na notificação do Find Phone.
 */
class PhoneCompanionStopRingReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action == PhoneCompanionPlugin.ACTION_STOP_RING) {
            PhoneCompanionPlugin.stopActiveRing(context)
        }
    }
}

/**
 * Ponte nativa Android para bateria do celular (event-driven via ACTION_BATTERY_CHANGED)
 * e alarme Find Phone (MediaPlayer com USAGE_ALARM no STREAM_ALARM em volume máximo,
 * restauração do volume anterior, timeout de 60s e notificação com botão de parada).
 */
class PhoneCompanionPlugin(
    context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        const val METHOD_CHANNEL = "command/phone_companion"
        const val BATTERY_EVENT_CHANNEL = "command/phone_companion/battery"
        const val ACTION_STOP_RING = "br.com.guimaraesdona.companion.ACTION_STOP_RING"

        private const val NOTIFICATION_CHANNEL_ID = "command_find_phone"
        private const val NOTIFICATION_ID = 7574
        private const val AUTO_STOP_TIMEOUT_MS = 60_000L

        @Volatile
        private var activeInstance: PhoneCompanionPlugin? = null

        fun stopActiveRing(context: Context) {
            val instance = activeInstance
            if (instance != null) {
                instance.stopRing()
            } else {
                val nm = context.applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                nm?.cancel(NOTIFICATION_ID)
            }
        }
    }

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val batteryEventChannel = EventChannel(messenger, BATTERY_EVENT_CHANNEL)

    private var batterySink: EventChannel.EventSink? = null
    private var batteryReceiver: BroadcastReceiver? = null
    private var lastBatteryPercent: Int? = null
    private var lastBatteryCharging: Boolean? = null

    private var mediaPlayer: MediaPlayer? = null
    private var previousAlarmVolume: Int? = null
    @Volatile
    private var ringing: Boolean = false

    private val autoStopRunnable = Runnable {
        stopRing()
    }

    init {
        activeInstance = this
        methodChannel.setMethodCallHandler(this)
        batteryEventChannel.setStreamHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startRing" -> {
                startRing()
                result.success(true)
            }
            "stopRing" -> {
                stopRing()
                result.success(true)
            }
            "isRinging" -> {
                result.success(ringing)
            }
            "getBattery" -> {
                result.success(readCurrentBattery())
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        batterySink = events
        lastBatteryPercent = null
        lastBatteryCharging = null
        unregisterBatteryReceiver()

        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                emitBatteryIfChanged(intent)
            }
        }
        batteryReceiver = receiver

        val filter = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        val stickyIntent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            appContext.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            appContext.registerReceiver(receiver, filter)
        }
        if (stickyIntent != null) {
            emitBatteryIfChanged(stickyIntent)
        }
    }

    override fun onCancel(arguments: Any?) {
        unregisterBatteryReceiver()
        batterySink = null
    }

    private fun unregisterBatteryReceiver() {
        val receiver = batteryReceiver ?: return
        batteryReceiver = null
        try {
            appContext.unregisterReceiver(receiver)
        } catch (_: IllegalArgumentException) {
            // Já estava desregistrado.
        }
    }

    private fun readCurrentBattery(): Map<String, Any>? {
        val filter = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        val stickyIntent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            appContext.registerReceiver(null, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            appContext.registerReceiver(null, filter)
        }
        return stickyIntent?.let(::extractBatteryPayload)
    }

    private fun emitBatteryIfChanged(intent: Intent) {
        val payload = extractBatteryPayload(intent) ?: return
        val percent = payload["percent"] as Int
        val isCharging = payload["isCharging"] as Boolean

        if (percent == lastBatteryPercent && isCharging == lastBatteryCharging) {
            return
        }
        lastBatteryPercent = percent
        lastBatteryCharging = isCharging

        mainHandler.post {
            batterySink?.success(payload)
        }
    }

    private fun extractBatteryPayload(intent: Intent): Map<String, Any>? {
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        if (level < 0 || scale <= 0) return null

        val percent = ((level * 100) / scale).coerceIn(0, 100)
        val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
        val plugged = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0)
        val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL ||
            plugged != 0
        return mapOf(
            "percent" to percent,
            "isCharging" to isCharging,
        )
    }

    fun startRing() {
        mainHandler.post {
            if (ringing) {
                return@post
            }

            val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            if (audioManager != null) {
                previousAlarmVolume = audioManager.getStreamVolume(AudioManager.STREAM_ALARM)
                val maxVolume = audioManager.getStreamMaxVolume(AudioManager.STREAM_ALARM)
                try {
                    audioManager.setStreamVolume(AudioManager.STREAM_ALARM, maxVolume, 0)
                } catch (_: SecurityException) {
                    // Dispositivo pode restringir ajuste de volume por política de Não Perturbe.
                }
            }

            val alarmUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)

            if (alarmUri != null) {
                try {
                    val player = MediaPlayer().apply {
                        setAudioAttributes(
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_ALARM)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                                .build()
                        )
                        isLooping = true
                        setDataSource(appContext, alarmUri)
                        prepare()
                        start()
                    }
                    mediaPlayer = player
                } catch (_: Exception) {
                    restoreAlarmVolume()
                }
            }

            ringing = true
            showRingNotification()
            mainHandler.removeCallbacks(autoStopRunnable)
            mainHandler.postDelayed(autoStopRunnable, AUTO_STOP_TIMEOUT_MS)
            notifyRingStateChanged(true)
        }
    }

    fun stopRing() {
        mainHandler.post {
            mainHandler.removeCallbacks(autoStopRunnable)

            val player = mediaPlayer
            mediaPlayer = null
            if (player != null) {
                try {
                    if (player.isPlaying) {
                        player.stop()
                    }
                } catch (_: IllegalStateException) {
                }
                try {
                    player.release()
                } catch (_: Exception) {
                }
            }

            restoreAlarmVolume()
            cancelRingNotification()

            val wasRinging = ringing
            ringing = false
            if (wasRinging) {
                notifyRingStateChanged(false)
            }
        }
    }

    private fun restoreAlarmVolume() {
        val savedVolume = previousAlarmVolume ?: return
        previousAlarmVolume = null
        val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        try {
            audioManager.setStreamVolume(AudioManager.STREAM_ALARM, savedVolume, 0)
        } catch (_: SecurityException) {
        }
    }

    private fun showRingNotification() {
        val nm = appContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                NOTIFICATION_CHANNEL_ID,
                appContext.getString(R.string.find_phone_channel_name),
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = appContext.getString(R.string.find_phone_channel_description)
                setSound(null, null)
            }
            nm.createNotificationChannel(channel)
        }

        val stopIntent = Intent(appContext, PhoneCompanionStopRingReceiver::class.java).apply {
            action = ACTION_STOP_RING
        }
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val stopPendingIntent = PendingIntent.getBroadcast(appContext, 0, stopIntent, pendingFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(appContext, NOTIFICATION_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(appContext)
                .setPriority(Notification.PRIORITY_HIGH)
        }

        @Suppress("DEPRECATION")
        val notification = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(appContext.getString(R.string.find_phone_notification_title))
            .setContentText(appContext.getString(R.string.find_phone_notification_body))
            .setCategory(Notification.CATEGORY_ALARM)
            .setOngoing(true)
            .setAutoCancel(false)
            .setContentIntent(stopPendingIntent)
            .addAction(
                android.R.drawable.ic_media_pause,
                appContext.getString(R.string.find_phone_stop_action),
                stopPendingIntent,
            )
            .build()

        try {
            nm.notify(NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            // POST_NOTIFICATIONS pode não estar concedida no Android 13+; alarme ainda toca e dialog aparece.
        }
    }

    private fun cancelRingNotification() {
        val nm = appContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        nm.cancel(NOTIFICATION_ID)
    }

    private fun notifyRingStateChanged(isRinging: Boolean) {
        try {
            methodChannel.invokeMethod("onRingStateChanged", isRinging)
        } catch (_: Exception) {
            // Engine pode já ter sido encerrada.
        }
    }

    fun dispose() {
        unregisterBatteryReceiver()
        batterySink = null
        mainHandler.removeCallbacks(autoStopRunnable)
        val player = mediaPlayer
        mediaPlayer = null
        try {
            player?.stop()
        } catch (_: Exception) {
        }
        try {
            player?.release()
        } catch (_: Exception) {
        }
        restoreAlarmVolume()
        cancelRingNotification()
        ringing = false
        methodChannel.setMethodCallHandler(null)
        batteryEventChannel.setStreamHandler(null)
        if (activeInstance === this) {
            activeInstance = null
        }
    }
}
