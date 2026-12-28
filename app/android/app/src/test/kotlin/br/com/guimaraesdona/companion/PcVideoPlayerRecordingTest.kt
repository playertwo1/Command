package br.com.guimaraesdona.companion

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PcVideoPlayerRecordingTest {
    @Test
    fun slicePayloadStartsAtZeroWithExactH264Bytes() {
        val header = ByteArray(16) { (it + 1).toByte() }
        val payload = byteArrayOf(0x00, 0x00, 0x00, 0x01, 0x65, 0x88.toByte(), 0x84.toByte(), 0x21)
        val packet = header + payload

        val sliced = H264RecordingHelper.slicePayload(packet, headerBytes = 16, payloadLength = payload.size)

        assertEquals(0, sliced.position())
        assertEquals(payload.size, sliced.limit())
        assertEquals(payload.size, sliced.remaining())
        assertEquals(16, sliced.arrayOffset())

        val extracted = ByteArray(sliced.remaining())
        sliced.get(extracted)
        assertArrayEquals(payload, extracted)
    }

    @Test
    fun extractSpsPpsParsesFourByteAndThreeByteStartCodes() {
        val sps = byteArrayOf(0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0x00, 0x1F)
        val pps = byteArrayOf(0x00, 0x00, 0x01, 0x68, 0xCE.toByte(), 0x3C, 0x80.toByte())
        val idr = byteArrayOf(0x00, 0x00, 0x00, 0x01, 0x65, 0x88.toByte(), 0x80.toByte())
        val packet = ByteArray(16) + sps + pps + idr

        val config = H264RecordingHelper.extractSpsPps(packet, offset = 16, length = sps.size + pps.size + idr.size)

        assertNotNull(config.sps)
        assertNotNull(config.pps)
        assertArrayEquals(sps, config.sps)
        assertArrayEquals(pps, config.pps)
    }

    @Test
    fun extractSpsPpsReturnsNullWhenOnlySliceNalsPresent() {
        val nonIdr = byteArrayOf(0x00, 0x00, 0x00, 0x01, 0x41, 0x9A.toByte(), 0x24)
        val config = H264RecordingHelper.extractSpsPps(nonIdr)

        assertNull(config.sps)
        assertNull(config.pps)
    }

    @Test
    fun canStartMuxerRequiresKeyframeAndBothSpsAndPps() {
        val sps = byteArrayOf(0x00, 0x00, 0x00, 0x01, 0x67, 0x42)
        val pps = byteArrayOf(0x00, 0x00, 0x00, 0x01, 0x68, 0xCE.toByte())

        assertFalse(H264RecordingHelper.canStartMuxer(isKeyframe = false, sps = sps, pps = pps))
        assertFalse(H264RecordingHelper.canStartMuxer(isKeyframe = true, sps = null, pps = pps))
        assertFalse(H264RecordingHelper.canStartMuxer(isKeyframe = true, sps = sps, pps = null))
        assertTrue(H264RecordingHelper.canStartMuxer(isKeyframe = true, sps = sps, pps = pps))
    }

    @Test
    fun isActiveSocketRejectsStaleOrNullSockets() {
        val oldSocket = Any()
        val newSocket = Any()

        assertFalse(H264RecordingHelper.isActiveSocket(activeSocket = null, callbackSocket = oldSocket))
        assertFalse(H264RecordingHelper.isActiveSocket(activeSocket = newSocket, callbackSocket = oldSocket))
        assertTrue(H264RecordingHelper.isActiveSocket(activeSocket = newSocket, callbackSocket = newSocket))
    }
}
