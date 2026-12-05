package dev.hordeos.hordeos

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.BluetoothLeAdvertiser
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.ParcelUuid
import android.os.SystemClock
import android.util.Log
import org.json.JSONObject
import java.security.SecureRandom
import java.util.UUID

/**
 * Beacon mission, SOS phone (DEVELOPMENT_NOTES.md section 7a). A foreground service, so it keeps
 * going when the app is swiped away. It needs no horde and no Wi-Fi.
 *
 * - BLE advert: the HordeOS SOS service UUID (scan filters match it, also with the
 *   rescuer's screen off). Scan response: manufacturer data 0xFFFF with the 8-byte
 *   payload [0x11 = v1|sos, short id (4, random per SOS, not the drone id),
 *   battery (1), seq (2)].
 * - Advert speed follows the battery: > 50 % LOW_LATENCY, 20-50 % BALANCED,
 *   < 20 % LOW_POWER with a duty cycle (10 s on / 20 s off). seq bumps on every
 *   change of what a rescuer would read.
 * - GATT server: SOS_INFO (read) = the full SOS as JSON, ints only (lat/lon in
 *   micro-degrees; the record is re-signed inside the horde and floats would break
 *   canonical JSON); SOS_ACK (write) = a rescuer's name ("N rescuers reached you").
 * - Location: newest last-known fix; its age comes from elapsedRealtimeNanos (no
 *   wall clock). GPS updates every 60 s while the battery is > 20 %.
 */
class SosService : Service() {

    companion object {
        const val TAG = "HordeOS"
        val SOS_SERVICE: UUID = UUID.fromString("6f8b0001-4a1c-4d6e-9c2a-7b3e5d1f0a11")
        val SOS_INFO: UUID = UUID.fromString("6f8b0002-4a1c-4d6e-9c2a-7b3e5d1f0a11")
        val SOS_ACK: UUID = UUID.fromString("6f8b0003-4a1c-4d6e-9c2a-7b3e5d1f0a11")
        const val MANUFACTURER_ID = 0xFFFF
        private const val CHANNEL = "sos"
        private const val NOTE_ID = 7701
        private const val ACTION_STOP = "dev.hordeos.SOS_STOP"

        // Shared with SystemChannel (same process): status for the SOS screen.
        @Volatile var running = false
        @Volatile var message = "Need help"
        @Volatile var name = ""
        @Volatile var status: Map<String, Any?> = emptyMap()
        @Volatile var instance: SosService? = null

        @Volatile var initialStillS = 0 // seconds the phone was already still (auto-SOS knows)

        fun start(ctx: Context, name: String, message: String, stillS: Int = 0) {
            this.name = name
            this.initialStillS = stillS
            this.message = message.ifBlank { "Need help" }
            val i = Intent(ctx, SosService::class.java)
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
        }

        fun stop(ctx: Context) {
            ctx.stopService(Intent(ctx, SosService::class.java))
        }

        fun updateMessage(text: String) {
            message = text.ifBlank { "Need help" }
            instance?.changed("message")
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private val shortId = ByteArray(4).also { SecureRandom().nextBytes(it) }
    private var seq = 1
    private var battery = -1
    private var mode = "" // fast | balanced | low
    private var advertising = false
    private var advertiser: BluetoothLeAdvertiser? = null
    private var gattServer: BluetoothGattServer? = null
    private var lastError = ""
    private var startedAt = 0L
    private val rescuers = HashMap<String, Long>() // rescuer name -> elapsedRealtime of its ack
    private val readCache = HashMap<String, ByteArray>() // device -> record bytes for a long read
    private var gps: LocationManager? = null
    private var fix: Location? = null
    // Seconds since this phone last moved go into the SOS record (last_moved_s).
    // still (60 s without movement) <-> moving flips bump seq, so a rescuer re-reads it.
    private val motion by lazy {
        Motion(this, android.hardware.SensorManager.SENSOR_DELAY_NORMAL) { kind ->
            if (kind == "still" || kind == "moving") handler.post { changed(kind) }
        }
            .also { it.stillAfterS = 60 }
    }

    private val idHex get() = shortId.joinToString("") { "%02x".format(it) }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        startInForeground()
        if (!running) {
            running = true
            instance = this
            startedAt = SystemClock.elapsedRealtime()
            Log.i(TAG, "[sos] SOS started, id $idHex")
            openGatt()
            startLocation()
            motion.start()
            Baro.start(this) // floor difference at contact (null without a barometer)
            motion.lastMoved -= initialStillS * 1000L // still before SOS started (auto-SOS)
            tick()
        }
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        instance = null
        handler.removeCallbacksAndMessages(null)
        stopAdvertising()
        try { gattServer?.close() } catch (_: SecurityException) {}
        gattServer = null
        try { gps?.removeUpdates(locationListener) } catch (_: SecurityException) {}
        motion.stop()
        Baro.stop()
        status = mapOf("running" to false)
        Log.i(TAG, "[sos] SOS stopped")
        super.onDestroy()
    }

    // ------------------------------------------------------------ notification
    private fun startInForeground() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL, "SOS", NotificationManager.IMPORTANCE_HIGH))
        }
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(
            this, 1, Intent(this, SosService::class.java).setAction(ACTION_STOP), PendingIntent.FLAG_IMMUTABLE)
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else
            @Suppress("DEPRECATION") Notification.Builder(this)
        val note = b.setContentTitle("SOS is on")
            .setContentText("Rescuers with HordeOS nearby can find this phone.")
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setOngoing(true)
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null, "Stop SOS", stop).build())
            .build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTE_ID, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(NOTE_ID, note)
        }
    }

    // ------------------------------------------------------------- the loop
    /** Every 5 s: battery -> advert mode and duty cycle, status for the screen. */
    private fun tick() {
        if (!running) return
        val bm = getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val b = bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        val wanted = when {
            b > 50 -> "fast"
            b >= 20 -> "balanced"
            else -> "low"
        }
        if (b != battery) {
            battery = b
            changed("battery")
        }
        if (wanted != mode) {
            mode = wanted
            stopAdvertising()
        }
        // Low power: advertise 10 s of every 30 s.
        val on = mode != "low" || ((SystemClock.elapsedRealtime() - startedAt) / 1000) % 30 < 10
        if (gattServer == null) openGatt() // Bluetooth may have been off at start
        if (on && !advertising) startAdvertising()
        if (!on && advertising) stopAdvertising()
        publish()
        handler.postDelayed({ tick() }, if (mode == "low") 2000 else 5000)
    }

    /** What a rescuer reads changed: bump seq and refresh the advert payload. */
    fun changed(why: String) {
        seq = (seq + 1) and 0xFFFF
        readCache.clear()
        if (advertising) {
            stopAdvertising()
            startAdvertising()
        }
        Log.i(TAG, "[sos] seq $seq ($why)")
    }

    private fun publish() {
        val now = SystemClock.elapsedRealtime()
        rescuers.entries.removeAll { now - it.value > 120_000 } // heard from in the last 2 min
        status = mapOf(
            "running" to running,
            "id" to idHex,
            "seq" to seq,
            "battery" to battery,
            "mode" to mode,
            "advertising" to advertising,
            "rescuers" to rescuers.keys.toList(),
            "fix_age_s" to fix?.let { ageS(it) },
            "last_moved_s" to motion.stillS(),
            "error" to lastError,
        )
    }

    // ------------------------------------------------------------- advertising
    private fun payload(): ByteArray = byteArrayOf(
        0x11, shortId[0], shortId[1], shortId[2], shortId[3],
        battery.coerceIn(0, 100).toByte(), (seq shr 8).toByte(), seq.toByte())

    @SuppressLint("MissingPermission")
    private fun startAdvertising() {
        try {
            val adapter = (getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
            if (adapter == null || !adapter.isEnabled) {
                lastError = "Bluetooth is off"
                return
            }
            advertiser = adapter.bluetoothLeAdvertiser
            val settings = AdvertiseSettings.Builder()
                .setAdvertiseMode(when (mode) {
                    "fast" -> AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY
                    "balanced" -> AdvertiseSettings.ADVERTISE_MODE_BALANCED
                    else -> AdvertiseSettings.ADVERTISE_MODE_LOW_POWER
                })
                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
                .setConnectable(true)
                .setTimeout(0)
                .build()
            val data = AdvertiseData.Builder()
                .setIncludeDeviceName(false)
                .addServiceUuid(ParcelUuid(SOS_SERVICE))
                .build()
            val scanResponse = AdvertiseData.Builder()
                .setIncludeDeviceName(false)
                .addManufacturerData(MANUFACTURER_ID, payload())
                .build()
            advertiser?.startAdvertising(settings, data, scanResponse, advertiseCallback)
            advertising = true
        } catch (e: SecurityException) {
            lastError = "No Bluetooth permission"
            Log.w(TAG, "[sos] advertise: $e")
        } catch (e: Exception) {
            lastError = "$e"
            Log.w(TAG, "[sos] advertise: $e")
        }
    }

    @SuppressLint("MissingPermission")
    private fun stopAdvertising() {
        try { advertiser?.stopAdvertising(advertiseCallback) } catch (_: Exception) {}
        advertising = false
    }

    private val advertiseCallback = object : AdvertiseCallback() {
        override fun onStartSuccess(settingsInEffect: AdvertiseSettings?) {
            lastError = ""
            Log.i(TAG, "[sos] advertising ($mode, seq $seq, battery $battery %)")
        }

        override fun onStartFailure(errorCode: Int) {
            advertising = false
            lastError = "advertise failed ($errorCode)"
            Log.w(TAG, "[sos] advertise failed: $errorCode")
        }
    }

    // ------------------------------------------------------------- GATT server
    @SuppressLint("MissingPermission")
    private fun openGatt() {
        try {
            val bm = getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
            val server = bm.openGattServer(this, gattCallback) ?: return
            val svc = BluetoothGattService(SOS_SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY)
            svc.addCharacteristic(BluetoothGattCharacteristic(SOS_INFO,
                BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ))
            svc.addCharacteristic(BluetoothGattCharacteristic(SOS_ACK,
                BluetoothGattCharacteristic.PROPERTY_WRITE, BluetoothGattCharacteristic.PERMISSION_WRITE))
            server.addService(svc)
            gattServer = server
        } catch (e: SecurityException) {
            lastError = "No Bluetooth permission (GATT)"
        }
    }

    private fun record(): ByteArray {
        val j = JSONObject()
            .put("id", idHex)
            .put("seq", seq)
            .put("message", message.take(140))
            .put("name", name.take(40))
            .put("battery", battery)
            .put("last_moved_s", motion.stillS())
        Baro.latestPa()?.let { j.put("pa", it) } // air pressure, Pa (item 13)
        fix?.let {
            j.put("fix", JSONObject()
                .put("lat_e6", Math.round(it.latitude * 1e6))
                .put("lon_e6", Math.round(it.longitude * 1e6))
                .put("accuracy_m", Math.round(it.accuracy))
                .put("age_s", ageS(it)))
        }
        return j.toString().toByteArray(Charsets.UTF_8)
    }

    private val gattCallback = object : BluetoothGattServerCallback() {
        @SuppressLint("MissingPermission")
        override fun onCharacteristicReadRequest(
            device: BluetoothDevice, requestId: Int, offset: Int, ch: BluetoothGattCharacteristic) {
            val server = gattServer ?: return
            if (ch.uuid != SOS_INFO) {
                server.sendResponse(device, requestId, BluetoothGatt.GATT_FAILURE, offset, null)
                return
            }
            // A long read arrives in chunks: keep one snapshot per device so the age
            // doesn't change in the middle of the JSON.
            val bytes = if (offset == 0) record().also { readCache[device.address] = it }
                        else readCache[device.address] ?: record()
            if (offset > bytes.size) {
                server.sendResponse(device, requestId, BluetoothGatt.GATT_INVALID_OFFSET, offset, null)
                return
            }
            server.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset,
                bytes.copyOfRange(offset, bytes.size))
        }

        @SuppressLint("MissingPermission")
        override fun onCharacteristicWriteRequest(
            device: BluetoothDevice, requestId: Int, ch: BluetoothGattCharacteristic,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray?) {
            if (ch.uuid == SOS_ACK && value != null) {
                val who = String(value, Charsets.UTF_8).take(40).ifBlank { device.address }
                handler.post {
                    val first = !rescuers.containsKey(who)
                    rescuers[who] = SystemClock.elapsedRealtime()
                    if (first) Log.i(TAG, "[sos] contact: $who read the SOS")
                    publish()
                }
            }
            if (responseNeeded) gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, null)
        }
    }

    // ------------------------------------------------------------- location
    private fun ageS(l: Location): Long =
        (SystemClock.elapsedRealtimeNanos() - l.elapsedRealtimeNanos) / 1_000_000_000L

    private fun better(l: Location?) {
        if (l == null) return
        val cur = fix
        if (cur == null || l.elapsedRealtimeNanos > cur.elapsedRealtimeNanos) {
            val wasNull = cur == null
            fix = l
            if (wasNull) changed("location") // first fix: rescuers should re-read
        }
    }

    private val locationListener = object : LocationListener {
        override fun onLocationChanged(location: Location) = better(location)
        @Deprecated("Deprecated in Java")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
        override fun onProviderEnabled(provider: String) {}
        override fun onProviderDisabled(provider: String) {}
    }

    @SuppressLint("MissingPermission")
    private fun startLocation() {
        try {
            val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
            gps = lm
            for (p in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.PASSIVE_PROVIDER)) {
                try { better(lm.getLastKnownLocation(p)) } catch (_: Exception) {}
            }
            val b = (getSystemService(Context.BATTERY_SERVICE) as BatteryManager)
                .getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
            if (b > 20) {
                for (p in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)) {
                    if (lm.isProviderEnabled(p)) lm.requestLocationUpdates(p, 60_000L, 0f, locationListener, Looper.getMainLooper())
                }
            }
        } catch (e: SecurityException) {
            Log.w(TAG, "[sos] no location permission: SOS goes out without a fix")
        }
    }
}
