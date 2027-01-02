package io.github.kismetpro.voidline

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.UserManager
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class VoidlineBootReceiver : BroadcastReceiver() {
    override fun onReceive(
        context: Context,
        intent: Intent,
    ) {
        val userManager = context.getSystemService(UserManager::class.java)
        if (intent.action != Intent.ACTION_BOOT_COMPLETED || !userManager.isUserUnlocked) return
        val pending = goAsync()
        val backgroundWork = UiProcessReclaimer.holdBackgroundWork()
        val completed = AtomicBoolean(false)
        val worker = Executors.newSingleThreadExecutor()
        UiProcessReclaimer.awaitCleanup(listOf(worker))
        val handler = Handler(Looper.getMainLooper())
        val timeout =
            Runnable {
                if (completed.compareAndSet(false, true)) {
                    // End the broadcast deadline without interrupting an accepted
                    // policy write. The completed gate prevents a late VPN start.
                    worker.shutdown()
                    pending.finish()
                    backgroundWork.close()
                }
            }
        handler.postDelayed(timeout, 8_000L)
        worker.execute {
            try {
                val policy = AndroidPolicyStore.startup(context)
                if (!policy.getBoolean(VoidlineVpnService.START_ON_BOOT, false)) return@execute
                val path = File(context.noBackupFilesDir, "voidline_config/profiles-v2.json").absolutePath
                val catalog =
                    NativeEngine.applyProfileCommand(path, "{\"command\":\"list_profiles\"}") ?: return@execute
                val id = BootConnectPolicy.selected(JSONObject(catalog))?.getString("id") ?: return@execute
                handler.post {
                    if (completed.compareAndSet(false, true)) {
                        try {
                            if (policy.getBoolean(VoidlineVpnService.START_ON_BOOT, false)) {
                                ContextCompat.startForegroundService(
                                    context,
                                    Intent(context, VoidlineVpnService::class.java)
                                        .setAction(VoidlineVpnService.ACTION_CONNECT_BOOT)
                                        .putExtra(VoidlineVpnService.EXTRA_BOOT_PROFILE_ID, id),
                                )
                            }
                        } catch (_: Exception) {
                            // A failed policy read or denied background start cancels this boot.
                        } finally {
                            handler.removeCallbacks(timeout)
                            pending.finish()
                            backgroundWork.close()
                        }
                    }
                }
            } catch (_: Exception) {
                // Missing/corrupt policy fails closed: boot never guesses a profile.
            } finally {
                worker.shutdown()
                handler.post {
                    if (completed.compareAndSet(false, true)) {
                        handler.removeCallbacks(timeout)
                        pending.finish()
                        backgroundWork.close()
                    }
                }
            }
        }
    }
}
