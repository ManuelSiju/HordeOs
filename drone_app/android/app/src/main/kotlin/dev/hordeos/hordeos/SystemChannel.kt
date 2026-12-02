package dev.hordeos.hordeos

import android.app.Activity
import android.bluetooth.BluetoothManager
import android.content.Context
import android.net.wifi.WifiManager
import android.util.Log
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Platform channel "hordeos/system": the few Android APIs Flutter can't reach.
 *
 * - acquireMulticastLock / releaseMulticastLock: without a MulticastLock many
 *   phones silently drop incoming UDP broadcast, so beacons never arrive.
 * - wifiRssi: signal strength in dBm (used for the link score), or null.
 * - keepScreenOn(bool): some phones stop delivering broadcasts with the screen off.
 * - log({level, text}): one event line under logcat tag "HordeOS" (`make logs`).
 * - bleAdvertise: "yes" | "no" | "off" | "none" | "unknown": can this phone send
 *   BLE advertisements (Beacon SOS)? Android only knows while Bluetooth is on.
 */
class SystemChannel(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    companion object {
        const val TAG = "HordeOS"
    }

    private val wifi = activity.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private var multicastLock: WifiManager.MulticastLock? = null

    init {
        MethodChannel(messenger, "hordeos/system").setMethodCallHandler(this)
    }

    private fun bleAdvertise(): String = try {
        val adapter = (activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
        when {
            adapter == null -> "none"
            !adapter.isEnabled -> "off"
            adapter.isMultipleAdvertisementSupported -> "yes"
            else -> "no"
        }
    } catch (e: SecurityException) {
        "unknown"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "acquireMulticastLock" -> {
                if (multicastLock == null) {
                    multicastLock = wifi.createMulticastLock("hordeos").apply {
                        setReferenceCounted(false)
                        acquire()
                    }
                }
                result.success(multicastLock?.isHeld == true)
            }
            "releaseMulticastLock" -> {
                multicastLock?.let { if (it.isHeld) it.release() }
                multicastLock = null
                result.success(true)
            }
            "wifiRssi" -> {
                @Suppress("DEPRECATION")
                val rssi = wifi.connectionInfo?.rssi
                // -127 means "not connected" on many devices.
                result.success(if (rssi == null || rssi <= -127) null else rssi)
            }
            "keepScreenOn" -> {
                val on = call.arguments as? Boolean ?: false
                activity.runOnUiThread {
                    if (on) activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                result.success(true)
            }
            "log" -> {
                val text = call.argument<String>("text") ?: ""
                when (call.argument<String>("level")) {
                    "alert" -> Log.e(TAG, text)
                    "warn" -> Log.w(TAG, text)
                    else -> Log.i(TAG, text)
                }
                result.success(true)
            }
            "bleAdvertise" -> result.success(bleAdvertise())
            else -> result.notImplemented()
        }
    }
}
