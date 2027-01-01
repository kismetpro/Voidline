package io.github.kismetpro.voidline

import org.json.JSONObject

/** Quick Settings and launcher shortcuts may only start a current VPN profile. */
internal object TileControlPolicy {
    // SystemUI can request another snapshot while the click is still binding.
    // Only the click's own reply, timeout or unbind can release its slot.
    class Requests<T : Any> {
        private var toggle: T? = null
        private var lastClick: Long? = null

        fun begin(
            owner: T,
            isToggle: Boolean,
            now: Long,
        ): Boolean {
            if (toggle != null) return false
            if (!isToggle) return true
            val previous = lastClick
            if (previous != null && now - previous < 1_000L) return false
            lastClick = now
            toggle = owner
            return true
        }

        fun finish(owner: T) {
            if (toggle === owner) toggle = null
        }
    }

    // The tile shares the VPN process. Losing SystemUI must not abort a
    // connection transition or prevent the service from releasing its TUN.
    fun trySystemUi(action: () -> Unit): Boolean =
        try {
            action()
            true
        } catch (_: RuntimeException) {
            false
        }

    // Both a consent prompt and a failed system call require the app UI.
    fun vpnReady(prepare: () -> Boolean): Boolean =
        try {
            prepare()
        } catch (_: Exception) {
            false
        }

    // The last connection identifies the account and its retry intent. Only
    // the current catalog can authorize the VPN frontend for that account.
    fun vpnProfile(
        last: JSONObject,
        catalog: JSONObject,
    ): JSONObject? {
        val current = currentVpn(last, catalog) ?: return null
        return JSONObject(current.toString()).put("continuous", last.optBoolean("continuous", false))
    }

    fun canStart(
        candidate: JSONObject,
        catalog: JSONObject,
    ): Boolean {
        val current = currentVpn(candidate, catalog) ?: return false
        return VpnReconfigure.tunnelFrontendEnabled(candidate) && RecoveryProfilePolicy.compatible(candidate, current)
    }

    private fun currentVpn(
        last: JSONObject,
        catalog: JSONObject,
    ): JSONObject? {
        val id = last.opt("id") as? String ?: return null
        if (id.isBlank() || id != catalog.opt("active_profile_id")) return null
        return CurrentAccountProfile.find(catalog, id)?.takeIf { VpnReconfigure.tunnelFrontendEnabled(it) }
    }

    fun recoveryPresentation(recoveryProfile: () -> String?): QuickSettingsTileState.Presentation =
        try {
            // Recovery records describe the desired frontend, not a live VPN.
            val profile = recoveryProfile()
            if (profile != null && VpnReconfigure.tunnelFrontendEnabled(profile)) {
                QuickSettingsTileState.pending("checking")
            } else {
                QuickSettingsTileState.inactive()
            }
        } catch (_: Exception) {
            // A failed read is unknown; it must not crash the colocated VPN process.
            QuickSettingsTileState.pending("checking")
        }

    inline fun <T> snapshotFor(
        what: Int,
        tileSnapshot: () -> T,
        fullSnapshot: () -> T,
    ): T =
        when (what) {
            VoidlineVpnService.MSG_TILE_SNAPSHOT, VoidlineVpnService.MSG_TILE_TOGGLE -> tileSnapshot()
            else -> fullSnapshot()
        }
}
