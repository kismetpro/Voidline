package io.github.kismetpro.voidline

/**
 * Tracks whether the service holds foreground state, so a command started with
 * `startForegroundService()` can meet Android's `startForeground()` contract
 * without replacing or removing a live session's notification. Main thread only.
 */
internal class ServiceForegroundState(
    private val enter: (status: String) -> Unit,
    private val leave: () -> Unit,
) {
    var active = false
        private set

    fun promote(status: String) {
        enter(status)
        active = true
    }

    fun demote() {
        leave()
        active = false
    }

    // A bound service can receive locale changes and late cleanup failures
    // after stopForeground removed its notification.
    fun refresh(update: () -> Unit) {
        if (!active) return
        try {
            update()
        } catch (_: RuntimeException) {
            // An optional status update must not interrupt native stop or TUN cleanup.
        }
    }

    /**
     * Android crashes the service process with
     * `ForegroundServiceDidNotStartInTimeException` when a command delivered by
     * `startForegroundService()` stops the service, or outlives the start
     * timeout, before `startForeground()`. A command that ends without
     * connecting enters and immediately leaves foreground, which restores the
     * idle state and posts no lasting notification.
     */
    fun acknowledgeStart(status: () -> String) {
        if (active) return
        try {
            promote(status())
        } catch (_: IllegalStateException) {
            // Only a plain startService() command can be refused here, for
            // example in the background, and it carries no foreground contract.
            return
        }
        demote()
    }
}
