@file:Suppress("DEPRECATION")

package io.github.kismetpro.voidline

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import android.os.SystemClock
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/**
 * Native Quick Settings control for the VPN frontend.
 *
 * The tile shares the `:vpn` process and never starts Flutter or infers a
 * transition from persisted recovery state alone. It asks the authoritative VPN
 * service for both snapshots and toggles, so stopping a running foreground
 * service does not go through a new `startForegroundService()` contract.
 */
class VoidlineTileService : TileService() {
    companion object {
        private const val CONTROL_TIMEOUT_MILLIS = 3_000L

        internal fun requestRefresh(context: Context): Boolean =
            TileControlPolicy.trySystemUi {
                TileService.requestListeningState(context, ComponentName(context, VoidlineTileService::class.java))
            }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var activeConnection: ServiceConnection? = null
    private var activeReplyMessenger: Messenger? = null
    private var activeTimeout: Runnable? = null
    private var nextRequestId = 1
    private val requests = TileControlPolicy.Requests<ServiceConnection>()

    override fun onStartListening() {
        super.onStartListening()
        // Keep auto-creation: even a flags=0 bind cancels Android's pending
        // service restart, so observing must also permit recovery to run.
        // The tile reply itself stays small and skips native diagnostics.
        sendControl(VoidlineVpnService.MSG_TILE_SNAPSHOT, openAppOnFailure = false)
    }

    override fun onClick() {
        super.onClick()
        sendControl(VoidlineVpnService.MSG_TILE_TOGGLE, openAppOnFailure = true)
    }

    override fun onDestroy() {
        cancelActiveRequest()
        super.onDestroy()
    }

    private fun sendControl(
        what: Int,
        openAppOnFailure: Boolean,
    ) {
        val requestId = nextRequestId++
        val connection =
            object : ServiceConnection {
                override fun onServiceConnected(
                    name: ComponentName?,
                    binder: IBinder?,
                ) {
                    if (activeConnection !== this || binder == null) {
                        if (binder == null) onControlFailure(this, openAppOnFailure)
                        return
                    }
                    val replyMessenger =
                        Messenger(
                            Handler(Looper.getMainLooper()) { reply ->
                                if (
                                    activeConnection !== this ||
                                    reply.what != VoidlineVpnService.MSG_SNAPSHOT ||
                                    reply.arg1 != requestId
                                ) {
                                    return@Handler false
                                }
                                val snapshot = Bundle(reply.data)
                                finishRequest(this)
                                handleSnapshot(snapshot, openAppOnFailure)
                                true
                            },
                        )
                    activeReplyMessenger = replyMessenger
                    try {
                        Messenger(binder).send(
                            Message.obtain(null, what).apply {
                                arg1 = requestId
                                replyTo = replyMessenger
                            },
                        )
                    } catch (_: RemoteException) {
                        onControlFailure(this, openAppOnFailure)
                    }
                }

                override fun onServiceDisconnected(name: ComponentName?) {
                    onControlFailure(this, openAppOnFailure)
                }

                override fun onBindingDied(name: ComponentName?) {
                    onControlFailure(this, openAppOnFailure)
                }

                override fun onNullBinding(name: ComponentName?) {
                    onControlFailure(this, openAppOnFailure)
                }
            }
        val isToggle = what == VoidlineVpnService.MSG_TILE_TOGGLE
        if (!requests.begin(connection, isToggle, SystemClock.elapsedRealtime())) return
        cancelActiveRequest()
        activeConnection = connection
        if (isToggle) render(QuickSettingsTileState.pending("working"))

        val bound =
            runCatching {
                bindService(
                    Intent(this, VoidlineVpnService::class.java)
                        .setAction(VoidlineVpnService.ACTION_CONTROL),
                    connection,
                    Context.BIND_AUTO_CREATE,
                )
            }.getOrDefault(false)
        if (!bound) {
            onControlFailure(connection, openAppOnFailure)
            return
        }
        if (activeConnection !== connection) return

        val timeout =
            Runnable {
                if (activeConnection === connection) {
                    onControlFailure(connection, openAppOnFailure)
                }
            }
        activeTimeout = timeout
        mainHandler.postDelayed(timeout, CONTROL_TIMEOUT_MILLIS)
    }

    private fun handleSnapshot(
        snapshot: Bundle,
        openAppOnFailure: Boolean,
    ) {
        val controlError = snapshot.getString("control_error_code")
        if (controlError != null) {
            render(
                if (controlError == VoidlineVpnService.TILE_PROTECTION_ACTIVE_ERROR) {
                    QuickSettingsTileState.active("open_app")
                } else {
                    QuickSettingsTileState.inactive("open_app")
                },
            )
            if (openAppOnFailure) {
                TileControlPolicy.trySystemUi { openApp() }
                requestAuthoritativeRefresh()
            }
            return
        }
        render(
            QuickSettingsTileState.fromSnapshot(
                snapshot.getString(ServiceSnapshotState.WireKeys.PHASE),
                snapshot.getBoolean(VoidlineVpnService.TILE_VPN_ACTIVE),
                snapshot.getBoolean(VoidlineVpnService.TILE_VPN_PROTECTION_RETAINED),
                cleanupPending = snapshot.getBoolean(ServiceSnapshotState.WireKeys.PENDING_CLEANUP),
            ),
        )
        if (openAppOnFailure) requestAuthoritativeRefresh()
    }

    private fun onControlFailure(
        connection: ServiceConnection,
        openAppOnFailure: Boolean,
    ) {
        if (activeConnection !== connection) return
        finishRequest(connection)
        if (openAppOnFailure) {
            render(QuickSettingsTileState.inactive("open_app"))
            TileControlPolicy.trySystemUi { openApp() }
            requestAuthoritativeRefresh()
        } else {
            render(cachedPresentation())
        }
    }

    private fun finishRequest(connection: ServiceConnection) {
        if (activeConnection !== connection) return
        requests.finish(connection)
        activeTimeout?.let(mainHandler::removeCallbacks)
        activeTimeout = null
        val _ = runCatching { unbindService(connection) }
        activeConnection = null
        activeReplyMessenger = null
    }

    private fun cancelActiveRequest() {
        activeConnection?.let(::finishRequest)
    }

    private fun render(presentation: QuickSettingsTileState.Presentation) {
        TileControlPolicy.trySystemUi { updatePresentation(presentation) }
    }

    private fun updatePresentation(presentation: QuickSettingsTileState.Presentation) {
        qsTile?.apply {
            state =
                when (presentation.state) {
                    QuickSettingsTileState.State.ACTIVE -> Tile.STATE_ACTIVE
                    QuickSettingsTileState.State.INACTIVE -> Tile.STATE_INACTIVE
                    QuickSettingsTileState.State.UNAVAILABLE -> Tile.STATE_UNAVAILABLE
                }
            label = "Voidline"
            val subtitleText = tileSubtitle(presentation.subtitle)
            contentDescription =
                if (subtitleText == null) {
                    "Voidline"
                } else {
                    "Voidline, $subtitleText"
                }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                subtitle = subtitleText
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                stateDescription = subtitleText
            }
            updateTile()
        }
    }

    private fun tileSubtitle(key: String?): String? {
        val id =
            when (key) {
                "connected" -> R.string.tile_connected
                "disconnected" -> R.string.tile_disconnected
                "connecting" -> R.string.tile_connecting
                "reconnecting" -> R.string.tile_reconnecting
                "disconnecting" -> R.string.tile_disconnecting
                "checking" -> R.string.tile_checking
                "working" -> R.string.tile_working
                "open_app" -> R.string.tile_open_app
                null -> return null
                else -> return key
            }
        return AndroidLocaleController.getString(this, id)
    }

    private fun cachedPresentation(): QuickSettingsTileState.Presentation =
        TileControlPolicy.recoveryPresentation {
            AndroidPolicyStore.recovery(this).checkedRecoveryProfile(VoidlineVpnService.RECOVERY_PROFILE)
        }

    private fun requestAuthoritativeRefresh() {
        requestRefresh(this)
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    private fun openApp() {
        val launch =
            packageManager.getLaunchIntentForPackage(packageName)?.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            } ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pending =
                PendingIntent.getActivity(
                    this,
                    0,
                    launch,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
            startActivityAndCollapse(pending)
        } else {
            startActivityAndCollapse(launch)
        }
    }
}
