package io.github.kismetpro.voidline

import org.json.JSONObject

/** A confirmed session can survive ordinary settings edits, but a previous
 * exit or a revoked inbound grant cannot authorize a new connection. */
internal object RecoveryProfilePolicy {
    fun retained(
        confirmed: String?,
        target: String,
    ): String? =
        confirmed?.takeIf {
            runCatching { compatible(JSONObject(it), JSONObject(target)) }.getOrDefault(false)
        }

    fun compatible(
        previous: JSONObject,
        target: JSONObject,
    ): Boolean {
        val regional = ChainProfileFields.regionEnabled(previous) || ChainProfileFields.regionEnabled(target)
        val inbound = previous.optBoolean("mesh_inbound", false)
        if (!regional && !inbound) return true
        if (previous.optString("id").isBlank() || previous.optString("id") != target.optString("id")) return false
        if (inbound && target.opt("mesh_inbound") != true) return false
        return !regional || ChainProfileFields.selection(previous) == ChainProfileFields.selection(target)
    }

    // A process restart must not prepare Android VPN for a retired target.
    // Admission repeats the catalog check under the deletion lock.
    fun canResume(
        saved: String,
        catalog: () -> JSONObject,
        prepareVpn: () -> Boolean,
    ): Boolean =
        try {
            val profile = JSONObject(saved)
            canRestart(profile, catalog()) && (!VpnReconfigure.tunnelFrontendEnabled(profile) || prepareVpn())
        } catch (_: Exception) {
            false
        }

    // Read the catalog inside the connection admission lock. The process can
    // die between committing a new setting and retiring the old recovery JSON.
    fun canRestart(
        profile: JSONObject,
        catalog: JSONObject,
    ): Boolean {
        val id = profile.opt("id") as? String ?: return false
        if (id.isBlank() || id != catalog.opt("active_profile_id")) return false
        val current = CurrentAccountProfile.find(catalog, id) ?: return false
        return VpnReconfigure.tunnelFrontendEnabled(profile) == VpnReconfigure.tunnelFrontendEnabled(current) &&
            compatible(profile, current)
    }
}
