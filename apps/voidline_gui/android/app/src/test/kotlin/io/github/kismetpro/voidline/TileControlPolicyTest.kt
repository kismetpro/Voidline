package io.github.kismetpro.voidline

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

class TileControlPolicyTest {
    @Test
    fun listeningRefreshCannotCancelAnInflightClickOrScheduleAnotherToggle() {
        val requests = TileControlPolicy.Requests<Any>()
        val snapshot = Any()
        val first = Any()
        val next = Any()
        assertTrue(requests.begin(snapshot, false, 0))
        assertTrue(requests.begin(first, true, 10))
        requests.finish(snapshot)
        assertFalse(requests.begin(Any(), false, 30))
        assertFalse(requests.begin(next, true, 2_000))
        requests.finish(first)
        assertTrue(requests.begin(next, true, 3_010))
        requests.finish(first)
        assertFalse(requests.begin(Any(), false, 3_020))
        requests.finish(next)
        assertFalse(requests.begin(Any(), true, 3_030))
        assertTrue(requests.begin(Any(), false, 3_040))
        assertTrue(requests.begin(Any(), true, 4_010))
    }

    @Test
    fun aRejectedTileRefreshDoesNotBlockVpnWorkOrTheNextRefresh() {
        assertFalse(TileControlPolicy.trySystemUi { throw SecurityException("user changed") })
        assertFalse(TileControlPolicy.trySystemUi { throw IllegalStateException("SystemUI stopped") })
        var attempts = 0
        assertTrue(TileControlPolicy.trySystemUi { attempts++ })
        assertEquals(1, attempts)
    }

    @Test
    fun quickStartNeedsConfirmedPermissionAndCanRetryAfterSystemFailure() {
        assertFalse(TileControlPolicy.vpnReady { false })
        assertFalse(TileControlPolicy.vpnReady { throw SecurityException("user changed") })
        assertFalse(TileControlPolicy.vpnReady { throw IllegalStateException("VPN service unavailable") })
        assertTrue(TileControlPolicy.vpnReady { true })
    }

    @Test
    fun shortcutUsesCurrentVpnSettingsAndKeepsOnlyThePreviousRetryIntent() {
        val last = JSONObject("""{"id":"a","mode":"vpn","mtu":1400,"continuous":true}""")
        val catalog =
            JSONObject(
                """{"active_profile_id":"a","profiles":[
                    {"id":"a","mode":"socks5","mtu":1300,"auto_connect":false,"frontends":{"tunnel":true}}],
                    "shared_network_profile":{"routing":{"ads_enabled":true}}}""",
            )
        val candidate = requireNotNull(TileControlPolicy.vpnProfile(last, catalog))
        assertTrue(candidate.getBoolean("continuous"))
        assertEquals(1300, candidate.getInt("mtu"))
        assertTrue(candidate.getJSONObject("routing").getBoolean("ads_enabled"))
        assertTrue(TileControlPolicy.canStart(candidate, catalog))
        val current = catalog.getJSONArray("profiles").getJSONObject(0)
        current.getJSONObject("frontends").put("tunnel", false)
        assertNull(TileControlPolicy.vpnProfile(last, catalog))
        assertFalse(TileControlPolicy.canStart(candidate, catalog))
    }

    @Test
    fun shortcutDoesNotReconnectAnInactiveAccountEvenWhenBothHaveVpnEnabled() {
        val last = JSONObject("""{"id":"a","mode":"vpn"}""")
        val catalog =
            JSONObject(
                """{"active_profile_id":"b","profiles":[{"id":"a","mode":"vpn"},{"id":"b","mode":"vpn"}]}""",
            )
        assertNull(TileControlPolicy.vpnProfile(last, catalog))
        assertFalse(TileControlPolicy.canStart(last, catalog))
        catalog.put("active_profile_id", "a")
        assertTrue(TileControlPolicy.canStart(last, catalog))
        assertFalse(TileControlPolicy.canStart(last.put("mode", "socks5"), catalog))
    }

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
