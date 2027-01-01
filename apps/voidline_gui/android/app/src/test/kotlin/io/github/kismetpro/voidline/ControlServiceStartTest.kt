package io.github.kismetpro.voidline

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ControlServiceStartTest {
    @Test
    fun generationNRetainCannotStopGenerationNPlusOneConnection() {
        assertEquals(
            ControlServiceStart.Decision.RETAIN_REPLACEMENT,
            ControlServiceStart.decide(4, 5, true, true, true, false, false, false),
        )
        assertEquals(
            ControlServiceStart.Decision.RETAIN_REPLACEMENT,
            ControlServiceStart.decide(4, 5, true, false, false, false, false, false),
        )
    }

    @Test
    fun cancelledConnectionStillOwnsItsPendingCleanupAndRetainedTunnel() {
        assertEquals(
            ControlServiceStart.Decision.RETAIN_REPLACEMENT,
            ControlServiceStart.decide(4, 5, false, false, true, true, false, true),
        )
        assertEquals(
            ControlServiceStart.Decision.RETAIN_REPLACEMENT,
            ControlServiceStart.decide(4, 5, false, false, false, false, false, true),
        )
        assertEquals(
            ControlServiceStart.Decision.STOP_IDLE,
            ControlServiceStart.decide(4, 5, false, false, false, false, false, false),
        )
    }

    @Test
    fun rejectedStartedConnectKeepsARunningProxyOnlySession() {
        // A proxy-only session owns no TUN; its wanted profile and runtime still own the service.
        assertEquals(
            ControlServiceStart.Decision.RETAIN_CURRENT,
            ControlServiceStart.decide(5, 5, true, true, false, false, false, false),
        )
        assertEquals(
            ControlServiceStart.Decision.STOP_IDLE,
            ControlServiceStart.decide(5, 5, false, false, false, false, false, false),
        )
    }

    @Test
    fun tileRetainTargetsTheAdmittedSessionAndDoesNotRestartAnExistingOwner() {
        val requests = mutableListOf<Long>()
        assertTrue(ControlServiceStart.requestOwnership(false, 3) { requests += it })
        assertTrue(ControlServiceStart.requestOwnership(true, 4) { requests += it })
        assertEquals(listOf(4L), requests)
        val expected = requests.single()
        assertEquals(
            ControlServiceStart.Decision.RETAIN_CURRENT,
            ControlServiceStart.decide(expected, 4, true, false, false, false, false, false),
        )
        assertEquals(
            ControlServiceStart.Decision.STOP_IDLE,
            ControlServiceStart.decide(expected, 5, false, false, false, false, false, false),
        )
        assertEquals(
            ControlServiceStart.Decision.RETAIN_REPLACEMENT,
            ControlServiceStart.decide(expected, 6, true, true, true, false, false, false),
        )
    }

    @Test
    fun foregroundAdmissionFailureOccursBeforeAnyCallerMutation() {
        val state = mutableMapOf("profile" to "retained", "tunnel" to "owned", "intent" to "existing")
        val before = state.toMap()
        val accepted =
            ControlServiceStart.requestOwnership(false, 3) {
                throw IllegalStateException("foreground admission rejected")
            }
        if (accepted) state["intent"] = "replacement"
        assertFalse(accepted)
        assertEquals(before, state)
    }
}
