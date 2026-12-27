package br.com.guimaraesdona.companion

import br.com.guimaraesdona.companion.CommandMediaPlaybackService.StartOperation
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CommandMediaPlaybackServiceTest {

    @Test
    fun rapidUpdateThenClearWithNullState_promotesForegroundBeforeStopping() {
        val decision = CommandMediaPlaybackService.resolveStartCommandDecision(
            action = CommandMediaPlaybackService.ACTION_UPDATE,
            hasPayload = false,
            isForeground = false,
            startedAsForeground = true,
        )

        assertTrue(decision.promoteMinimalForegroundFirst)
        assertEquals(StartOperation.CLEAR_AND_STOP, decision.operation)
    }

    @Test
    fun foregroundStartedClearAction_promotesForegroundBeforeStopping() {
        val decision = CommandMediaPlaybackService.resolveStartCommandDecision(
            action = CommandMediaPlaybackService.ACTION_CLEAR,
            hasPayload = false,
            isForeground = false,
            startedAsForeground = true,
        )

        assertTrue(decision.promoteMinimalForegroundFirst)
        assertEquals(StartOperation.CLEAR_AND_STOP, decision.operation)
    }

    @Test
    fun clearActionWhenAlreadyForeground_doesNotRePromoteMinimalNotification() {
        val decision = CommandMediaPlaybackService.resolveStartCommandDecision(
            action = CommandMediaPlaybackService.ACTION_CLEAR,
            hasPayload = false,
            isForeground = true,
            startedAsForeground = true,
        )

        assertFalse(decision.promoteMinimalForegroundFirst)
        assertEquals(StartOperation.CLEAR_AND_STOP, decision.operation)
    }

    @Test
    fun activeUpdateWithPayload_appliesPayloadDirectly() {
        val decision = CommandMediaPlaybackService.resolveStartCommandDecision(
            action = CommandMediaPlaybackService.ACTION_UPDATE,
            hasPayload = true,
            isForeground = false,
            startedAsForeground = true,
        )

        assertFalse(decision.promoteMinimalForegroundFirst)
        assertEquals(StartOperation.APPLY_PAYLOAD, decision.operation)
    }

    @Test
    fun volumeUpdateWhenAlreadyRunningNormally_updatesVolumeWithoutStopping() {
        val decision = CommandMediaPlaybackService.resolveStartCommandDecision(
            action = CommandMediaPlaybackService.ACTION_UPDATE_VOLUME,
            hasPayload = true,
            isForeground = true,
            startedAsForeground = false,
        )

        assertFalse(decision.promoteMinimalForegroundFirst)
        assertEquals(StartOperation.UPDATE_VOLUME, decision.operation)
    }

    @Test
    fun foregroundStartedVolumeUpdateWithoutForeground_promotesAndStopsSafely() {
        val decision = CommandMediaPlaybackService.resolveStartCommandDecision(
            action = CommandMediaPlaybackService.ACTION_UPDATE_VOLUME,
            hasPayload = false,
            isForeground = false,
            startedAsForeground = true,
        )

        assertTrue(decision.promoteMinimalForegroundFirst)
        assertEquals(StartOperation.UPDATE_VOLUME_AND_STOP, decision.operation)
    }

    @Test
    fun nonForegroundNullState_clearsWithoutMinimalPromotion() {
        val decision = CommandMediaPlaybackService.resolveStartCommandDecision(
            action = CommandMediaPlaybackService.ACTION_UPDATE,
            hasPayload = false,
            isForeground = false,
            startedAsForeground = false,
        )

        assertFalse(decision.promoteMinimalForegroundFirst)
        assertEquals(StartOperation.CLEAR_AND_STOP, decision.operation)
    }
}
