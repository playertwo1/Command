package br.com.guimaraesdona.companion

import java.nio.ByteBuffer

internal data class AnnexBCodecConfig(
    val sps: ByteArray? = null,
    val pps: ByteArray? = null,
)

/**
 * Pure Kotlin helpers for Android H.264 MP4 recording:
 * - Annex-B SPS/PPS extraction across 3-byte (00 00 01) and 4-byte (00 00 00 01) start codes
 * - Zero-based ByteBuffer payload slicing after the 16-byte WebSocket framing header
 * - Muxer readiness gating and active WebSocket identity checks
 */
internal object H264RecordingHelper {
    private const val NAL_TYPE_MASK = 0x1F
    private const val NAL_TYPE_SPS = 7
    private const val NAL_TYPE_PPS = 8

    fun slicePayload(packet: ByteArray, headerBytes: Int, payloadLength: Int): ByteBuffer {
        require(headerBytes >= 0 && payloadLength >= 0 && headerBytes + payloadLength <= packet.size) {
            "Invalid payload slice bounds: headerBytes=$headerBytes, payloadLength=$payloadLength, packetSize=${packet.size}"
        }
        return ByteBuffer.wrap(packet, headerBytes, payloadLength).slice()
    }

    fun isActiveSocket(activeSocket: Any?, callbackSocket: Any?): Boolean {
        return activeSocket != null && activeSocket === callbackSocket
    }

    fun canStartMuxer(isKeyframe: Boolean, sps: ByteArray?, pps: ByteArray?): Boolean {
        return isKeyframe && sps != null && sps.isNotEmpty() && pps != null && pps.isNotEmpty()
    }

    fun extractSpsPps(data: ByteArray, offset: Int = 0, length: Int = data.size - offset): AnnexBCodecConfig {
        if (offset < 0 || length <= 0 || offset + length > data.size) {
            return AnnexBCodecConfig()
        }
        val end = offset + length
        var sps: ByteArray? = null
        var pps: ByteArray? = null

        var i = offset
        var currentNalStart = -1
        var currentNalHeaderIndex = -1

        while (i < end) {
            val startCodeLen = matchStartCodeLength(data, i, end)
            if (startCodeLen > 0) {
                if (currentNalStart >= 0 && currentNalHeaderIndex < i) {
                    val nalType = data[currentNalHeaderIndex].toInt() and NAL_TYPE_MASK
                    if (nalType == NAL_TYPE_SPS) {
                        sps = data.copyOfRange(currentNalStart, i)
                    } else if (nalType == NAL_TYPE_PPS) {
                        pps = data.copyOfRange(currentNalStart, i)
                    }
                }
                currentNalStart = i
                currentNalHeaderIndex = i + startCodeLen
                i += startCodeLen
            } else {
                i++
            }
        }

        if (currentNalStart >= 0 && currentNalHeaderIndex < end) {
            val nalType = data[currentNalHeaderIndex].toInt() and NAL_TYPE_MASK
            if (nalType == NAL_TYPE_SPS) {
                sps = data.copyOfRange(currentNalStart, end)
            } else if (nalType == NAL_TYPE_PPS) {
                pps = data.copyOfRange(currentNalStart, end)
            }
        }

        return AnnexBCodecConfig(sps = sps, pps = pps)
    }

    private fun matchStartCodeLength(data: ByteArray, index: Int, end: Int): Int {
        if (index + 3 < end &&
            data[index].toInt() == 0 &&
            data[index + 1].toInt() == 0 &&
            data[index + 2].toInt() == 0 &&
            data[index + 3].toInt() == 1
        ) {
            return 4
        }
        if (index + 2 < end &&
            data[index].toInt() == 0 &&
            data[index + 1].toInt() == 0 &&
            data[index + 2].toInt() == 1
        ) {
            return 3
        }
        return 0
    }
}
