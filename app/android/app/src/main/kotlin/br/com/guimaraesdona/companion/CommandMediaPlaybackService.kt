package br.com.guimaraesdona.companion

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.support.v4.media.MediaMetadataCompat
import android.support.v4.media.session.MediaSessionCompat
import android.support.v4.media.session.PlaybackStateCompat
import android.util.Base64
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.media.VolumeProviderCompat
import androidx.media.app.NotificationCompat.MediaStyle
import androidx.media.session.MediaButtonReceiver
import java.util.concurrent.Executors

/**
 * Foreground media service backed by [MediaSessionCompat] so PC media sessions appear
 * in the native Android QS media carousel, lockscreen, and Bluetooth/wearable controls,
 * and hardware volume keys can adjust the PC output volume via [VolumeProviderCompat].
 */
class CommandMediaPlaybackService : Service() {
    companion object {
        const val CHANNEL_ID = "command_media_session_v1"
        const val NOTIFICATION_ID = 47872
        const val ACTION_UPDATE = "br.com.guimaraesdona.companion.ACTION_MEDIA_SESSION_UPDATE"
        const val ACTION_CLEAR = "br.com.guimaraesdona.companion.ACTION_MEDIA_SESSION_CLEAR"
        const val ACTION_UPDATE_VOLUME = "br.com.guimaraesdona.companion.ACTION_MEDIA_VOLUME_UPDATE"
        const val EXTRA_STARTED_AS_FOREGROUND =
            "br.com.guimaraesdona.companion.EXTRA_STARTED_AS_FOREGROUND"

        @Volatile
        var callbackListener: MediaSessionBridgeListener? = null

        @Volatile
        var latestState: MediaSessionPayload? = null

        @Volatile
        var latestVolume: Int = 50

        @Volatile
        var isServiceRunning: Boolean = false

        internal fun resolveStartCommandDecision(
            action: String?,
            hasPayload: Boolean,
            isForeground: Boolean,
            startedAsForeground: Boolean,
        ): StartCommandDecision {
            val needsForegroundPromotion = startedAsForeground && !isForeground
            return when (action) {
                ACTION_CLEAR -> StartCommandDecision(
                    promoteMinimalForegroundFirst = needsForegroundPromotion,
                    operation = StartOperation.CLEAR_AND_STOP,
                )
                ACTION_UPDATE_VOLUME -> if (needsForegroundPromotion) {
                    StartCommandDecision(
                        promoteMinimalForegroundFirst = true,
                        operation = StartOperation.UPDATE_VOLUME_AND_STOP,
                    )
                } else {
                    StartCommandDecision(
                        promoteMinimalForegroundFirst = false,
                        operation = StartOperation.UPDATE_VOLUME,
                    )
                }
                else -> if (!hasPayload) {
                    StartCommandDecision(
                        promoteMinimalForegroundFirst = needsForegroundPromotion,
                        operation = StartOperation.CLEAR_AND_STOP,
                    )
                } else {
                    StartCommandDecision(
                        promoteMinimalForegroundFirst = false,
                        operation = StartOperation.APPLY_PAYLOAD,
                    )
                }
            }
        }
    }

    internal enum class StartOperation {
        APPLY_PAYLOAD,
        UPDATE_VOLUME,
        UPDATE_VOLUME_AND_STOP,
        CLEAR_AND_STOP,
    }

    internal data class StartCommandDecision(
        val promoteMinimalForegroundFirst: Boolean,
        val operation: StartOperation,
    )

    interface MediaSessionBridgeListener {
        fun onMediaCommand(command: String)
        fun onMediaSeek(positionSeconds: Double)
        fun onRemoteVolumeSet(volume: Int)
        fun onRemoteVolumeStep(delta: Int)
    }

    data class MediaSessionPayload(
        val title: String,
        val artist: String,
        val album: String,
        val thumbnailBase64: String?,
        val isPlaying: Boolean,
        val positionMs: Long,
        val durationMs: Long,
        val canGoPrevious: Boolean,
        val canPlayPause: Boolean,
        val canGoNext: Boolean,
        val canSeek: Boolean,
        val pcVolume: Int,
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val artworkExecutor = Executors.newSingleThreadExecutor()
    private var mediaSession: MediaSessionCompat? = null
    private var volumeProvider: VolumeProviderCompat? = null
    private var cachedArtworkKey: String? = null
    private var cachedArtworkBitmap: Bitmap? = null
    private var isForeground: Boolean = false

    override fun onCreate() {
        super.onCreate()
        isServiceRunning = true
        ensureChannel()
        val session = MediaSessionCompat(this, "CommandPcMediaSession").apply {
            setCallback(object : MediaSessionCompat.Callback() {
                override fun onPlay() {
                    dispatchCommand("play")
                }

                override fun onPause() {
                    dispatchCommand("pause")
                }

                override fun onSkipToNext() {
                    dispatchCommand("next")
                }

                override fun onSkipToPrevious() {
                    dispatchCommand("previous")
                }

                override fun onStop() {
                    dispatchCommand("stop")
                }

                override fun onSeekTo(pos: Long) {
                    val seconds = (pos.coerceAtLeast(0L)) / 1000.0
                    mainHandler.post { callbackListener?.onMediaSeek(seconds) }
                }
            })
            val provider = object : VolumeProviderCompat(
                VOLUME_CONTROL_ABSOLUTE,
                100,
                latestVolume.coerceIn(0, 100),
            ) {
                override fun onSetVolumeTo(volume: Int) {
                    val clamped = volume.coerceIn(0, 100)
                    currentVolume = clamped
                    latestVolume = clamped
                    mainHandler.post { callbackListener?.onRemoteVolumeSet(clamped) }
                }

                override fun onAdjustVolume(direction: Int) {
                    if (direction == 0) return
                    val step = if (direction > 0) 5 else -5
                    val next = (currentVolume + step).coerceIn(0, 100)
                    currentVolume = next
                    latestVolume = next
                    mainHandler.post { callbackListener?.onRemoteVolumeStep(step) }
                }
            }
            setPlaybackToRemote(provider)
            volumeProvider = provider
            isActive = true
        }
        mediaSession = session
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent != null) {
            MediaButtonReceiver.handleIntent(mediaSession, intent)
        }
        val payload = latestState
        val startedAsForeground =
            intent?.getBooleanExtra(EXTRA_STARTED_AS_FOREGROUND, false) ?: false
        val decision = resolveStartCommandDecision(
            action = intent?.action,
            hasPayload = payload != null,
            isForeground = isForeground,
            startedAsForeground = startedAsForeground,
        )
        if (decision.promoteMinimalForegroundFirst) {
            promoteForeground(buildMinimalForegroundNotification())
        }
        when (decision.operation) {
            StartOperation.CLEAR_AND_STOP -> {
                clearAndStop(startId)
            }
            StartOperation.UPDATE_VOLUME -> {
                val vol = latestVolume.coerceIn(0, 100)
                volumeProvider?.currentVolume = vol
            }
            StartOperation.UPDATE_VOLUME_AND_STOP -> {
                val vol = latestVolume.coerceIn(0, 100)
                volumeProvider?.currentVolume = vol
                clearAndStop(startId)
            }
            StartOperation.APPLY_PAYLOAD -> {
                if (payload != null) {
                    applyPayload(payload)
                } else {
                    clearAndStop(startId)
                }
            }
        }
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        isServiceRunning = false
        isForeground = false
        mediaSession?.isActive = false
        mediaSession?.release()
        mediaSession = null
        artworkExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun dispatchCommand(command: String) {
        mainHandler.post { callbackListener?.onMediaCommand(command) }
    }

    private fun clearAndStop(startId: Int) {
        mediaSession?.isActive = false
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        isForeground = false
        stopSelf(startId)
    }

    private fun promoteForeground(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        isForeground = true
    }

    private fun buildMinimalForegroundNotification(): Notification {
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("PC Media")
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .build()
    }

    private fun applyPayload(payload: MediaSessionPayload) {
        val session = mediaSession ?: return
        session.isActive = true
        val vol = payload.pcVolume.coerceIn(0, 100)
        latestVolume = vol
        volumeProvider?.currentVolume = vol

        var actions = 0L
        if (payload.canPlayPause) {
            actions = actions or PlaybackStateCompat.ACTION_PLAY or
                PlaybackStateCompat.ACTION_PAUSE or
                PlaybackStateCompat.ACTION_PLAY_PAUSE
        }
        if (payload.canGoPrevious) {
            actions = actions or PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS
        }
        if (payload.canGoNext) {
            actions = actions or PlaybackStateCompat.ACTION_SKIP_TO_NEXT
        }
        if (payload.canSeek) {
            actions = actions or PlaybackStateCompat.ACTION_SEEK_TO
        }

        val stateCode = if (payload.isPlaying) {
            PlaybackStateCompat.STATE_PLAYING
        } else {
            PlaybackStateCompat.STATE_PAUSED
        }
        val playbackState = PlaybackStateCompat.Builder()
            .setActions(actions)
            .setState(
                stateCode,
                payload.positionMs.coerceAtLeast(0L),
                if (payload.isPlaying) 1.0f else 0.0f,
            )
            .build()
        session.setPlaybackState(playbackState)

        val thumbKey = payload.thumbnailBase64?.take(64) + ":" + (payload.thumbnailBase64?.length ?: 0)
        if (payload.thumbnailBase64.isNullOrBlank()) {
            cachedArtworkKey = null
            cachedArtworkBitmap = null
            updateMetadataAndNotification(payload, null)
        } else if (thumbKey == cachedArtworkKey && cachedArtworkBitmap != null) {
            updateMetadataAndNotification(payload, cachedArtworkBitmap)
        } else {
            // Post immediately with existing/null art, then decode thumbnail off the main thread.
            updateMetadataAndNotification(payload, cachedArtworkBitmap)
            val rawBase64 = payload.thumbnailBase64
            artworkExecutor.execute {
                val decoded = decodeThumbnailBitmap(rawBase64)
                mainHandler.post {
                    if (mediaSession == null || latestState != payload) return@post
                    cachedArtworkKey = thumbKey
                    cachedArtworkBitmap = decoded
                    updateMetadataAndNotification(payload, decoded)
                }
            }
        }
    }

    private fun updateMetadataAndNotification(payload: MediaSessionPayload, artwork: Bitmap?) {
        val session = mediaSession ?: return
        val metadataBuilder = MediaMetadataCompat.Builder()
            .putString(MediaMetadataCompat.METADATA_KEY_TITLE, payload.title)
            .putString(MediaMetadataCompat.METADATA_KEY_ARTIST, payload.artist)
            .putString(MediaMetadataCompat.METADATA_KEY_ALBUM, payload.album)
            .putLong(MediaMetadataCompat.METADATA_KEY_DURATION, payload.durationMs.coerceAtLeast(0L))
        if (artwork != null) {
            metadataBuilder.putBitmap(MediaMetadataCompat.METADATA_KEY_ALBUM_ART, artwork)
        }
        session.setMetadata(metadataBuilder.build())

        val notification = buildNotification(session, payload, artwork)
        promoteForeground(notification)
    }

    private fun buildNotification(
        session: MediaSessionCompat,
        payload: MediaSessionPayload,
        artwork: Bitmap?,
    ): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = launchIntent?.let {
            PendingIntent.getActivity(
                this,
                0,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(payload.title)
            .setContentText(payload.artist)
            .setSubText(if (payload.album.isNotBlank()) payload.album else null)
            .setLargeIcon(artwork)
            .setContentIntent(contentIntent)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .setOngoing(payload.isPlaying)
            .setShowWhen(false)

        val compactIndices = mutableListOf<Int>()
        var actionIndex = 0
        if (payload.canGoPrevious) {
            builder.addAction(
                android.R.drawable.ic_media_previous,
                "Previous",
                MediaButtonReceiver.buildMediaButtonPendingIntent(
                    this,
                    PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS,
                ),
            )
            compactIndices.add(actionIndex++)
        }
        if (payload.canPlayPause) {
            builder.addAction(
                if (payload.isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                if (payload.isPlaying) "Pause" else "Play",
                MediaButtonReceiver.buildMediaButtonPendingIntent(
                    this,
                    PlaybackStateCompat.ACTION_PLAY_PAUSE,
                ),
            )
            compactIndices.add(actionIndex++)
        }
        if (payload.canGoNext) {
            builder.addAction(
                android.R.drawable.ic_media_next,
                "Next",
                MediaButtonReceiver.buildMediaButtonPendingIntent(
                    this,
                    PlaybackStateCompat.ACTION_SKIP_TO_NEXT,
                ),
            )
            compactIndices.add(actionIndex)
        }

        val style = MediaStyle().setMediaSession(session.sessionToken)
        if (compactIndices.isNotEmpty()) {
            style.setShowActionsInCompactView(*compactIndices.take(3).toIntArray())
        }
        builder.setStyle(style)
        return builder.build()
    }

    private fun decodeThumbnailBitmap(raw: String): Bitmap? {
        return try {
            val comma = raw.indexOf(',')
            val clean = if (comma >= 0) raw.substring(comma + 1) else raw
            val bytes = Base64.decode(clean, Base64.DEFAULT)
            if (bytes.isEmpty()) return null
            val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
            var sampleSize = 1
            while (opts.outWidth / sampleSize > 512 || opts.outHeight / sampleSize > 512) {
                sampleSize *= 2
            }
            val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts)
        } catch (_: Exception) {
            null
        }
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val mgr = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "PC Media Controls",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        mgr.createNotificationChannel(channel)
    }
}
