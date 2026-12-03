package dev.hordeos.hordeos

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Rescuer side of the Beacon mission (CLAUDE.md section 7a).
 *
 * Channel "hordeos/ble":
 * - startScan / stopScan: ONE continuous scan filtered on the SOS service UUID.
 *   Android returns nothing for unfiltered scans with the screen off and blocks apps
 *   that start more than 5 scans in 30 s, so startScan is idempotent: a running scan
 *   is never restarted.
 * - readSos({address, name}): contact exchange. Connect, read SOS_INFO (the full SOS
 *   record, JSON), write our name to SOS_ACK, disconnect. Returns the JSON string.
 * Event channel "hordeos/ble/scan": {address, rssi, data} for every advert seen;
 * data = the 8-byte manufacturer payload (0xFFFF), or null.
 */
class BleChannel(private val ctx: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private var scanning = false
    private var busy = false // one GATT contact at a time

    init {
        MethodChannel(messenger, "hordeos/ble").setMethodCallHandler(this)
        EventChannel(messenger, "hordeos/ble/scan").setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    private val adapter get() = (ctx.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startScan" -> result.success(startScan())
            "stopScan" -> {
                stopScan()
                result.success(true)
            }
            "readSos" -> readSos(call.argument<String>("address") ?: "", call.argument<String>("name") ?: "", result)
            else -> result.notImplemented()
        }
    }

    // ------------------------------------------------------------------ scan
    private val scanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, r: ScanResult) {
            val data = r.scanRecord?.getManufacturerSpecificData(SosService.MANUFACTURER_ID)
            val event = mapOf("address" to r.device.address, "rssi" to r.rssi, "data" to data)
            main.post { sink?.success(event) }
        }

        override fun onScanFailed(errorCode: Int) {
            scanning = false
            Log.w(SosService.TAG, "[ble] scan failed: $errorCode")
            main.post { sink?.success(mapOf("error" to "scan failed ($errorCode)")) }
        }
    }

    @SuppressLint("MissingPermission")
    private fun startScan(): String {
        if (scanning) return "already scanning"
        return try {
            val a = adapter ?: return "no Bluetooth"
            if (!a.isEnabled) return "Bluetooth is off"
            val filter = ScanFilter.Builder().setServiceUuid(ParcelUuid(SosService.SOS_SERVICE)).build()
            val settings = ScanSettings.Builder()
                .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
                .setCallbackType(ScanSettings.CALLBACK_TYPE_ALL_MATCHES)
                .setReportDelay(0)
                .build()
            a.bluetoothLeScanner?.startScan(listOf(filter), settings, scanCallback) ?: return "no LE scanner"
            scanning = true
            Log.i(SosService.TAG, "[ble] scanning for SOS beacons")
            "scanning"
        } catch (e: SecurityException) {
            "no Bluetooth scan permission"
        }
    }

    @SuppressLint("MissingPermission")
    private fun stopScan() {
        if (!scanning) return
        try { adapter?.bluetoothLeScanner?.stopScan(scanCallback) } catch (_: Exception) {}
        scanning = false
    }

    // --------------------------------------------------------------- contact
    @SuppressLint("MissingPermission")
    private fun readSos(address: String, name: String, result: MethodChannel.Result) {
        if (busy) return result.error("busy", "another contact is running", null)
        val device: BluetoothDevice = try {
            adapter?.getRemoteDevice(address) ?: return result.error("ble", "no Bluetooth", null)
        } catch (e: IllegalArgumentException) {
            return result.error("ble", "bad address", null)
        }
        busy = true
        var done = false
        var record: String? = null
        var gatt: BluetoothGatt? = null

        fun finish(error: String?) {
            if (done) return
            done = true
            busy = false
            try { gatt?.disconnect(); gatt?.close() } catch (_: Exception) {}
            main.post {
                if (record != null) result.success(record) else result.error("contact", error ?: "failed", null)
            }
        }
        main.postDelayed({ finish("timeout") }, 12_000)

        val cb = object : BluetoothGattCallback() {
            override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
                if (newState == BluetoothProfile.STATE_CONNECTED) {
                    if (!g.requestMtu(247)) g.discoverServices()
                } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                    finish("disconnected ($status)")
                }
            }

            override fun onMtuChanged(g: BluetoothGatt, mtu: Int, status: Int) {
                g.discoverServices()
            }

            override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
                val ch = g.getService(SosService.SOS_SERVICE)?.getCharacteristic(SosService.SOS_INFO)
                if (ch == null || !g.readCharacteristic(ch)) finish("no SOS service")
            }

            // API 33+
            override fun onCharacteristicRead(g: BluetoothGatt, ch: BluetoothGattCharacteristic, value: ByteArray, status: Int) {
                onRead(g, value, status)
            }

            // API < 33
            @Deprecated("Deprecated in Java")
            override fun onCharacteristicRead(g: BluetoothGatt, ch: BluetoothGattCharacteristic, status: Int) {
                @Suppress("DEPRECATION")
                if (Build.VERSION.SDK_INT < 33) onRead(g, ch.value ?: ByteArray(0), status)
            }

            private fun onRead(g: BluetoothGatt, value: ByteArray, status: Int) {
                if (status != BluetoothGatt.GATT_SUCCESS) return finish("read failed ($status)")
                record = String(value, Charsets.UTF_8)
                // Ack: our name, so the SOS phone can show "N rescuers reached you".
                val ack = g.getService(SosService.SOS_SERVICE)?.getCharacteristic(SosService.SOS_ACK)
                    ?: return finish(null)
                val bytes = name.take(40).toByteArray(Charsets.UTF_8)
                val ok = if (Build.VERSION.SDK_INT >= 33) {
                    g.writeCharacteristic(ack, bytes, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) == 0
                } else {
                    @Suppress("DEPRECATION")
                    ack.value = bytes
                    @Suppress("DEPRECATION")
                    g.writeCharacteristic(ack)
                }
                if (!ok) finish(null)
            }

            override fun onCharacteristicWrite(g: BluetoothGatt, ch: BluetoothGattCharacteristic, status: Int) {
                finish(null)
            }
        }
        try {
            gatt = if (Build.VERSION.SDK_INT >= 23) device.connectGatt(ctx, false, cb, BluetoothDevice.TRANSPORT_LE)
                   else device.connectGatt(ctx, false, cb)
        } catch (e: SecurityException) {
            finish("no Bluetooth connect permission")
        }
    }
}
