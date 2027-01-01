package io.github.kismetpro.voidline

import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test
import java.io.IOException

class TileControlPolicyTest {
    @Test
    fun aProxyOnlyRecoveryTargetIsNeverShownAsAnActiveVpn() {
        val legacy = """{"mode":"socks5"}"""
        val proxyOnly = """{"mode":"vpn","frontends":{"tunnel":false}}"""
        for (profile in listOf(null, legacy, proxyOnly)) {
            assertEquals(QuickSettingsTileState.inactive(), TileControlPolicy.recoveryPresentation { profile })
        }
    }

    @Test
    fun aSavedTunnelOrUnreadableProfileNeedsLiveConfirmation() {
        val legacy = """{"mode":"vpn"}"""
        val tunnel = """{"mode":"socks5","frontends":{"tunnel":true}}"""
        for (profile in listOf(legacy, tunnel, "{", """{"frontends":{"tunnel":123}}""")) {
            assertEquals(
                QuickSettingsTileState.pending("checking"),
                TileControlPolicy.recoveryPresentation { profile },
            )
        }
    }

    @Test
    fun failedRecoveryReadKeepsTheTileUnknownAndActionableWithoutCrashingTheVpnProcess() {
        listOf(IOException("Policy is unavailable"), IllegalStateException("Policy is corrupt")).forEach { failure ->
            val presentation = TileControlPolicy.recoveryPresentation { throw failure }
            assertEquals(
                QuickSettingsTileState.Presentation(QuickSettingsTileState.State.INACTIVE, "checking"),
                presentation,
            )
        }
    }

    @Test
    fun tileRefreshAndToggleNeverLoadFullDiagnostics() {
        val compact = mapOf("phase" to "connected", "tile_vpn_active" to true)
        listOf(VoidlineVpnService.MSG_TILE_SNAPSHOT, VoidlineVpnService.MSG_TILE_TOGGLE).forEach { request ->
            val reply =
                TileControlPolicy.snapshotFor(
                    request,
                    tileSnapshot = { compact },
                    fullSnapshot = { error("Tile replies must not load the native diagnostic provider") },
                )
            assertSame(compact, reply)
            assertEquals(
                QuickSettingsTileState.active(),
                QuickSettingsTileState.fromSnapshot(reply["phase"] as String, reply["tile_vpn_active"] as Boolean),
            )
        }
    }

    @Test
    fun uiAndCleanupRepliesRetainTheFullSnapshot() {
        val full = mapOf("phase" to "error", "pending_cleanup" to true, "direct_dns_configuration" to "invalid")
        listOf(
            VoidlineVpnService.MSG_SNAPSHOT,
            VoidlineVpnService.MSG_DISCONNECT,
            VoidlineVpnService.MSG_CLEAR_ALL_DATA,
        ).forEach { request ->
            val reply =
                TileControlPolicy.snapshotFor(
                    request,
                    tileSnapshot = { error("UI and cleanup replies need the full snapshot") },
                    fullSnapshot = { full },
                )
            assertSame(full, reply)
            assertEquals(true, reply["pending_cleanup"])
            assertEquals("invalid", reply["direct_dns_configuration"])
        }
    }
}
