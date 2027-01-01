package io.github.kismetpro.voidline

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BootConnectPolicyTest {
    @Test
    fun bootUsesCurrentActiveAccountAndItsCurrentFlag() {
        val catalog = """{"active_profile_id":"new","profiles":[
            {"id":"old","auto_connect":true},{"id":"new","auto_connect":false}]}"""
        assertNull(BootConnectPolicy.selected(JSONObject(catalog)))
        val updated = JSONObject(catalog)
        updated.getJSONArray("profiles").getJSONObject(1).put("auto_connect", true)
        assertEquals("new", BootConnectPolicy.selected(updated)?.getString("id"))
        updated.put("active_profile_id", "deleted")
        assertNull(BootConnectPolicy.selected(updated))
    }

    @Test
    fun delayedBootCannotFollowAnAccountSwitchOrOverrideEitherOptOut() {
        val catalog =
            JSONObject(
                """{"active_profile_id":"a","profiles":[
                    {"id":"a","auto_connect":true},{"id":"b","auto_connect":true}]}""",
            )
        val candidate = JSONObject(requireNotNull(BootConnectPolicy.selected(catalog)).toString())
        assertTrue(BootConnectPolicy.canStart(candidate, catalog, startupEnabled = true))
        assertFalse(BootConnectPolicy.canStart(candidate, catalog, startupEnabled = false))
        catalog.put("active_profile_id", "b")
        assertNull(BootConnectPolicy.profile(catalog, "a", startupEnabled = true))
        assertFalse(BootConnectPolicy.canStart(candidate, catalog, startupEnabled = true))
        catalog.put("active_profile_id", "a")
        val account = catalog.getJSONArray("profiles").getJSONObject(0)
        for (flag in listOf(false, "true", JSONObject.NULL)) {
            account.put("auto_connect", flag)
            assertFalse(BootConnectPolicy.canStart(candidate, catalog, startupEnabled = true))
        }
    }

    @Test
    fun admissionRechecksTheTunnelAndInboundGrantAfterReadingTheProfile() {
        val catalog =
            JSONObject(
                """{"active_profile_id":"a","profiles":[
                    {"id":"a","auto_connect":true,"frontends":{"tunnel":true},"mesh_inbound":true}]}""",
            )
        val candidate = JSONObject(requireNotNull(BootConnectPolicy.profile(catalog, "a", true)).toString())
        val account = catalog.getJSONArray("profiles").getJSONObject(0)
        account.getJSONObject("frontends").put("tunnel", false)
        assertFalse(BootConnectPolicy.canStart(candidate, catalog, startupEnabled = true))
        account.getJSONObject("frontends").put("tunnel", true)
        account.put("mesh_inbound", false)
        assertFalse(BootConnectPolicy.canStart(candidate, catalog, startupEnabled = true))
    }
}
