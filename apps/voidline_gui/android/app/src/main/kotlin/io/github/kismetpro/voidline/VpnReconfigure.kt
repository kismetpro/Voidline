package io.github.kismetpro.voidline

import android.os.ParcelFileDescriptor
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicReference

/** TUN and recovery follow `frontends.tunnel`; `mode` is derived. */
internal object VpnReconfigure {
    fun tunnelFrontendEnabled(profileJson: String): Boolean = tunnelFrontendEnabled(JSONObject(profileJson))

    fun tunnelFrontendEnabled(source: JSONObject): Boolean {
        val frontends = source.optJSONObject("frontends")
        if (frontends != null && frontends.has("tunnel")) {
            return frontends.getBoolean("tunnel")
        }
        return source.optString("mode") == "vpn"
    }

    fun canonicalMode(tunnelEnabled: Boolean): String = if (tunnelEnabled) "vpn" else "socks5"

    class StartFrontend(
        val vpn: AndroidVpnProfile?,
    ) {
        val tunnelEnabled = vpn != null
        val mode = canonicalMode(tunnelEnabled)
    }

    // Preparing VPN can affect another app. Validate the saved profile
    // before calling Android or retaining a service for a Quick Settings tap.
    fun parseForStart(
        profileJson: String,
        beforeSavedStart: ((Boolean) -> Boolean)? = null,
    ): StartFrontend? {
        val source = JSONObject(profileJson)
        val vpn =
            if (tunnelFrontendEnabled(source)) {
                AndroidVpnProfile.parse(profileJson)
            } else {
                val mode = source.optString("mode")
                require(mode.isEmpty() || mode in setOf("vpn", "socks5", "httpProxy"))
                null
            }
        val frontend = StartFrontend(vpn)
        if (beforeSavedStart != null && !beforeSavedStart(frontend.tunnelEnabled)) return null
        return frontend
    }

    fun canonicalizeProfileArguments(profile: Map<*, *>): Map<Any?, Any?> {
        val frontends = profile["frontends"] as? Map<*, *>
        val legacyMode = profile["mode"] as? String
        val tunnelEnabled =
            when (val tunnel = frontends?.get("tunnel")) {
                is Boolean -> tunnel
                else -> legacyMode == "vpn"
            }
        val normalized = LinkedHashMap<Any?, Any?>()
        profile.forEach { (key, value) -> normalized[key] = value }
        normalized["mode"] = canonicalMode(tunnelEnabled)
        return normalized
    }

    fun shouldTearDownTun(
        what: Int,
        profileJson: String?,
    ): Boolean {
        if (what != VoidlineVpnService.MSG_RECONFIGURE || profileJson.isNullOrEmpty()) {
            return false
        }
        return !tunnelFrontendEnabled(profileJson)
    }

    fun applyNativeOk(
        what: Int,
        profileJson: String?,
        tunnel: AtomicReference<ParcelFileDescriptor?>,
        lastTunIdentity: AtomicReference<TunIdentity?>,
        closeQuietly: (ParcelFileDescriptor?) -> Unit,
    ) {
        if (!shouldTearDownTun(what, profileJson)) {
            return
        }
        lastTunIdentity.set(null)
        closeQuietly(tunnel.getAndSet(null))
    }

    /** A rejected update leaves the native session intact; retire only its speculative metadata. */
    fun restoreRejectedProfile(
        requested: String,
        previous: String?,
        previousMode: String?,
        activeProfile: AtomicReference<String?>,
        activeMode: AtomicReference<String?>,
    ): Boolean {
        // Do not let a late reply overwrite a newer request, even in the same session.
        if (!activeProfile.compareAndSet(requested, previous)) return false
        activeMode.set(previousMode)
        return true
    }
}
