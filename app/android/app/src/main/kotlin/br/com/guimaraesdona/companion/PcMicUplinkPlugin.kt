package br.com.guimaraesdona.companion

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString.Companion.toByteString
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Captura áudio do microfone do Android (48 kHz, 16-bit PCM mono, chunks de 20 ms = 1920 bytes)
 * e transmite via WebSocket autenticado para o cabo virtual de áudio do PC.
 * Nenhum áudio bruto é gravado em disco ou registrado em logs.
 */
class PcMicUplinkPlugin(
    private val context: Context,
    messenger: BinaryMessenger,
    private val onRequestMicPermission: ((Boolean) -> Unit) -> Unit,
) : MethodChannel.MethodCallHandler {
    private companion object {
        const val CHANNEL = "command/pc_mic_uplink"
        const val SAMPLE_RATE = 48000
        const val FRAME_BYTES = 1920 // 20 ms @ 48 kHz mono 16-bit
    }

    private val channel = MethodChannel(messenger, CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val active = AtomicBoolean(false)
    private val muted = AtomicBoolean(false)

    @Volatile
    private var client: OkHttpClient? = null

    @Volatile
    private var webSocket: WebSocket? = null

    @Volatile
    private var audioRecord: AudioRecord? = null

    @Volatile
    private var captureThread: Thread? = null

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasPermission" -> {
                result.success(hasRecordAudioPermission())
            }
            "requestPermission" -> {
                if (hasRecordAudioPermission()) {
                    result.success(true)
                } else {
                    onRequestMicPermission { granted ->
                        mainHandler.post { result.success(granted) }
                    }
                }
            }
            "start" -> {
                if (!hasRecordAudioPermission()) {
                    result.error("PERMISSION_DENIED", "Permissão de microfone necessária.", null)
                    return
                }
                val url = call.argument<String>("url")?.trim().orEmpty()
                val apiKey = call.argument<String>("apiKey")?.trim()
                val bearerToken = call.argument<String>("bearerToken")?.trim()
                val certificatePin = call.argument<String>("certificatePin")?.trim()
                if (url.isEmpty()) {
                    result.error("INVALID_URL", "URL do microfone remoto é obrigatória.", null)
                    return
                }
                startUplink(url, apiKey, bearerToken, certificatePin)
                result.success(null)
            }
            "stop" -> {
                stopUplink()
                result.success(null)
            }
            "setMuted" -> {
                val value = call.argument<Boolean>("muted") ?: false
                muted.set(value)
                result.success(null)
            }
            "isActive" -> {
                result.success(active.get())
            }
            else -> result.notImplemented()
        }
    }

    private fun hasRecordAudioPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun startUplink(
        url: String,
        apiKey: String?,
        bearerToken: String?,
        certificatePin: String?,
    ) {
        stopUplink()
        active.set(true)
        muted.set(false)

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

        val okClient = PinnedTlsHttpClientFactory.createClient(target)
            .newBuilder()
            .readTimeout(0, TimeUnit.MILLISECONDS)
            .pingInterval(15, TimeUnit.SECONDS)
            .build()
        client = okClient

        val reqBuilder = Request.Builder().url(url)
        if (!bearerToken.isNullOrEmpty()) {
            reqBuilder.addHeader("Authorization", "Bearer $bearerToken")
        } else if (!apiKey.isNullOrEmpty()) {
            reqBuilder.addHeader("X-Api-Key", apiKey)
        }

        val listener = object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                if (!active.get()) {
                    webSocket.close(1000, "Stopped")
                    return
                }
                startCaptureLoop(webSocket)
                notifyFlutter("onMicUplinkStarted", null)
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                stopUplink()
                notifyFlutter("onMicUplinkClosed", mapOf("code" to code, "reason" to reason))
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                val code = response?.code
                stopUplink()
                notifyFlutter(
                    "onMicUplinkError",
                    mapOf("code" to (code ?: -1), "message" to (t.message ?: "Falha no envio de microfone")),
                )
            }
        }

        webSocket = okClient.newWebSocket(reqBuilder.build(), listener)
    }

    private fun startCaptureLoop(ws: WebSocket) {
        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        val bufferSize = maxOf(minBuf, FRAME_BYTES * 4)

        val recorder = try {
            AudioRecord(
                MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferSize,
            )
        } catch (e: SecurityException) {
            stopUplink()
            notifyFlutter("onMicUplinkError", mapOf("code" to 403, "message" to "Permissão de microfone negada."))
            return
        }

        if (recorder.state != AudioRecord.STATE_INITIALIZED) {
            recorder.release()
            stopUplink()
            notifyFlutter("onMicUplinkError", mapOf("code" to -2, "message" to "Não foi possível inicializar o microfone."))
            return
        }

        audioRecord = recorder
        val thread = Thread({
            val pcmBuffer = ByteArray(FRAME_BYTES)
            val silenceBuffer = ByteArray(FRAME_BYTES)
            try {
                recorder.startRecording()
                while (active.get()) {
                    val read = recorder.read(pcmBuffer, 0, FRAME_BYTES)
                    if (read > 0) {
                        val payload = if (muted.get()) silenceBuffer else pcmBuffer
                        ws.send(payload.toByteString(0, read))
                    }
                }
            } catch (_: Exception) {
                // Encerramento normal ou erro de socket reportado pelo listener.
            } finally {
                try {
                    recorder.stop()
                } catch (_: Exception) {
                }
                try {
                    recorder.release()
                } catch (_: Exception) {
                }
            }
        }, "CommandMicUplinkCapture")
        thread.isDaemon = true
        captureThread = thread
        thread.start()
    }

    private fun stopUplink() {
        active.set(false)
        muted.set(false)
        try {
            webSocket?.close(1000, "Client stopped")
        } catch (_: Exception) {
        }
        webSocket = null
        try {
            audioRecord?.stop()
        } catch (_: Exception) {
        }
        audioRecord = null
        captureThread = null
        try {
            client?.dispatcher?.executorService?.shutdown()
        } catch (_: Exception) {
        }
        client = null
    }

    private fun notifyFlutter(method: String, args: Any?) {
        mainHandler.post {
            try {
                channel.invokeMethod(method, args)
            } catch (_: Exception) {
            }
        }
    }

    fun dispose() {
        stopUplink()
        channel.setMethodCallHandler(null)
    }
}
