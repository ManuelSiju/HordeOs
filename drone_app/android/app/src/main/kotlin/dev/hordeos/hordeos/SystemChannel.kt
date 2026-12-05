package dev.hordeos.hordeos

import android.app.Activity
import android.app.ActivityManager
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorManager
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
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
 * - battery -> {level, charging} from the sticky battery broadcast.
 * - webFile(path) -> bytes of one file of the bundled Flutter web build, or null.
 * - pressurePa: smoothed air pressure (Pa) or null (no barometer / no reading yet).
 * - hardware: {ram_gb, cores, camera, mic, gps, ble, telephony, sensors[]} for the manifest.
 * - moveToBack: Back on the root screen hides the app (the drone keeps running).
 * - keepScreenOn(bool): some phones stop delivering broadcasts with the screen off.
 * - log({level, text}): one event line under logcat tag "HordeOS" (`make logs`).
 * - bleAdvertise: "yes" | "no" | "off" | "none" | "unknown": can this phone send
 *   BLE advertisements (Beacon SOS)? Android only knows while Bluetooth is on.
 * - sosStart({name, message, still_s}) / sosStop / sosMessage(text) / sosStatus: the SOS
 *   foreground service (SosService.kt).
 * - brightness(double): window brightness 0..1, -1 = system default.
 */
class SystemChannel(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    companion object {
        const val TAG = "HordeOS"
    }

    private val wifi = activity.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val hotspot = Hotspot(activity)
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

    /** What this phone has, for the manifest's `hw` (sensor list = what a mission can ask for). */
    /**
     * `make demo-reset` setup (tools/devmesh.py): a JSON file the laptop pushed over
     * adb into this app's own external files folder (join code, name, consent preset).
     * Read once and deleted at once. Demo flavor only (the sideloaded build that
     * declares SEND_SMS): the Play Store build never takes a setup file, because it
     * would preset consent without the owner touching the phone.
     */
    private fun takeProvision(): String? {
        val demo = try {
            val pi = activity.packageManager.getPackageInfo(activity.packageName, PackageManager.GET_PERMISSIONS)
            pi.requestedPermissions?.contains(android.Manifest.permission.SEND_SMS) == true
        } catch (_: Exception) {
            false
        }
        val f = java.io.File(activity.getExternalFilesDir(null) ?: return null, "provision.json")
        if (!f.exists()) return null
        val text = try { f.readText() } catch (_: Exception) { null }
        f.delete()
        return if (demo && text != null && text.length < 4096) text else null
    }

    private fun hardware(): Map<String, Any> {
        val pm = activity.packageManager
        val am = activity.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val mem = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        val sm = activity.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val sensors = listOf(
            Sensor.TYPE_ACCELEROMETER to "accelerometer",
            Sensor.TYPE_GYROSCOPE to "gyroscope",
            Sensor.TYPE_MAGNETIC_FIELD to "compass",
            Sensor.TYPE_PRESSURE to "barometer",
            Sensor.TYPE_LIGHT to "light",
            Sensor.TYPE_PROXIMITY to "proximity",
            Sensor.TYPE_STEP_COUNTER to "steps",
        ).filter { sm.getDefaultSensor(it.first) != null }.map { it.second }
        return mapOf(
            "ram_gb" to Math.round(mem.totalMem / 1e9).toInt(),
            "cores" to Runtime.getRuntime().availableProcessors(),
            "camera" to pm.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY),
            "mic" to pm.hasSystemFeature(PackageManager.FEATURE_MICROPHONE),
            "gps" to pm.hasSystemFeature(PackageManager.FEATURE_LOCATION_GPS),
            "ble" to pm.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE),
            "telephony" to pm.hasSystemFeature(PackageManager.FEATURE_TELEPHONY),
            "sensors" to sensors,
        )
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
            // Horde radar (D23): this phone's position while it lends location.
            "locationStart" -> result.success(startLocation())
            "locationRate" -> { setLocationRate(call.argument<Boolean>("still") == true); result.success(true) }
            "locationStop" -> {
                stopLocation()
                result.success(true)
            }
            "location" -> result.success(locationFix())
            // Self-hosted horde Wi-Fi (Hotspot.kt).
            "hotspotStart" -> hotspot.start(result)
            "hotspotStop" -> hotspot.stop(result)
            "hotspotRunning" -> result.success(hotspot.running())
            "wifiJoin" -> hotspot.join(call.argument<String>("ssid") ?: "", call.argument<String>("pass") ?: "", result)
            "wifiSsid" -> result.success(hotspot.currentSsid())
            "wifiCycle" -> {
                // Link recovery (drone.dart onWifiRecover): a Wi-Fi reconnect makes a phone
                // that ignores broadcast ARP (Oppo A11k) announce itself to its peers again.
                // Apps may toggle Wi-Fi only up to Android 9.
                if (Build.VERSION.SDK_INT >= 29) {
                    result.success(false)
                } else {
                    Thread {
                        @Suppress("DEPRECATION") wifi.setWifiEnabled(false)
                        Thread.sleep(2500)
                        @Suppress("DEPRECATION") wifi.setWifiEnabled(true)
                    }.start()
                    result.success(true)
                }
            }
            "moveToBack" -> result.success(activity.moveTaskToBack(true))
            "hardware" -> result.success(hardware())
            // Rescuer side of the floor difference: start on first call, null until a reading.
            "pressurePa" -> { Baro.start(activity); result.success(Baro.latestPa()) }
            "takeProvision" -> result.success(takeProvision())
            "crash" -> {
                CrashLog.append(activity, call.argument<String>("kind") ?: "error", call.argument<String>("text") ?: "")
                result.success(true)
            }
            "webFile" -> {
                // The Flutter web build (make webapp -> src/main/assets/webapp/), served at /app/.
                val path = call.arguments as? String ?: ""
                val bytes = try {
                    if (path.contains("..")) null else activity.assets.open("webapp/$path").use { it.readBytes() }
                } catch (_: java.io.IOException) {
                    null
                }
                result.success(bytes)
            }
            "battery" -> {
                // Sticky ACTION_BATTERY_CHANGED: what the status bar shows (and what
                // `adb shell dumpsys battery set level N` changes for testing).
                val i = activity.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                val level = i?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
                val scale = i?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
                val plugged = (i?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
                // Battery temperature in tenths of a degree C (every Android version) and
                // the system thermal status (API 29+): the heat trend for predictive handoff.
                val tempDc = i?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE) ?: Int.MIN_VALUE
                val thermal = if (Build.VERSION.SDK_INT >= 29) {
                    val pm = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
                    when (pm.currentThermalStatus) {
                        PowerManager.THERMAL_STATUS_LIGHT -> "light"
                        PowerManager.THERMAL_STATUS_MODERATE -> "moderate"
                        PowerManager.THERMAL_STATUS_SEVERE -> "severe"
                        PowerManager.THERMAL_STATUS_CRITICAL -> "critical"
                        PowerManager.THERMAL_STATUS_EMERGENCY -> "emergency"
                        PowerManager.THERMAL_STATUS_SHUTDOWN -> "shutdown"
                        else -> "none"
                    }
                } else null
                val out = mutableMapOf<String, Any>("level" to level * 100 / scale, "charging" to plugged)
                if (tempDc != Int.MIN_VALUE && tempDc > -400) out["temp_dc"] = tempDc
                if (thermal != null) out["thermal"] = thermal
                // Screen on? Leader score "idle" (D22): a phone nobody holds makes a steady leader.
                out["interactive"] = (activity.getSystemService(Context.POWER_SERVICE) as PowerManager).isInteractive
                result.success(if (level < 0) null else out)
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
            "bleEnable" -> {
                try {
                    activity.startActivity(android.content.Intent(android.bluetooth.BluetoothAdapter.ACTION_REQUEST_ENABLE))
                    result.success(true)
                } catch (e: SecurityException) {
                    result.success(false)
                }
            }
            // Beacon SOS (SosService, a foreground service: survives the app being swiped away).
            "sosStart" -> {
                SosService.start(activity.applicationContext,
                    call.argument<String>("name") ?: "", call.argument<String>("message") ?: "",
                    call.argument<Int>("still_s") ?: 0)
                result.success(true)
            }
            "sosStop" -> {
                SosService.stop(activity.applicationContext)
                result.success(true)
            }
            "sosMessage" -> {
                SosService.updateMessage(call.arguments as? String ?: "")
                result.success(true)
            }
            "sosStatus" -> result.success(
                if (SosService.running) SosService.status + mapOf("message" to SosService.message)
                else mapOf("running" to false))
            // SOS screen: low brightness saves battery (-1 = system default).
            "brightness" -> {
                val v = (call.arguments as? Double ?: -1.0).toFloat()
                activity.runOnUiThread {
                    val lp = activity.window.attributes
                    lp.screenBrightness = v
                    activity.window.attributes = lp
                }
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    // ---------------------------------------------------------------- location (radar)
    private var locationManager: android.location.LocationManager? = null
    private var bestFix: android.location.Location? = null
    private val locationListener = android.location.LocationListener { l -> keepBetter(l) }

    /** Newer wins unless it is much less accurate than a fix under 10 s old. */
    private fun keepBetter(l: android.location.Location?) {
        if (l == null) return
        val b = bestFix
        if (b == null) { bestFix = l; return }
        val newer = l.elapsedRealtimeNanos - b.elapsedRealtimeNanos
        if (newer > 10_000_000_000L || (newer > 0 && l.accuracy <= b.accuracy * 2) || l.accuracy < b.accuracy) bestFix = l
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun startLocation(): Boolean {
        if (locationManager != null) return true
        return try {
            val lm = activity.getSystemService(Context.LOCATION_SERVICE) as android.location.LocationManager
            for (p in listOf("gps", "network", "passive")) {
                try { keepBetter(lm.getLastKnownLocation(p)) } catch (_: Exception) {}
            }
            locationManager = lm
            request(lm)
            true
        } catch (_: SecurityException) {
            false
        }
    }

    // Battery: GPS every 2 s while the phone moves, every 15 s while it lies still
    // (the radar re-sends the last fix every second anyway); network location
    // every 30 s. One listener, re-registered when the rate changes.
    private var still = false

    @android.annotation.SuppressLint("MissingPermission")
    private fun request(lm: android.location.LocationManager) {
        try {
            lm.removeUpdates(locationListener)
            val gpsMs = if (still) 15_000L else 2_000L
            if (lm.isProviderEnabled("gps")) lm.requestLocationUpdates("gps", gpsMs, 0f, locationListener, android.os.Looper.getMainLooper())
            if (lm.isProviderEnabled("network")) lm.requestLocationUpdates("network", 30_000L, 0f, locationListener, android.os.Looper.getMainLooper())
        } catch (_: SecurityException) {}
    }

    private fun setLocationRate(nowStill: Boolean) {
        if (nowStill == still) return
        still = nowStill
        locationManager?.let { request(it) }
    }

    private fun stopLocation() {
        try { locationManager?.removeUpdates(locationListener) } catch (_: Exception) {}
        locationManager = null
    }

    /** Ints only (signed JSON, D2): degrees x 1e7, accuracy m, age s (elapsed-realtime, no wall clock). */
    private fun locationFix(): Map<String, Any>? {
        val l = bestFix ?: return null
        val age = (android.os.SystemClock.elapsedRealtimeNanos() - l.elapsedRealtimeNanos) / 1_000_000_000L
        return mapOf(
            "lat_e7" to Math.round(l.latitude * 1e7),
            "lon_e7" to Math.round(l.longitude * 1e7),
            "acc_m" to Math.round(l.accuracy).toInt(),
            "age_s" to age.toInt(),
        )
    }
}
