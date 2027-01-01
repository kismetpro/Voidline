package io.github.kismetpro.voidline

/** Keeps tile presentation separate from full diagnostics and contains recovery-read failures. */
internal object TileControlPolicy {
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
