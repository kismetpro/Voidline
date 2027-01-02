package io.github.kismetpro.voidline

import android.content.Intent
import org.junit.Assert.assertEquals
import org.junit.Test

class AndroidShortcutControllerTest {
    private val actions = mutableListOf<String>()

    private fun deliver(
        action: String?,
        flags: Int = Intent.FLAG_ACTIVITY_SINGLE_TOP,
        restoring: Boolean = false,
    ) {
        AndroidShortcutController.dispatch(
            action,
            flags,
            restoring,
            openProfiles = { actions.add("profiles") },
            startService = { actions.add(it) },
        )
    }

    @Test
    fun restoringTheOriginalTaskDoesNotRepeatAnyShortcut() {
        val shortcuts =
            listOf(
                MainActivity.ACTION_SHORTCUT_CONNECT,
                MainActivity.ACTION_SHORTCUT_DISCONNECT,
                MainActivity.ACTION_SHORTCUT_PROFILES,
            )
        for (action in shortcuts) {
            deliver(action, restoring = true)
            deliver(action, flags = Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        assertEquals(emptyList<String>(), actions)
    }

    @Test
    fun aFreshIntentStillWorksAfterRestoringAndIgnoresUnrelatedActions() {
        deliver(MainActivity.ACTION_SHORTCUT_CONNECT)
        deliver(MainActivity.ACTION_SHORTCUT_CONNECT, restoring = true)
        deliver(Intent.ACTION_MAIN)
        deliver(null)
        deliver(MainActivity.ACTION_SHORTCUT_DISCONNECT)
        deliver(MainActivity.ACTION_SHORTCUT_PROFILES)
        assertEquals(
            listOf(VoidlineVpnService.ACTION_CONNECT_LAST, VoidlineVpnService.ACTION_DISCONNECT, "profiles"),
            actions,
        )
    }
}
