package dev.hordeos.hordeos

// Barometer (item 13): air pressure for "about N floors above / below" between an
// SOS phone and the rescuer who reached it. Both read at contact time, seconds
// apart and a few metres apart, so weather drift cancels out. Phones without a
// pressure sensor return null and the app hides the line.
//
// One shared low-rate listener, smoothed (EMA), value in whole pascals
// (1 Pa ~ 8 cm of height near sea level). Started on first use, never needed for
// anything else.

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.SystemClock

object Baro : SensorEventListener {
    private var sm: SensorManager? = null
    private var started = false
    private var pa = Double.NaN
    private var atMs = 0L

    /** True if this phone has a pressure sensor. */
    fun present(context: Context): Boolean =
        (context.applicationContext.getSystemService(Context.SENSOR_SERVICE) as SensorManager)
            .getDefaultSensor(Sensor.TYPE_PRESSURE) != null

    /** Start listening (idempotent). False if there is no barometer. */
    fun start(context: Context): Boolean {
        if (started) return true
        val m = context.applicationContext.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val s = m.getDefaultSensor(Sensor.TYPE_PRESSURE) ?: return false
        sm = m
        started = m.registerListener(this, s, SensorManager.SENSOR_DELAY_NORMAL)
        return started
    }

    fun stop() {
        sm?.unregisterListener(this)
        started = false
    }

    /** Smoothed pressure in Pa, or null if none in the last 10 s. */
    fun latestPa(): Int? =
        if (pa.isNaN() || SystemClock.elapsedRealtime() - atMs > 10_000) null else Math.round(pa).toInt()

    override fun onSensorChanged(e: SensorEvent) {
        val v = e.values[0].toDouble() * 100.0 // hPa -> Pa
        if (v < 30_000 || v > 110_000) return // not a real air pressure
        pa = if (pa.isNaN()) v else pa + 0.2 * (v - pa)
        atMs = SystemClock.elapsedRealtime()
    }

    override fun onAccuracyChanged(s: Sensor?, a: Int) {}
}
