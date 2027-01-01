package io.github.kismetpro.voidline

import android.content.Intent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ShortcutLaunchTest {
    @Test
    fun freshIntentsDispatchOnlyRecognizedShortcuts() {
        val flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        assertEquals(
            VoidlineVpnService.ACTION_CONNECT_LAST,
            ShortcutLaunch.from(MainActivity.ACTION_SHORTCUT_CONNECT, false, flags)?.serviceAction,
        )
        assertEquals(
            VoidlineVpnService.ACTION_DISCONNECT,
            ShortcutLaunch.from(MainActivity.ACTION_SHORTCUT_DISCONNECT, false, flags)?.serviceAction,
        )
        assertEquals(ShortcutLaunch.PROFILES, ShortcutLaunch.from(MainActivity.ACTION_SHORTCUT_PROFILES, false, flags))
        assertNull(ShortcutLaunch.from(Intent.ACTION_MAIN, false, flags))
        assertNull(ShortcutLaunch.from(null, false, flags))
    }

    @Test
    fun restoringOrReopeningFromRecentsDoesNotReplayCommands() {
        val flags = Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY or Intent.FLAG_ACTIVITY_SINGLE_TOP
        for (action in listOf(
            MainActivity.ACTION_SHORTCUT_CONNECT,
            MainActivity.ACTION_SHORTCUT_DISCONNECT,
            MainActivity.ACTION_SHORTCUT_PROFILES,
        )) {
            assertNull(ShortcutLaunch.from(action, true, 0))
            assertNull(ShortcutLaunch.from(action, false, flags))
        }
    }
}
