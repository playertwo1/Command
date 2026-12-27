package br.com.guimaraesdona.companion

import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Handler
import android.os.Looper
import android.view.Surface
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Decodificador Android nativo de H.264 sobre WebSocket usando MediaCodec + Surface
 * ligada a uma Flutter TextureRegistry (zero-copy hardware decode, até 60 FPS).
 * Se o servidor responder 503/404 ou o codec falhar, dispara `onVideoFallback` para
 * o Flutter alternar automaticamente para MJPEG.
 */
class H264StreamPlayerPlugin(
    messenger: BinaryMessenger,
    private val textureRegistry: TextureRegistry,
) : MethodChannel.MethodCallHandler {
    private companion object {
        const val CHANNEL = "command/h264_stream"
        const val HEADER_BYTES = 12
    }

    private val channel = MethodChannel(messenger, CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val active = AtomicBoolean(false)

    @Volatile
    private var client: OkHttpClient? = null

    @Volatile
    private var webSocket: WebSocket? = null

    @Volatile
    private var textureEntry: TextureRegistry.SurfaceTextureEntry? = null

    @Volatile
    private var surface: Surface? = null

    @Volatile
    private var decoder: MediaCodec? = null

    @Volatile
    private var currentWidth = 0

    @Volatile
    private var currentHeight = 0

    private var statsWindowStartMs = 0L
    private var statsBytesInWindow = 0L
    private var statsFramesInWindow = 0
    private var lastFrameArrivalMs = 0L
    private var lastFrameIntervalMs = 0

    private val recordingLock = Any()
    private var muxer: MediaMuxer? = null
    private var muxerTrackIndex = -1
    private var muxerStarted = false
    private var recordingActive = false
    private var waitingForKeyframe = false
    private var recordingOutputPath: String? = null
    private var recordingStartUs = 0L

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
                    result.error("INVALID_URL", "H.264 stream URL is required", null)
                    return
                }
                val textureId = startStream(url, apiKey, bearerToken, certificatePin)
                result.success(textureId)
            }
            "stop" -> {
                stopStream()
                result.success(null)
            }
            "startRecording" -> {
                val path = call.argument<String>("path")?.trim().orEmpty()
                if (path.isEmpty()) {
                    result.error("INVALID_PATH", "Recording output path is required", null)
                    return
                }
                if (!active.get()) {
                    result.error("NOT_STREAMING", "H.264 stream is not active", null)
                    return
                }
                try {
                    val startedPath = startRecordingInternal(path)
                    result.success(startedPath)
                } catch (e: Exception) {
                    result.error("RECORDING_ERROR", e.message ?: "Failed to start recording", null)
                }
            }
            "stopRecording" -> {
                val savedPath = stopRecordingInternal()
                result.success(savedPath)
            }
            "isActive" -> result.success(active.get())
            else -> result.notImplemented()
        }
    }

    private fun startStream(
        url: String,
        apiKey: String?,
        bearerToken: String?,
        certificatePin: String?,
    ): Long {
        stopStream()
        active.set(true)
        statsWindowStartMs = System.currentTimeMillis()
        statsBytesInWindow = 0L
        statsFramesInWindow = 0
        lastFrameArrivalMs = 0L
        lastFrameIntervalMs = 0

        val entry = textureRegistry.createSurfaceTexture()
        textureEntry = entry
        val surf = Surface(entry.surfaceTexture())
        surface = surf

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

        webSocket = okHttp.newWebSocket(
            requestBuilder.build(),
            object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    if (!active.get()) return
                    mainHandler.post {
                        channel.invokeMethod(
                            "onVideoConnected",
                            mapOf("textureId" to entry.id()),
                        )
                    }
                }

                override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                    if (!active.get()) return
                    handleBinaryFrame(bytes.toByteArray(), entry.id())
                }

                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    if (!active.get()) return
                    val statusCode = response?.code ?: 0
                    val code = when (statusCode) {
                        409 -> "STREAM_BUSY"
                        503, 404, 400 -> "H264_UNAVAILABLE"
                        else -> "H264_ERROR"
                    }
                    stopStream()
                    mainHandler.post {
                        channel.invokeMethod(
                            "onVideoFallback",
                            mapOf(
                                "code" to code,
                                "statusCode" to statusCode,
                                "message" to (t.message ?: "H.264 stream failed"),
                            ),
                        )
                    }
                }

                override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                    if (!active.get()) return
                    stopStream()
                    mainHandler.post {
                        channel.invokeMethod("onVideoClosed", null)
                    }
                }
            },
        )

        return entry.id()
    }

    private fun handleBinaryFrame(packet: ByteArray, textureId: Long) {
        if (packet.size <= HEADER_BYTES) return
        val header = ByteBuffer.wrap(packet, 0, HEADER_BYTES).order(ByteOrder.LITTLE_ENDIAN)
        val width = header.int
        val height = header.int
        val flags = header.int
        if (width <= 0 || height <= 0) return

        val now = System.currentTimeMillis()
        if (lastFrameArrivalMs > 0L) {
            lastFrameIntervalMs = (now - lastFrameArrivalMs).toInt().coerceAtLeast(0)
        }
        lastFrameArrivalMs = now
        statsBytesInWindow += packet.size.toLong()
        statsFramesInWindow++

        try {
            if (decoder == null || width != currentWidth || height != currentHeight) {
                reconfigureDecoder(width, height, textureId)
            }
            val codec = decoder ?: return
            val payloadLength = packet.size - HEADER_BYTES
            val inputIndex = codec.dequeueInputBuffer(10_000)
            if (inputIndex >= 0) {
                val inputBuffer = codec.getInputBuffer(inputIndex)
                inputBuffer?.clear()
                inputBuffer?.put(packet, HEADER_BYTES, payloadLength)
                val codecFlags = if ((flags and 1) != 0) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                codec.queueInputBuffer(
                    inputIndex,
                    0,
                    payloadLength,
                    now * 1000L,
                    codecFlags,
                )
            }

            writeRecordingSampleIfActive(
                packet = packet,
                payloadLength = payloadLength,
                width = width,
                height = height,
                isKeyframe = (flags and 1) != 0,
                presentationTimeUs = now * 1000L,
            )

            val bufferInfo = MediaCodec.BufferInfo()
            var outputIndex = codec.dequeueOutputBuffer(bufferInfo, 0)
            while (outputIndex >= 0) {
                codec.releaseOutputBuffer(outputIndex, true)
                outputIndex = codec.dequeueOutputBuffer(bufferInfo, 0)
            }

            val elapsed = now - statsWindowStartMs
            if (elapsed >= 1000L) {
                val bitrateKbps = ((statsBytesInWindow * 8L) / elapsed).toInt()
                val fps = ((statsFramesInWindow * 1000L) / elapsed).toInt()
                val intervalMs = lastFrameIntervalMs
                statsWindowStartMs = now
                statsBytesInWindow = 0L
                statsFramesInWindow = 0
                mainHandler.post {
                    channel.invokeMethod(
                        "onVideoStats",
                        mapOf(
                            "width" to currentWidth,
                            "height" to currentHeight,
                            "bitrateKbps" to bitrateKbps,
                            "fps" to fps,
                            "frameIntervalMs" to intervalMs,
                        ),
                    )
                }
            }
        } catch (e: Exception) {
            stopStream()
            mainHandler.post {
                channel.invokeMethod(
                    "onVideoFallback",
                    mapOf(
                        "code" to "DECODER_ERROR",
                        "message" to (e.message ?: "MediaCodec H.264 error"),
                    ),
                )
            }
        }
    }

    private fun reconfigureDecoder(width: Int, height: Int, textureId: Long) {
        releaseDecoderOnly()
        val surf = surface ?: return
        textureEntry?.surfaceTexture()?.setDefaultBufferSize(width, height)
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height)
        val codec = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        codec.configure(format, surf, null, 0)
        codec.start()
        decoder = codec
        currentWidth = width
        currentHeight = height
        mainHandler.post {
            channel.invokeMethod(
                "onVideoReady",
                mapOf(
                    "textureId" to textureId,
                    "width" to width,
                    "height" to height,
                ),
            )
        }
    }

    private fun releaseDecoderOnly() {
        try {
            decoder?.stop()
        } catch (_: Exception) {
        }
        try {
            decoder?.release()
        } catch (_: Exception) {
        }
        decoder = null
    }

    private fun startRecordingInternal(path: String): String {
        synchronized(recordingLock) {
            if (recordingActive) {
                return recordingOutputPath ?: path
            }
            val newMuxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = newMuxer
            muxerTrackIndex = -1
            muxerStarted = false
            waitingForKeyframe = true
            recordingOutputPath = path
            recordingStartUs = 0L
            recordingActive = true
            return path
        }
    }

    private fun writeRecordingSampleIfActive(
        packet: ByteArray,
        payloadLength: Int,
        width: Int,
        height: Int,
        isKeyframe: Boolean,
        presentationTimeUs: Long,
    ) {
        synchronized(recordingLock) {
            if (!recordingActive) return
            val activeMuxer = muxer ?: return
            if (waitingForKeyframe) {
                if (!isKeyframe) return
                waitingForKeyframe = false
            }
            try {
                if (!muxerStarted) {
                    val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height)
                    muxerTrackIndex = activeMuxer.addTrack(format)
                    activeMuxer.start()
                    muxerStarted = true
                    recordingStartUs = presentationTimeUs
                }
                val sampleBuffer = ByteBuffer.wrap(packet, HEADER_BYTES, payloadLength)
                val info = MediaCodec.BufferInfo().apply {
                    offset = 0
                    size = payloadLength
                    this.presentationTimeUs = (presentationTimeUs - recordingStartUs).coerceAtLeast(0L)
                    flags = if (isKeyframe) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                }
                activeMuxer.writeSampleData(muxerTrackIndex, sampleBuffer, info)
            } catch (e: Exception) {
                stopRecordingInternal()
                mainHandler.post {
                    channel.invokeMethod(
                        "onRecordingError",
                        mapOf("message" to (e.message ?: "MediaMuxer write failed")),
                    )
                }
            }
        }
    }

    private fun stopRecordingInternal(): String? {
        synchronized(recordingLock) {
            val path = recordingOutputPath
            val hadFrames = muxerStarted
            recordingActive = false
            waitingForKeyframe = false
            muxerStarted = false
            muxerTrackIndex = -1
            recordingOutputPath = null
            recordingStartUs = 0L
            try {
                if (hadFrames) {
                    muxer?.stop()
                }
            } catch (_: Exception) {
            }
            try {
                muxer?.release()
            } catch (_: Exception) {
            }
            muxer = null
            return if (hadFrames) path else null
        }
    }

    fun stopStream() {
        stopRecordingInternal()
        active.set(false)
        try {
            webSocket?.close(1000, "Stopped")
        } catch (_: Exception) {
        }
        webSocket = null
        try {
            client?.dispatcher?.executorService?.shutdown()
        } catch (_: Exception) {
        }
        client = null
        releaseDecoderOnly()
        try {
            surface?.release()
        } catch (_: Exception) {
        }
        surface = null
        try {
            textureEntry?.release()
        } catch (_: Exception) {
        }
        textureEntry = null
        currentWidth = 0
        currentHeight = 0
    }

    fun dispose() {
        stopStream()
        channel.setMethodCallHandler(null)
    }
}
