package dev.hordeos.hordeos

// Self-hosted horde Wi-Fi (item 10). The host phone opens an Android
// LocalOnlyHotspot: a Wi-Fi network with no internet whose name and password the
// system picks. The join QR carries them; joiners connect with wifiJoin.
//
// - Host: startLocalOnlyHotspot (API 26+). Needs location (API < 33) or
//   NEARBY_WIFI_DEVICES (API 33+) granted, and location services on (API < 33).
// - Joiner, Android 10+: WifiNetworkSpecifier -> the system asks the person once,
//   then the app binds its sockets to that network (bindProcessToNetwork).
// - Joiner, Android <= 9: addNetwork + enableNetwork (allowed up to API 28/29).
// Both directions report a plain reason when they fail; the laptop or a router
// hotspot stays the documented fallback.

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiConfiguration
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.net.NetworkInterface

class Hotspot(private val context: Context) {
    private val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val cm = context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val main = Handler(Looper.getMainLooper())

    private var reservation: WifiManager.LocalOnlyHotspotReservation? = null
    private var joinCallback: ConnectivityManager.NetworkCallback? = null

    /** IPv4 addresses of soft-AP interfaces (ap0, swlan0, wlan1...): the host's IP on its own hotspot. */
    private fun apIps(): List<String> {
        val out = mutableListOf<String>()
        try {
            for (ni in NetworkInterface.getNetworkInterfaces()) {
                if (!ni.isUp || ni.isLoopback) continue
                val n = ni.name
                if (!(n.startsWith("ap") || n.startsWith("swlan") || n.startsWith("softap") || n == "wlan1" || n.startsWith("wigig"))) continue
                for (a in ni.inetAddresses) if (a is Inet4Address) out.add(a.hostAddress ?: continue)
            }
        } catch (e: Exception) {
            Log.w("HordeOS", "apIps: $e")
        }
        return out
    }

    fun start(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 26) {
            result.success(mapOf("ok" to false, "why" to "Android 8 or newer is needed to host Wi-Fi"))
            return
        }
        reservation?.let { r ->
            result.success(describe(r))
            return
        }
        var answered = false
        fun answer(v: Map<String, Any?>) {
            if (answered) return
            answered = true
            result.success(v)
        }
        try {
            wifi.startLocalOnlyHotspot(object : WifiManager.LocalOnlyHotspotCallback() {
                override fun onStarted(r: WifiManager.LocalOnlyHotspotReservation) {
                    reservation = r
                    // The AP interface gets its address a moment after onStarted.
                    main.postDelayed({ answer(describe(r)) }, 1500)
                }

                override fun onStopped() {
                    reservation = null
                    Log.i("HordeOS", "LocalOnlyHotspot stopped by the system")
                }

                override fun onFailed(reason: Int) {
                    val why = when (reason) {
                        ERROR_TETHERING_DISALLOWED -> "hotspot not allowed on this phone"
                        ERROR_INCOMPATIBLE_MODE -> "turn off the phone's own Mobile Hotspot first"
                        ERROR_NO_CHANNEL -> "no free Wi-Fi channel"
                        else -> "hotspot failed (code $reason)"
                    }
                    answer(mapOf("ok" to false, "why" to why))
                }
            }, main)
        } catch (e: SecurityException) {
            answer(mapOf("ok" to false, "why" to "permission missing: allow Location / Nearby devices"))
        } catch (e: IllegalStateException) {
            answer(mapOf("ok" to false, "why" to "a hotspot is already running (${e.message})"))
        }
    }

    @Suppress("DEPRECATION")
    private fun describe(r: WifiManager.LocalOnlyHotspotReservation): Map<String, Any?> {
        var ssid: String? = null
        var pass: String? = null
        if (Build.VERSION.SDK_INT >= 30) {
            val c = r.softApConfiguration
            ssid = if (Build.VERSION.SDK_INT >= 33) c.wifiSsid?.toString()?.trim('"') else c.ssid
            pass = c.passphrase
        } else {
            val c: WifiConfiguration? = r.wifiConfiguration
            ssid = c?.SSID?.trim('"')
            pass = c?.preSharedKey?.trim('"')
        }
        return mapOf("ok" to (ssid != null), "ssid" to ssid, "pass" to pass, "ips" to apIps(),
            "why" to if (ssid == null) "hotspot started but its name is unknown" else null)
    }

    fun stop(result: MethodChannel.Result) {
        reservation?.close()
        reservation = null
        result.success(true)
    }

    fun running(): Boolean = reservation != null

    /** Join the horde's Wi-Fi. Answers {ok, why} once connected (or failed). */
    @Suppress("DEPRECATION")
    fun join(ssid: String, pass: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= 29) {
            joinCallback?.let { runCatching { cm.unregisterNetworkCallback(it) } }
            val spec = WifiNetworkSpecifier.Builder().setSsid(ssid).setWpa2Passphrase(pass).build()
            val req = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(spec)
                .build()
            var answered = false
            val cb = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    // Every socket of the app (UDP beacons, WebSockets) now uses the horde Wi-Fi.
                    cm.bindProcessToNetwork(network)
                    if (!answered) { answered = true; main.post { result.success(mapOf("ok" to true)) } }
                }

                override fun onUnavailable() {
                    if (!answered) { answered = true; main.post { result.success(mapOf("ok" to false, "why" to "could not join $ssid (declined or out of range)")) } }
                }

                override fun onLost(network: Network) {
                    cm.bindProcessToNetwork(null)
                    Log.i("HordeOS", "horde Wi-Fi lost")
                }
            }
            joinCallback = cb
            // Kept registered: releasing the request would drop the connection.
            cm.requestNetwork(req, cb, 30000)
        } else {
            val conf = WifiConfiguration().apply {
                SSID = "\"$ssid\""
                preSharedKey = "\"$pass\""
            }
            var id = wifi.addNetwork(conf)
            if (id == -1) id = wifi.configuredNetworks?.firstOrNull { it.SSID == "\"$ssid\"" }?.networkId ?: -1
            if (id == -1) {
                result.success(mapOf("ok" to false, "why" to "could not add Wi-Fi $ssid"))
                return
            }
            wifi.disconnect()
            val ok = wifi.enableNetwork(id, true)
            wifi.reconnect()
            result.success(mapOf("ok" to ok, "why" to if (ok) null else "could not switch to $ssid"))
        }
    }

    /** Name of the Wi-Fi this phone is on now (null if unknown / not allowed). */
    @Suppress("DEPRECATION")
    fun currentSsid(): String? = wifi.connectionInfo?.ssid?.trim('"')?.takeIf { it != "<unknown ssid>" }
}
