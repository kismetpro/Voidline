package io.github.kismetpro.voidline

/** Platform-free mapping between the engine state machine and the three Android tile states. */
internal object QuickSettingsTileState {
    enum class State {
        ACTIVE,
        INACTIVE,
        UNAVAILABLE,
    }

    data class Presentation(
        val state: State,
        val subtitle: String?,
    )

    fun active(subtitle: String = "connected") = Presentation(State.ACTIVE, subtitle)

    fun inactive(subtitle: String? = "disconnected") = Presentation(State.INACTIVE, subtitle)

    // SystemUI can cache a tile after the app process dies. Temporary work must
    // stay clickable so another tap can query the service and recover control.
    fun pending(subtitle: String) = inactive(subtitle)

    enum class ToggleAction {
        CONNECT,
        DISCONNECT,
        OPEN_APP_PROTECTION_ACTIVE,
        OPEN_APP_CLEANUP,
        WAIT_FOR_CLEANUP,
        ERROR_PROXY_ONLY,
    }

    private fun needsProtectionControls(
        phase: String?,
        vpnFrontendActive: Boolean,
        protectionRetained: Boolean,
    ) = protectionRetained && (!vpnFrontendActive || phase == "error" || phase == "disconnected")

    fun toggleAction(
        phase: String?,
        anyFrontendActive: Boolean,
        vpnFrontendActive: Boolean,
        protectionRetained: Boolean,
        cleanupPending: Boolean = false,
    ): ToggleAction =
        when {
            needsProtectionControls(phase, vpnFrontendActive, protectionRetained) -> {
                ToggleAction.OPEN_APP_PROTECTION_ACTIVE
            }

            vpnFrontendActive && phase != "error" && phase != "disconnected" -> {
                ToggleAction.DISCONNECT
            }

            anyFrontendActive && !vpnFrontendActive -> {
                ToggleAction.ERROR_PROXY_ONLY
            }

            // Disconnect drops the Java profile before native stop finishes.
            // A pending start is still cancellable through DISCONNECT above.
            cleanupPending && phase == "error" -> {
                ToggleAction.OPEN_APP_CLEANUP
            }

            phase == "disconnecting" || cleanupPending -> {
                ToggleAction.WAIT_FOR_CLEANUP
            }

            else -> {
                ToggleAction.CONNECT
            }
        }

    fun fromSnapshot(
        phase: String?,
        vpnFrontendActive: Boolean,
        protectionRetained: Boolean = false,
        cleanupPending: Boolean = false,
    ): Presentation =
        when {
            needsProtectionControls(phase, vpnFrontendActive, protectionRetained) -> active("open_app")
            cleanupPending && phase == "error" -> inactive("open_app")
            cleanupPending -> pending("disconnecting")
            vpnFrontendActive -> fromActiveVpnPhase(phase)
            else -> inactive()
        }

    private fun fromActiveVpnPhase(phase: String?): Presentation =
        when (phase) {
            "connected", "degraded" -> active()
            "preparing", "connectingH3", "connectingH2" -> active("connecting")
            "reconnecting" -> active("reconnecting")
            "disconnecting" -> active("disconnecting")
            "disconnected", "error" -> inactive()
            else -> pending("checking")
        }
}
