package br.com.guimaraesdona.companion

import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * MethodChannel bridge (`command/media_session`) connecting Flutter's active PC media
 * session to [CommandMediaPlaybackService].
 */
class CommandMediaSessionPlugin(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, CommandMediaPlaybackService.MediaSessionBridgeListener {
    companion object {
        const val CHANNEL_NAME = "command/media_session"
    }

    private val channel = MethodChannel(messenger, CHANNEL_NAME)

    init {
        channel.setMethodCallHandler(this)
        CommandMediaPlaybackService.callbackListener = this
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "updateSession" -> {
                val title = call.argument<String>("title") ?: "PC Media"
                val artist = call.argument<String>("artist") ?: ""
                val album = call.argument<String>("album") ?: ""
                val thumbnailBase64 = call.argument<String>("thumbnailBase64")
                val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                val positionMs = (call.argument<Number>("positionMs")?.toLong() ?: 0L).coerceAtLeast(0L)
                val durationMs = (call.argument<Number>("durationMs")?.toLong() ?: 0L).coerceAtLeast(0L)
                val canGoPrevious = call.argument<Boolean>("canGoPrevious") ?: false
                val canPlayPause = call.argument<Boolean>("canPlayPause") ?: true
                val canGoNext = call.argument<Boolean>("canGoNext") ?: false
                val canSeek = call.argument<Boolean>("canSeek") ?: false
                val pcVolume = (call.argument<Number>("pcVolume")?.toInt() ?: 50).coerceIn(0, 100)

                CommandMediaPlaybackService.latestState = CommandMediaPlaybackService.MediaSessionPayload(
                    title = title,
                    artist = artist,
                    album = album,
                    thumbnailBase64 = thumbnailBase64,
                    isPlaying = isPlaying,
                    positionMs = positionMs,
                    durationMs = durationMs,
                    canGoPrevious = canGoPrevious,
                    canPlayPause = canPlayPause,
                    canGoNext = canGoNext,
                    canSeek = canSeek,
                    pcVolume = pcVolume,
                )
                try {
                    val intent = Intent(context, CommandMediaPlaybackService::class.java).apply {
                        action = CommandMediaPlaybackService.ACTION_UPDATE
                    }
                    if (CommandMediaPlaybackService.isServiceRunning) {
                        intent.putExtra(
                            CommandMediaPlaybackService.EXTRA_STARTED_AS_FOREGROUND,
                            false,
                        )
                        try {
                            context.startService(intent)
                        } catch (_: Exception) {
                            intent.putExtra(
                                CommandMediaPlaybackService.EXTRA_STARTED_AS_FOREGROUND,
                                true,
                            )
                            ContextCompat.startForegroundService(context, intent)
                        }
                    } else {
                        intent.putExtra(
                            CommandMediaPlaybackService.EXTRA_STARTED_AS_FOREGROUND,
                            true,
                        )
                        ContextCompat.startForegroundService(context, intent)
                    }
                    result.success(true)
                } catch (_: Exception) {
                    result.success(false)
                }
            }
            "updateVolume" -> {
                val volume = (call.argument<Number>("volume")?.toInt() ?: 50).coerceIn(0, 100)
                CommandMediaPlaybackService.latestVolume = volume
                if (CommandMediaPlaybackService.isServiceRunning &&
                    CommandMediaPlaybackService.latestState != null
                ) {
                    try {
                        val intent = Intent(context, CommandMediaPlaybackService::class.java).apply {
                            action = CommandMediaPlaybackService.ACTION_UPDATE_VOLUME
                        }
                        context.startService(intent)
                    } catch (_: Exception) {
                        // Service not running yet.
                    }
                }
                result.success(true)
            }
            "clearSession" -> {
                CommandMediaPlaybackService.latestState = null
                try {
                    val intent = Intent(context, CommandMediaPlaybackService::class.java).apply {
                        action = CommandMediaPlaybackService.ACTION_CLEAR
                    }
                    context.stopService(intent)
                } catch (_: Exception) {
                    // Ignore stop failures.
                }
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    override fun onMediaCommand(command: String) {
        channel.invokeMethod("onMediaCommand", mapOf("command" to command))
    }

    override fun onMediaSeek(positionSeconds: Double) {
        channel.invokeMethod("onMediaSeek", mapOf("positionSeconds" to positionSeconds))
    }

    override fun onRemoteVolumeSet(volume: Int) {
        channel.invokeMethod("onRemoteVolumeSet", mapOf("volume" to volume))
    }

    override fun onRemoteVolumeStep(delta: Int) {
        channel.invokeMethod("onRemoteVolumeStep", mapOf("delta" to delta))
    }

    fun dispose() {
        if (CommandMediaPlaybackService.callbackListener === this) {
            CommandMediaPlaybackService.callbackListener = null
        }
        channel.setMethodCallHandler(null)
    }
}
