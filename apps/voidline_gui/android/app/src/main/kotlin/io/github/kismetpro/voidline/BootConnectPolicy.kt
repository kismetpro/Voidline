package io.github.kismetpro.voidline

import org.json.JSONObject

internal object BootConnectPolicy {
    fun selected(catalog: JSONObject): JSONObject? {
        val id = catalog.opt("active_profile_id") as? String ?: return null
        if (id.isBlank()) return null
        return CurrentAccountProfile.find(catalog, id)?.takeIf { it.opt("auto_connect") == true }
    }

    // An earlier broadcast cannot authorize a different account, even when
    // both accounts have auto-connect enabled.
    fun profile(
        catalog: JSONObject,
        expectedId: String,
        startupEnabled: Boolean,
    ): JSONObject? = if (startupEnabled) selected(catalog)?.takeIf { it.opt("id") == expectedId } else null

    fun canStart(
        candidate: JSONObject,
        catalog: JSONObject,
        startupEnabled: Boolean,
    ): Boolean {
        val current = profile(catalog, candidate.optString("id"), startupEnabled) ?: return false
        return VpnReconfigure.tunnelFrontendEnabled(candidate) == VpnReconfigure.tunnelFrontendEnabled(current) &&
            RecoveryProfilePolicy.canRestart(candidate, catalog)
    }
}
