package io.github.kismetpro.voidline

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon

internal enum class ShortcutLaunch(
    val serviceAction: String?,
) {
    CONNECT(VoidlineVpnService.ACTION_CONNECT_LAST),
    DISCONNECT(VoidlineVpnService.ACTION_DISCONNECT),
    PROFILES(null),
    ;

    companion object {
        fun from(
            action: String?,
            restoring: Boolean,
            flags: Int,
        ): ShortcutLaunch? {
            if (restoring || flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
            return when (action) {
                MainActivity.ACTION_SHORTCUT_CONNECT -> CONNECT
                MainActivity.ACTION_SHORTCUT_DISCONNECT -> DISCONNECT
                MainActivity.ACTION_SHORTCUT_PROFILES -> PROFILES
                else -> null
            }
        }
    }
}

internal object AndroidShortcutController {
    // Restoring a task can deliver its original launch intent again, even
    // after the user has changed the connection from Quick Settings.
    fun dispatch(
        action: String?,
        flags: Int,
        restoring: Boolean,
        openProfiles: () -> Unit,
        startService: (String) -> Unit,
    ) {
        val shortcut = ShortcutLaunch.from(action, restoring, flags) ?: return
        val serviceAction = shortcut.serviceAction
        if (serviceAction == null) openProfiles() else startService(serviceAction)
    }

    fun sync(context: Context) {
        val manager = context.getSystemService(ShortcutManager::class.java)
        val icon = Icon.createWithResource(context, R.drawable.ic_stat_voidline)
        manager.dynamicShortcuts =
            listOf(
                shortcut(
                    context,
                    id = "connect",
                    label = AndroidLocaleController.getString(context, R.string.shortcut_connect),
                    action = MainActivity.ACTION_SHORTCUT_CONNECT,
                    icon = icon,
                ),
                shortcut(
                    context,
                    id = "disconnect",
                    label = AndroidLocaleController.getString(context, R.string.shortcut_disconnect),
                    action = MainActivity.ACTION_SHORTCUT_DISCONNECT,
                    icon = icon,
                ),
                shortcut(
                    context,
                    id = "profiles",
                    label = AndroidLocaleController.getString(context, R.string.shortcut_profiles),
                    action = MainActivity.ACTION_SHORTCUT_PROFILES,
                    icon = icon,
                ),
            )
    }

    private fun shortcut(
        context: Context,
        id: String,
        label: String,
        action: String,
        icon: Icon,
    ): ShortcutInfo =
        ShortcutInfo
            .Builder(context, id)
            .setShortLabel(label)
            .setLongLabel(label)
            .setIcon(icon)
            .setIntent(
                Intent(context, MainActivity::class.java)
                    .setAction(action)
                    .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            ).build()
}
