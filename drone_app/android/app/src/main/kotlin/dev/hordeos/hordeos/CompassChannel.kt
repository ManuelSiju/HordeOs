package dev.hordeos.hordeos

import android.app.Activity
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.SystemClock
import android.view.Surface
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

/**
 * Compass heading for the Beacon Finder arrow: EventChannel "hordeos/compass".
 * Listening starts the sensor, cancelling stops it (it only runs while a Finder is open).
 *
 * Events: {deg: 0..359 (direction the top of the phone points, held flat, corrected
 * for screen rotation), acc: 0..3 (SensorManager accuracy; < 2 = needs a figure-8
 * calibration)}, at most ~10 per second and only when the heading changed >= 2 degrees.
 * Uses the rotation vector (gyro + magnetometer fused) when the phone has one, else
 * accelerometer + magnetometer. No magnetometer -> the stream sends {none: true} once.
 */
class CompassChannel(private val activity: Activity, messenger: BinaryMessenger) :
    EventChannel.StreamHandler, SensorEventListener {

    private val sm = activity.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val rotation: Sensor? = sm.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
    private val acc: Sensor? = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    private val mag: Sensor? = sm.getDefaultSensor(Sensor.TYPE_MAGNETIC_FIELD)

    private var sink: EventChannel.EventSink? = null
    private val r = FloatArray(9)
    private val remapped = FloatArray(9)
    private val orient = FloatArray(3)
    private var gravity: FloatArray? = null
    private var geomag: FloatArray? = null
    private var accuracy = SensorManager.SENSOR_STATUS_ACCURACY_MEDIUM
    private var lastDeg = -999
    private var lastMs = 0L
    private var lastCam: Int? = null

    init {
        EventChannel(messenger, "hordeos/compass").setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        if (mag == null) {
            events?.success(mapOf("none" to true))
            return
        }
        lastDeg = -999
        if (rotation != null) {
            sm.registerListener(this, rotation, SensorManager.SENSOR_DELAY_UI)
            sm.registerListener(this, mag, SensorManager.SENSOR_DELAY_UI) // only for its accuracy
        } else {
            sm.registerListener(this, acc, SensorManager.SENSOR_DELAY_UI)
            sm.registerListener(this, mag, SensorManager.SENSOR_DELAY_UI)
        }
    }

    override fun onCancel(arguments: Any?) {
        sm.unregisterListener(this)
        sink = null
    }

    override fun onAccuracyChanged(sensor: Sensor?, a: Int) {
        if (sensor?.type == Sensor.TYPE_MAGNETIC_FIELD) accuracy = a
    }

    override fun onSensorChanged(e: SensorEvent) {
        when (e.sensor.type) {
            Sensor.TYPE_ROTATION_VECTOR -> SensorManager.getRotationMatrixFromVector(r, e.values)
            Sensor.TYPE_ACCELEROMETER -> { gravity = e.values.clone(); if (!fromAccMag()) return }
            Sensor.TYPE_MAGNETIC_FIELD -> {
                if (rotation != null) return
                geomag = e.values.clone()
                if (!fromAccMag()) return
            }
            else -> return
        }
        // Screen rotated: the "top of the phone" the user sees is another device axis.
        val (x, y) = when (screenRotation()) {
            Surface.ROTATION_90 -> SensorManager.AXIS_Y to SensorManager.AXIS_MINUS_X
            Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X to SensorManager.AXIS_MINUS_Y
            Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Y to SensorManager.AXIS_X
            else -> SensorManager.AXIS_X to SensorManager.AXIS_Y
        }
        // Back camera direction (sighting location): only while the phone stands
        // upright (device z axis within ~37° of horizontal); flat, it looks at the floor.
        // r is device->world; r[8] = how much the device z axis points up.
        var cam: Int? = null
        if (Math.abs(r[8]) < 0.6f) {
            val (cx, cz) = when (screenRotation()) {
                Surface.ROTATION_90 -> SensorManager.AXIS_Z to SensorManager.AXIS_MINUS_X
                Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X to SensorManager.AXIS_MINUS_Z
                Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Z to SensorManager.AXIS_X
                else -> SensorManager.AXIS_X to SensorManager.AXIS_Z
            }
            SensorManager.remapCoordinateSystem(r, cx, cz, remapped)
            SensorManager.getOrientation(remapped, orient)
            cam = ((Math.toDegrees(orient[0].toDouble()).toInt() % 360) + 360) % 360
        }
        SensorManager.remapCoordinateSystem(r, x, y, remapped)
        SensorManager.getOrientation(remapped, orient)
        val deg = ((Math.toDegrees(orient[0].toDouble()).toInt() % 360) + 360) % 360
        val now = SystemClock.elapsedRealtime()
        var diff = Math.abs(deg - lastDeg) % 360
        if (diff > 180) diff = 360 - diff
        val camMoved = cam != lastCam && (cam == null || lastCam == null || Math.abs(cam - lastCam!!) % 360 >= 2)
        if ((diff < 2 && !camMoved) || now - lastMs < 100) return
        lastCam = cam
        lastDeg = deg
        lastMs = now
        sink?.success(mapOf("deg" to deg, "acc" to accuracy, "cam" to cam))
    }

    private fun fromAccMag(): Boolean {
        val g = gravity ?: return false
        val m = geomag ?: return false
        return SensorManager.getRotationMatrix(r, null, g, m)
    }

    @Suppress("DEPRECATION")
    private fun screenRotation(): Int =
        if (Build.VERSION.SDK_INT >= 30) activity.display?.rotation ?: Surface.ROTATION_0
        else (activity.getSystemService(Context.WINDOW_SERVICE) as WindowManager).defaultDisplay.rotation
}
