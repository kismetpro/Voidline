package io.github.kismetpro.voidline

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ServiceForegroundStateTest {
    private val calls = mutableListOf<String>()

    private fun state(refuseEnter: Boolean = false) =
        ServiceForegroundState(
            enter = { status ->
                if (refuseEnter) throw IllegalStateException("foreground start not allowed")
                calls += "enter:$status"
            },
            leave = { calls += "leave" },
        )

    @Test
    fun idleRejectedStartEntersForegroundBeforeLeaving() {
        val foreground = state()

        foreground.acknowledgeStart { "Voidline VPN" }

        assertEquals(listOf("enter:Voidline VPN", "leave"), calls)
        assertFalse(foreground.active)
    }

    @Test
    fun liveSessionNotificationIsNeitherReplacedNorRemoved() {
        val foreground = state()
        foreground.promote("Connected")
        calls.clear()

        foreground.acknowledgeStart { error("A foreground session needs no acknowledgement") }

        assertEquals(emptyList<String>(), calls)
        assertTrue(foreground.active)
    }

    @Test
    fun refusedPlainStartPromotionLeavesServiceIdle() {
        val foreground = state(refuseEnter = true)

        foreground.acknowledgeStart { "Voidline VPN" }

        assertEquals(emptyList<String>(), calls)
        assertFalse(foreground.active)
    }

    @Test
    fun localeAndCleanupUpdatesCannotRepostARetiredNotification() {
        val foreground = state()
        foreground.refresh { calls += "idle" }
        foreground.promote("Preparing")
        foreground.refresh { calls += "connected" }
        foreground.demote()
        foreground.refresh { calls += "disconnecting" }
        foreground.refresh { calls += "cleanup failed" }
        assertEquals(listOf("enter:Preparing", "connected", "leave"), calls)
    }

    @Test
    fun rejectedStatusRefreshDoesNotStopCleanupOrTheNextSession() {
        val foreground = state()
        foreground.promote("First")
        foreground.refresh { throw SecurityException("notification unavailable") }
        assertTrue(foreground.active)
        foreground.demote()
        foreground.promote("Second")
        foreground.refresh { calls += "new status" }
        assertEquals(listOf("enter:First", "leave", "enter:Second", "new status"), calls)
    }

    @Test
    fun demotedSessionMustAcknowledgeTheNextStartAgain() {
        val foreground = state()
        foreground.promote("Preparing")
        foreground.demote()
        calls.clear()

        foreground.acknowledgeStart { "Disconnecting" }

        assertEquals(listOf("enter:Disconnecting", "leave"), calls)
        assertFalse(foreground.active)
    }
}
