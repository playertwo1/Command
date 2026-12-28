package br.com.guimaraesdona.companion

import android.content.ComponentName
import android.content.Context
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper

/**
 * Observes active Android media sessions (Spotify, YouTube Music, etc.) via
 * [MediaSessionManager] using [CommandNotificationListenerService] as the trusted
 * notification listener component, excluding Command's own package.
 */
class PhoneMediaSessionObserver(
    private val context: Context,
    private val onStateChanged: (Map<String, Any?>?) -> Unit,
) {
    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val listenerComponent = ComponentName(
        appContext,
        CommandNotificationListenerService::class.java,
    )

    private var mediaSessionManager: MediaSessionManager? = null
    private var activeController: MediaController? = null
    private var started = false

    private val sessionsListener = MediaSessionManager.OnActiveSessionsChangedListener { controllers ->
        bindPrimaryController(controllers.orEmpty())
    }

    private val controllerCallback = object : MediaController.Callback() {
        override fun onPlaybackStateChanged(state: PlaybackState?) {
            emitCurrentSnapshot()
        }

        override fun onMetadataChanged(metadata: MediaMetadata?) {
            emitCurrentSnapshot()
        }

        override fun onSessionDestroyed() {
            refreshSessions()
        }
    }

    fun start(): Boolean {
        if (started) return true
        val manager = appContext.getSystemService(Context.MEDIA_SESSION_SERVICE) as? MediaSessionManager
            ?: return false
        return try {
            val controllers = manager.getActiveSessions(listenerComponent)
            manager.addOnActiveSessionsChangedListener(sessionsListener, listenerComponent, mainHandler)
            mediaSessionManager = manager
            started = true
            bindPrimaryController(controllers)
            true
        } catch (_: SecurityException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    fun stop() {
        if (!started) return
        started = false
        try {
            mediaSessionManager?.removeOnActiveSessionsChangedListener(sessionsListener)
        } catch (_: Exception) {
            // Best-effort unregister.
        }
        detachController()
        mediaSessionManager = null
    }

    fun getCurrentSnapshot(): Map<String, Any?>? {
        if (!started) {
            start()
        }
        return buildSnapshot(activeController)
    }

    fun sendCommand(command: String): Boolean {
        val controller = activeController ?: run {
            refreshSessions()
            activeController
        } ?: return false

        val controls = controller.transportControls
        return when (command.trim().lowercase()) {
            "play_pause", "playpause" -> {
                val isPlaying = controller.playbackState?.state == PlaybackState.STATE_PLAYING
                if (isPlaying) controls.pause() else controls.play()
                true
            }
            "play" -> {
                controls.play()
                true
            }
            "pause" -> {
                controls.pause()
                true
            }
            "next" -> {
                controls.skipToNext()
                true
            }
            "previous", "prev" -> {
                controls.skipToPrevious()
                true
            }
            "stop" -> {
                controls.stop()
                true
            }
            else -> false
        }
    }

    private fun refreshSessions() {
        val manager = mediaSessionManager ?: return
        try {
            bindPrimaryController(manager.getActiveSessions(listenerComponent))
        } catch (_: Exception) {
            detachController()
            onStateChanged(null)
        }
    }

    private fun bindPrimaryController(controllers: List<MediaController>) {
        val eligible = controllers.filter { it.packageName != appContext.packageName }
        val chosen = eligible.firstOrNull {
            it.playbackState?.state == PlaybackState.STATE_PLAYING
        } ?: eligible.firstOrNull()

        if (chosen?.sessionToken == activeController?.sessionToken) {
            emitCurrentSnapshot()
            return
        }

        detachController()
        activeController = chosen
        chosen?.registerCallback(controllerCallback, mainHandler)
        emitCurrentSnapshot()
    }

    private fun detachController() {
        try {
            activeController?.unregisterCallback(controllerCallback)
        } catch (_: Exception) {
            // Best-effort unregister.
        }
        activeController = null
    }

    private fun emitCurrentSnapshot() {
        onStateChanged(buildSnapshot(activeController))
    }

    private fun buildSnapshot(controller: MediaController?): Map<String, Any?>? {
        if (controller == null) return null
        val metadata = controller.metadata
        val playback = controller.playbackState
        val title = metadata?.getString(MediaMetadata.METADATA_KEY_TITLE)?.trim().orEmpty()
        val artist = metadata?.getString(MediaMetadata.METADATA_KEY_ARTIST)?.trim().orEmpty()
        val album = metadata?.getString(MediaMetadata.METADATA_KEY_ALBUM)?.trim().orEmpty()
        val durationMs = metadata?.getLong(MediaMetadata.METADATA_KEY_DURATION) ?: 0L
        val positionMs = playback?.position ?: 0L
        val playing = playback?.state == PlaybackState.STATE_PLAYING

        val pkg = controller.packageName.orEmpty()
        val appName = try {
            val info = appContext.packageManager.getApplicationInfo(pkg, 0)
            appContext.packageManager.getApplicationLabel(info)?.toString()?.trim().orEmpty()
        } catch (_: Exception) {
            pkg
        }

        if (title.isEmpty() && artist.isEmpty() && appName.isEmpty()) return null

        return mapOf(
            "appName" to appName.ifEmpty { null },
            "packageName" to pkg.ifEmpty { null },
            "title" to title.ifEmpty { null },
            "artist" to artist.ifEmpty { null },
            "album" to album.ifEmpty { null },
            "playing" to playing,
            "positionMs" to positionMs.coerceAtLeast(0L),
            "durationMs" to durationMs.coerceAtLeast(0L),
        )
    }
}
