package br.com.guimaraesdona.companion

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

/**
 * Reprodutor Android de baixa latência para o áudio do PC transmitido via WebSocket
 * (48 kHz, 16-bit PCM estéreo, frames de 20 ms com fila limitada a 2 frames / 40 ms).
 */
class PcAudioPlayerPlugin(
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private companion object {
        const val CHANNEL = "command/pc_audio_stream"
        const val SAMPLE_RATE = 48000
        const val FRAME_BYTES = 3840 // 20ms @ 48kHz stereo 16-bit
        const val MAX_QUEUED_FRAMES = 2 // <40ms latency cap
    }

    private val channel = MethodChannel(messenger, CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val playing = AtomicBoolean(false)
    private val sessionGeneration = AtomicLong(0)
    private val queue = ArrayBlockingQueue<ByteArray>(MAX_QUEUED_FRAMES)

    @Volatile
    private var client: OkHttpClient? = null

    @Volatile
    private var webSocket: WebSocket? = null

    @Volatile
    private var audioTrack: AudioTrack? = null

    @Volatile
    private var playbackThread: Thread? = null

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                val url = call.argument<String>("url")?.trim().orEmpty()
                val apiKey = call.argument<String>("apiKey")?.trim()
                val bearerToken = call.argument<String>("bearerToken")?.trim()
                val certificatePin = call.argument<String>("certificatePin")?.trim()
                if (url.isEmpty()) {
                    result.error("INVALID_URL", "Audio stream URL is required", null)
                    return
                }
                startStream(url, apiKey, bearerToken, certificatePin)
                result.success(null)
            }
            "stop" -> {
                stopStream()
                result.success(null)
            }
            "isPlaying" -> {
                result.success(playing.get())
            }
            else -> result.notImplemented()
        }
    }

    private fun startStream(
        url: String,
        apiKey: String?,
        bearerToken: String?,
        certificatePin: String?,
    ) {
        stopStream()
        val generation = sessionGeneration.incrementAndGet()
        playing.set(true)
        queue.clear()

        val httpBaseUrl = url
            .replaceFirst(Regex("^wss://", RegexOption.IGNORE_CASE), "https://")
            .replaceFirst(Regex("^ws://", RegexOption.IGNORE_CASE), "http://")

        val target = MirrorTargetConfig(
            baseUrl = httpBaseUrl,
            controlCertificatePin = certificatePin,
            apiKey = apiKey,
            acceptLanguage = "pt-BR",
            controlCredential = bearerToken,
        )

        val okHttp = PinnedTlsHttpClientFactory.createClient(target)
            .newBuilder()
            .readTimeout(0, TimeUnit.MILLISECONDS)
            .build()
        client = okHttp

        val requestBuilder = Request.Builder().url(url)
        if (!bearerToken.isNullOrEmpty()) {
            requestBuilder.header("Authorization", "Bearer $bearerToken")
        } else if (!apiKey.isNullOrEmpty()) {
            requestBuilder.header("X-API-KEY", apiKey)
        }

        val track = createAudioTrack()
        audioTrack = track
        track.play()

        val thread = Thread({
            try {
                while (playing.get() && !Thread.currentThread().isInterrupted) {
                    val frame = queue.poll(100, TimeUnit.MILLISECONDS) ?: continue
                    if (!playing.get()) break
                    track.write(frame, 0, frame.size, AudioTrack.WRITE_BLOCKING)
                }
            } catch (_: InterruptedException) {
                // Normal shutdown
            } catch (_: Exception) {
                // AudioTrack released during shutdown
            }
        }, "CommandPcAudioPlayback")
        thread.isDaemon = true
        playbackThread = thread
        thread.start()

        webSocket = okHttp.newWebSocket(requestBuilder.build(), object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                if (!playing.get() || sessionGeneration.get() != generation) return
                mainHandler.post {
                    if (playing.get() && sessionGeneration.get() == generation) {
                        channel.invokeMethod("onAudioConnected", null)
                    }
                }
            }

            override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                if (!playing.get() || sessionGeneration.get() != generation) return
                val pcm = bytes.toByteArray()
                if (pcm.isEmpty()) return
                // Drop oldest frame if queue is full to keep latency < 40ms.
                while (!queue.offer(pcm)) {
                    queue.poll()
                }
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                if (!playing.get() || sessionGeneration.get() != generation) return
                val code = response?.code
                val errorCode = when (code) {
                    409 -> "STREAM_BUSY"
                    503 -> "AUDIO_UNAVAILABLE"
                    else -> "AUDIO_STREAM_ERROR"
                }
                stopStream()
                mainHandler.post {
                    channel.invokeMethod(
                        "onAudioError",
                        mapOf(
                            "code" to errorCode,
                            "statusCode" to code,
                            "message" to (t.message ?: "Audio stream failed"),
                        ),
                    )
                }
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                if (playing.get() && sessionGeneration.get() == generation) {
                    stopStream()
                    mainHandler.post {
                        channel.invokeMethod("onAudioClosed", null)
                    }
                }
            }
        })
    }

    private fun createAudioTrack(): AudioTrack {
        val minBuffer = AudioTrack.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_OUT_STEREO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        val bufferSize = maxOf(minBuffer, FRAME_BYTES * MAX_QUEUED_FRAMES)
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
            .build()
        val format = AudioFormat.Builder()
            .setSampleRate(SAMPLE_RATE)
            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .build()

        val builder = AudioTrack.Builder()
            .setAudioAttributes(attributes)
            .setAudioFormat(format)
            .setBufferSizeInBytes(bufferSize)
            .setTransferMode(AudioTrack.MODE_STREAM)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
        }
        return builder.build()
    }

    fun stopStream() {
        sessionGeneration.incrementAndGet()
        playing.set(false)
        queue.clear()

        val ws = webSocket
        webSocket = null
        try {
            ws?.close(1000, "Stopped")
        } catch (_: Exception) {
        }

        val thread = playbackThread
        playbackThread = null
        thread?.interrupt()

        val track = audioTrack
        audioTrack = null
        try {
            track?.pause()
            track?.flush()
            track?.stop()
            track?.release()
        } catch (_: Exception) {
        }

        val okHttp = client
        client = null
        PinnedTlsHttpClientFactory.closeClient(okHttp)
    }

    fun dispose() {
        stopStream()
        channel.setMethodCallHandler(null)
    }
}
