package io.github.kismetpro.voidline

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class RecoveryProfilePolicyTest {
    @get:Rule
    val temporary = TemporaryFolder()

    private fun profile(
        country: String? = null,
        mesh: Boolean = false,
    ): JSONObject =
        JSONObject()
            .put("id", "account")
            .put("mesh_inbound", mesh)
            .put("exit_region", country?.let { JSONObject().put("enabled", true).put("country", it) })

    private fun catalog(target: JSONObject): JSONObject =
        JSONObject().put("active_profile_id", "account").put("profiles", JSONArray().put(target))

    @Test
    fun serviceRestartChecksTheAccountBeforePreparingVpnAndHandlesPermissionFailures() {
        val vpn = profile("JP").put("mode", "vpn")
        val proxy = profile("JP").put("mode", "socks5")
        val disabled = profile("JP").put("mode", "vpn").put("frontends", JSONObject().put("tunnel", false))
        var preparations = 0

        fun resume(
            saved: JSONObject,
            current: JSONObject,
        ) = RecoveryProfilePolicy.canResume(saved.toString(), { current }) {
            preparations++
            true
        }

        assertFalse(resume(vpn, catalog(vpn).put("active_profile_id", "other")))
        assertFalse(resume(vpn, catalog(profile("CA").put("mode", "vpn"))))
        assertFalse(resume(vpn, catalog(disabled)))
        assertFalse(resume(proxy, catalog(vpn)))
        assertTrue(resume(proxy, catalog(disabled)))
        assertFalse(RecoveryProfilePolicy.canResume(vpn.toString(), { error("unavailable") }) { true })
        assertEquals(0, preparations)
        assertTrue(resume(vpn, catalog(vpn)))
        assertEquals(1, preparations)
        assertFalse(RecoveryProfilePolicy.canResume(vpn.toString(), { catalog(vpn) }) { false })
        assertFalse(RecoveryProfilePolicy.canResume(vpn.toString(), { catalog(vpn) }) { throw SecurityException() })
        assertFalse(RecoveryProfilePolicy.canResume("{", { catalog(vpn) }) { true })
    }

    @Test
    fun turningOffTunnelAfterPermissionCheckBlocksAdmissionUnderTheDeletionLock() {
        val vpn = profile().put("mode", "vpn")
        val current = profile().put("mode", "socks5").put("frontends", JSONObject().put("tunnel", true))
        val profiles = catalog(current)
        val saved = vpn.toString()
        assertTrue(RecoveryProfilePolicy.canResume(saved, { profiles }) { true })
        current.getJSONObject("frontends").put("tunnel", false)
        val store = AtomicPolicyStore(File(temporary.root, "recovery.json"))
        val key = VoidlineVpnService.RECOVERY_PROFILE
        val editor = store.edit().putString(key, saved)
        assertFalse(editor.commitForConnection(explicit = false) { RecoveryProfilePolicy.canRestart(vpn, profiles) })
        assertNull(store.checkedRecoveryProfile(key))
    }

    @Test
    fun oldRegionAndRevokedMeshCannotRestartEvenBeforeRecoveryWrite() {
        val japan = profile("JP")
        val canada = profile("CA")
        for ((previous, target) in listOf(
            japan to canada,
            japan to profile(),
            profile() to canada,
            profile(mesh = true) to profile(),
            profile("JP", mesh = true) to japan,
        )) {
            assertNull(RecoveryProfilePolicy.retained(previous.toString(), target.toString()))
            assertFalse(RecoveryProfilePolicy.canRestart(previous, catalog(target)))
            assertTrue(RecoveryProfilePolicy.canRestart(target, catalog(target)))
        }
        assertFalse(RecoveryProfilePolicy.canRestart(japan, catalog(japan).put("active_profile_id", "other")))
        assertFalse(RecoveryProfilePolicy.canRestart(japan, catalog(japan).put("profiles", JSONArray())))
        assertNull(RecoveryProfilePolicy.retained(japan.toString(), "{"))
    }

    @Test
    fun changingManualHelperOrAccessRequiresNewConfirmation() {
        fun manual(
            revision: String = "a",
            direct: Boolean = false,
            port: Int = 1080,
        ): JSONObject {
            val helper =
                JSONObject()
                    .put("source", "socks5_proxy")
                    .put("profile_id", "helper")
                    .put("revision", revision)
                    .put("endpoint_override", JSONObject().put("host", "proxy.example").put("port", port))
            val region = JSONObject().put("enabled", true).put("direct", direct).put("custom", helper)
            return profile().put("exit_region", region)
        }
        val previous = manual()
        for (target in listOf(manual(revision = "b"), manual(direct = true), manual(port = 1081), profile("CA"))) {
            assertFalse(RecoveryProfilePolicy.canRestart(previous, catalog(target)))
        }
        val updated = manual().put("mtu", 1340)
        assertTrue(RecoveryProfilePolicy.canRestart(previous, catalog(updated)))
        assertEquals(previous.toString(), RecoveryProfilePolicy.retained(previous.toString(), updated.toString()))
    }

    @Test
    fun crashDuringHandoffRetainsCleanupOwnersButNoOldAuthorization() {
        val file = File(temporary.root, "recovery.json")
        val previous = profile("JP").toString()
        val target = profile("CA").toString()
        val key = VoidlineVpnService.RECOVERY_PROFILE
        val last = VoidlineVpnService.LAST_PROFILE
        val store = AtomicPolicyStore(file)
        assertTrue(
            store
                .edit()
                .protectProfiles(previous)
                .putString(key, previous)
                .commitForConnection(),
        )
        val recovery = RecoveryProfilePolicy.retained(previous, target)
        assertTrue(
            store
                .edit()
                .protectProfiles(previous, target, recovery)
                .putString(key, recovery)
                .putString(last, target)
                .commitForConnection(explicit = false),
        )
        val reopened = AtomicPolicyStore(file)
        assertNull(reopened.checkedRecoveryProfile(key))
        assertEquals(target, reopened.getString(last, null))
        assertNull(reopened.whileProfileIdle(key, "account") { "deleted" })
        // A native rejection can keep the old session alive, but must not
        // reinstate that session as a restart target.
        val retained = RecoveryProfilePolicy.retained(previous, target)
        assertTrue(
            reopened
                .edit()
                .protectProfiles(previous)
                .putString(key, retained)
                .commit(),
        )
        assertNull(AtomicPolicyStore(file).checkedRecoveryProfile(key))
        assertFalse(
            reopened
                .edit()
                .putString(key, previous)
                .commitForConnection(explicit = false) {
                    RecoveryProfilePolicy.canRestart(JSONObject(previous), catalog(JSONObject(target)))
                },
        )
        assertNull(reopened.checkedRecoveryProfile(key))
        assertTrue(
            reopened
                .edit()
                .protectProfiles(target)
                .putString(key, target)
                .commit(),
        )
        assertEquals(target, AtomicPolicyStore(file).checkedRecoveryProfile(key))
        assertTrue(reopened.revokeRecovery(key, holdOwners = true))
        assertTrue(reopened.finishStop())
        assertEquals("deleted", reopened.whileProfileIdle(key, "account") { "deleted" })
    }
}
