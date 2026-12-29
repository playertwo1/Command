package br.com.guimaraesdona.companion

import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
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
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * Decodificador nativo Android H.264 (video/avc via MediaCodec) alimentado por WebSocket
 * autenticado com TLS pinado (PinnedTlsHttpClientFactory) e renderização direta em
 * SurfaceTextureEntry do Flutter para exibição via widget Texture.
 */
class PcVideoPlayerPlugin(
    messenger: BinaryMessenger,
    private val textureRegistry: TextureRegistry,
) : MethodChannel.MethodCallHandler {
    private companion object {
        const val CHANNEL = "command/pc_video_stream"
        const val MIME_H264 = "video/avc"
        const val PACKET_HEADER_BYTES = 16
        const val FLAG_KEYFRAME = 1
        const val FLAG_CONFIG = 2
        const val DEFAULT_WIDTH = 1280
        const val DEFAULT_HEIGHT = 720
        const val DEFAULT_FPS = 30
    }

    private val channel = MethodChannel(messenger, CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val playing = AtomicBoolean(false)
    private val awaitingKeyFrame = AtomicBoolean(true)
    private val renderedFramesInWindow = AtomicInteger(0)
    private val codecLock = Any()

    @Volatile
    private var client: OkHttpClient? = null

    @Volatile
    private var webSocket: WebSocket? = null

    @Volatile
    private var textureEntry: TextureRegistry.SurfaceTextureEntry? = null

    @Volatile
    private var surface: Surface? = null

    @Volatile
    private var mediaCodec: MediaCodec? = null

    @Volatile
    private var drainThread: Thread? = null

    @Volatile
    private var videoWidth: Int = DEFAULT_WIDTH

    @Volatile
    private var videoHeight: Int = DEFAULT_HEIGHT

    @Volatile
    private var videoFps: Int = DEFAULT_FPS

    private val recordingLock = Any()
    private var muxer: MediaMuxer? = null
    private var muxerTrackIndex = -1
    private var muxerStarted = false
    private var recordingActive = false
    private var waitingForRecordingKeyframe = false
    private var recordingOutputPath: String? = null
    private var recordingStartUs = 0L
    private var cachedSps: ByteArray? = null
    private var cachedPps: ByteArray? = null

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isHardwareH264Supported" -> {
                result.success(hasH264Decoder())
            }
            "start" -> {
                val url = call.argument<String>("url")?.trim().orEmpty()
                val apiKey = call.argument<String>("apiKey")?.trim()
                val bearerToken = call.argument<String>("bearerToken")?.trim()
                val certificatePin = call.argument<String>("certificatePin")?.trim()
                val fps = call.argument<Int>("fps") ?: DEFAULT_FPS
                if (url.isEmpty()) {
                    result.error("INVALID_URL", "Video stream URL is required", null)
                    return
                }
                try {
                    val textureId = startStream(url, apiKey, bearerToken, certificatePin, fps)
                    result.success(textureId)
                } catch (e: Exception) {
                    stopStream()
                    result.error("VIDEO_START_FAILED", e.message ?: "Failed to start H.264 decoder", null)
                }
            }
            "reconfigure" -> {
                val fps = call.argument<Int>("fps")
                val bitrateKbps = call.argument<Int>("bitrateKbps")
                val maxShortSide = call.argument<Int>("maxShortSide")
                val displayId = call.argument<String>("displayId")
                val sent = sendReconfigure(fps, bitrateKbps, maxShortSide, displayId)
                result.success(sent)
            }
            "requestIdr" -> {
                val sent = sendControlJson(JSONObject().put("type", "request_idr"))
                result.success(sent)
            }
            "startRecording" -> {
                val path = call.argument<String>("path")?.trim().orEmpty()
                if (path.isEmpty()) {
                    result.error("INVALID_PATH", "Recording output path is required", null)
                    return
                }
                if (!playing.get()) {
                    result.error("NOT_STREAMING", "H.264 stream is not active", null)
                    return
                }
                try {
                    val startedPath = startRecordingInternal(path)
                    sendControlJson(JSONObject().put("type", "request_idr"))
                    result.success(startedPath)
                } catch (e: Exception) {
                    result.error("RECORDING_ERROR", e.message ?: "Failed to start recording", null)
                }
            }
            "stopRecording" -> {
                val savedPath = stopRecordingInternal()
                result.success(savedPath)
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

    private fun hasH264Decoder(): Boolean {
        return try {
            val list = MediaCodecList(MediaCodecList.REGULAR_CODECS)
            list.codecInfos.any { info ->
                !info.isEncoder && info.supportedTypes.any { it.equals(MIME_H264, ignoreCase = true) }
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun startStream(
        url: String,
        apiKey: String?,
        bearerToken: String?,
        certificatePin: String?,
        initialFps: Int,
    ): Long {
        stopStream()
        playing.set(true)
        awaitingKeyFrame.set(true)
        renderedFramesInWindow.set(0)
        videoWidth = DEFAULT_WIDTH
        videoHeight = DEFAULT_HEIGHT
        videoFps = initialFps.coerceIn(1, 60)

        val entry = textureRegistry.createSurfaceTexture()
        textureEntry = entry
        val surfaceTexture = entry.surfaceTexture()
        surfaceTexture.setDefaultBufferSize(videoWidth, videoHeight)
        val targetSurface = Surface(surfaceTexture)
        surface = targetSurface

        configureDecoderLocked(videoWidth, videoHeight, videoFps, targetSurface)
        startDrainLoop()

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

        webSocket = okHttp.newWebSocket(requestBuilder.build(), object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                if (!H264RecordingHelper.isActiveSocket(this@PcVideoPlayerPlugin.webSocket, webSocket)) return
                if (!playing.get()) return
                handleBinaryPacket(bytes.toByteArray())
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                if (!H264RecordingHelper.isActiveSocket(this@PcVideoPlayerPlugin.webSocket, webSocket)) return
                if (!playing.get()) return
                handleControlText(text)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                if (!H264RecordingHelper.isActiveSocket(this@PcVideoPlayerPlugin.webSocket, webSocket)) return
                val code = response?.code
                if (!playing.get()) return
                stopStream()
                val errorCode = when (code) {
                    409 -> "STREAM_BUSY"
                    503 -> "H264_ENCODER_UNAVAILABLE"
                    else -> "VIDEO_STREAM_ERROR"
                }
                mainHandler.post {
                    channel.invokeMethod(
                        "onVideoError",
                        mapOf(
                            "code" to errorCode,
                            "statusCode" to code,
                            "message" to (t.message ?: "H.264 stream failed"),
                        ),
                    )
                }
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                if (!H264RecordingHelper.isActiveSocket(this@PcVideoPlayerPlugin.webSocket, webSocket)) return
                if (playing.get()) {
                    stopStream()
                    mainHandler.post {
                        channel.invokeMethod("onVideoClosed", null)
                    }
                }
            }
        })

        return entry.id()
    }

    private fun configureDecoderLocked(width: Int, height: Int, fps: Int, targetSurface: Surface) {
        synchronized(codecLock) {
            releaseCodecOnlyLocked()
            val format = MediaFormat.createVideoFormat(MIME_H264, width, height)
            format.setInteger(MediaFormat.KEY_FRAME_RATE, fps.coerceIn(1, 60))
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                format.setInteger(MediaFormat.KEY_OPERATING_RATE, Short.MAX_VALUE.toInt())
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            }

            val codec = MediaCodec.createDecoderByType(MIME_H264)
            codec.configure(format, targetSurface, null, 0)
            codec.start()
            mediaCodec = codec
            awaitingKeyFrame.set(true)
        }
    }

    private fun handleBinaryPacket(packet: ByteArray) {
        if (packet.size < PACKET_HEADER_BYTES) return
        val header = ByteBuffer.wrap(packet, 0, PACKET_HEADER_BYTES).order(ByteOrder.BIG_ENDIAN)
        val payloadLength = header.int.toLong() and 0xFFFFFFFFL
        val flags = header.int
        val timestampUs = header.long

        if (payloadLength <= 0L || payloadLength > (packet.size - PACKET_HEADER_BYTES)) {
            return
        }

        val isKeyFrame = (flags and FLAG_KEYFRAME) != 0
        val isConfig = (flags and FLAG_CONFIG) != 0

        val parsedConfig = H264RecordingHelper.extractSpsPps(packet, PACKET_HEADER_BYTES, payloadLength.toInt())
        if (parsedConfig.sps != null || parsedConfig.pps != null) {
            synchronized(recordingLock) {
                if (parsedConfig.sps != null) cachedSps = parsedConfig.sps
                if (parsedConfig.pps != null) cachedPps = parsedConfig.pps
            }
        }

        if (awaitingKeyFrame.get()) {
            if (!isKeyFrame && !isConfig) {
                return
            }
            if (isKeyFrame) {
                awaitingKeyFrame.set(false)
            }
        }

        val codecFlags = when {
            isConfig && !isKeyFrame -> MediaCodec.BUFFER_FLAG_CODEC_CONFIG
            isKeyFrame -> MediaCodec.BUFFER_FLAG_KEY_FRAME
            else -> 0
        }

        if (!isConfig || isKeyFrame) {
            writeRecordingSampleIfActive(
                packet = packet,
                payloadLength = payloadLength.toInt(),
                width = videoWidth,
                height = videoHeight,
                isKeyframe = isKeyFrame,
                presentationTimeUs = timestampUs,
            )
        }

        synchronized(codecLock) {
            val codec = mediaCodec ?: return
            try {
                val inputIndex = codec.dequeueInputBuffer(5_000L)
                if (inputIndex >= 0) {
                    val inputBuffer = codec.getInputBuffer(inputIndex)
                    if (inputBuffer != null) {
                        inputBuffer.clear()
                        inputBuffer.put(packet, PACKET_HEADER_BYTES, payloadLength.toInt())
                        codec.queueInputBuffer(
                            inputIndex,
                            0,
                            payloadLength.toInt(),
                            timestampUs,
                            codecFlags,
                        )
                    }
                } else {
                    // Input queue saturated; wait for next keyframe to prevent decode artifacts.
                    awaitingKeyFrame.set(true)
                    sendControlJson(JSONObject().put("type", "request_idr"))
                }
            } catch (_: Exception) {
                awaitingKeyFrame.set(true)
            }
        }
    }

    private fun handleControlText(text: String) {
        try {
            val json = JSONObject(text)
            when (json.optString("type")) {
                "config" -> {
                    val w = json.optInt("width", videoWidth).coerceAtLeast(2)
                    val h = json.optInt("height", videoHeight).coerceAtLeast(2)
                    val fps = json.optInt("fps", videoFps).coerceIn(1, 60)
                    val bitrateKbps = json.optInt("bitrateKbps", 0)
                    val encoder = json.optString("encoder", "hardware")
                    val displayId = if (json.has("displayId") && !json.isNull("displayId")) {
                        json.optString("displayId")
                    } else {
                        null
                    }

                    val sizeChanged = w != videoWidth || h != videoHeight
                    videoWidth = w
                    videoHeight = h
                    videoFps = fps

                    if (sizeChanged) {
                        clearCachedCodecConfig()
                        textureEntry?.surfaceTexture()?.setDefaultBufferSize(w, h)
                        val targetSurface = surface
                        if (targetSurface != null && playing.get()) {
                            configureDecoderLocked(w, h, fps, targetSurface)
                        }
                    }

                    mainHandler.post {
                        channel.invokeMethod(
                            "onVideoConfig",
                            mapOf(
                                "width" to w,
                                "height" to h,
                                "fps" to fps,
                                "bitrateKbps" to bitrateKbps,
                                "encoder" to encoder,
                                "displayId" to displayId,
                            ),
                        )
                    }
                }
                "state" -> {
                    val state = json.optString("state", "Ready")
                    val message = json.optString("message", "")
                    if (state == "Ready") {
                        awaitingKeyFrame.set(true)
                    }
                    mainHandler.post {
                        channel.invokeMethod(
                            "onVideoState",
                            mapOf("state" to state, "message" to message),
                        )
                    }
                }
                "adapt" -> {
                    val fps = json.optInt("fps", videoFps)
                    val bitrateKbps = json.optInt("bitrateKbps", 0)
                    val reason = json.optString("reason", "backpressure")
                    mainHandler.post {
                        channel.invokeMethod(
                            "onVideoAdapt",
                            mapOf(
                                "fps" to fps,
                                "bitrateKbps" to bitrateKbps,
                                "reason" to reason,
                            ),
                        )
                    }
                }
            }
        } catch (_: Exception) {
            // Ignore malformed control payloads without dropping the stream.
        }
    }

    private fun startDrainLoop() {
        val thread = Thread({
            val bufferInfo = MediaCodec.BufferInfo()
            var lastStatsReportMs = System.currentTimeMillis()
            while (playing.get() && !Thread.currentThread().isInterrupted) {
                var rendered = false
                synchronized(codecLock) {
                    val codec = mediaCodec
                    if (codec != null) {
                        try {
                            val outIndex = codec.dequeueOutputBuffer(bufferInfo, 10_000L)
                            if (outIndex >= 0) {
                                codec.releaseOutputBuffer(outIndex, true)
                                renderedFramesInWindow.incrementAndGet()
                                rendered = true
                            }
                        } catch (_: Exception) {
                            // Codec reconfiguring or shutting down.
                        }
                    }
                }

                val now = System.currentTimeMillis()
                if (now - lastStatsReportMs >= 1000L) {
                    val fps = renderedFramesInWindow.getAndSet(0)
                    lastStatsReportMs = now
                    mainHandler.post {
                        if (playing.get()) {
                            channel.invokeMethod("onVideoStats", mapOf("fps" to fps))
                        }
                    }
                }

                if (!rendered) {
                    try {
                        Thread.sleep(2)
                    } catch (_: InterruptedException) {
                        break
                    }
                }
            }
        }, "CommandPcVideoDecoder")
        thread.isDaemon = true
        drainThread = thread
        thread.start()
    }

    private fun sendReconfigure(
        fps: Int?,
        bitrateKbps: Int?,
        maxShortSide: Int?,
        displayId: String?,
    ): Boolean {
        val payload = JSONObject().put("type", "reconfigure")
        if (fps != null) payload.put("fps", fps)
        if (bitrateKbps != null) payload.put("bitrateKbps", bitrateKbps)
        if (maxShortSide != null) payload.put("maxShortSide", maxShortSide)
        if (displayId != null) payload.put("displayId", displayId)
        return sendControlJson(payload)
    }

    private fun sendControlJson(payload: JSONObject): Boolean {
        val ws = webSocket ?: return false
        return try {
            ws.send(payload.toString())
        } catch (_: Exception) {
            false
        }
    }

    private fun releaseCodecOnlyLocked() {
        val codec = mediaCodec
        mediaCodec = null
        if (codec != null) {
            try {
                codec.stop()
            } catch (_: Exception) {
            }
            try {
                codec.release()
            } catch (_: Exception) {
            }
        }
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
            waitingForRecordingKeyframe = true
            recordingOutputPath = path
            recordingStartUs = 0L
            recordingActive = true
            return path
        }
    }

    private fun clearCachedCodecConfig() {
        synchronized(recordingLock) {
            cachedSps = null
            cachedPps = null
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
            if (waitingForRecordingKeyframe) {
                if (!H264RecordingHelper.canStartMuxer(isKeyframe, cachedSps, cachedPps)) return
                waitingForRecordingKeyframe = false
            }
            try {
                if (!muxerStarted) {
                    val sps = cachedSps ?: return
                    val pps = cachedPps ?: return
                    val format = MediaFormat.createVideoFormat(MIME_H264, width, height)
                    format.setByteBuffer("csd-0", ByteBuffer.wrap(sps))
                    format.setByteBuffer("csd-1", ByteBuffer.wrap(pps))
                    muxerTrackIndex = activeMuxer.addTrack(format)
                    activeMuxer.start()
                    muxerStarted = true
                    recordingStartUs = presentationTimeUs
                }
                val sampleBuffer = H264RecordingHelper.slicePayload(packet, PACKET_HEADER_BYTES, payloadLength)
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
            waitingForRecordingKeyframe = false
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
        clearCachedCodecConfig()
        playing.set(false)
        awaitingKeyFrame.set(true)
        renderedFramesInWindow.set(0)

        val ws = webSocket
        webSocket = null
        try {
            ws?.close(1000, "Stopped")
        } catch (_: Exception) {
        }

        val thread = drainThread
        drainThread = null
        thread?.interrupt()

        synchronized(codecLock) {
            releaseCodecOnlyLocked()
        }

        val currentSurface = surface
        surface = null
        try {
            currentSurface?.release()
        } catch (_: Exception) {
        }

        val entry = textureEntry
        textureEntry = null
        try {
            entry?.release()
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
