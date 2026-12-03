package dev.hordeos.hordeos

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.SystemClock
import kotlin.math.abs
import kotlin.math.sqrt

/**
 * Fall and stillness from the accelerometer (~50 Hz). A simple heuristic, not a
 * medical fall detector: dropping the phone also counts as a fall, which is why
 * the app asks "Are you OK?" for 30 s before it sends anything.
 *
 * - fall: free fall (|a| < 3 m/s² for >= 80 ms), then an impact (|a| > 24 m/s²,
 *   ~2.5 g) within 1 s, then the phone lies quiet 2 s later.
 * - still: no movement for [stillAfterS] seconds (0 = never report). Reported
 *   once; "moving" when it moves again.
 * - [lastMoved]: elapsedRealtime of the last movement (no wall clock).
 */
class Motion(
    ctx: Context,
    private val rate: Int = SensorManager.SENSOR_DELAY_GAME, // falls need ~50 Hz; stillness alone needs far less
    private val onEvent: (String) -> Unit,
) : SensorEventListener {
    private val sm = ctx.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val acc: Sensor? = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    val available get() = acc != null

    @Volatile var lastMoved = SystemClock.elapsedRealtime()
    var stillAfterS = 0
    private var stillFired = false
    private var on = false

    private var avg = SensorManager.GRAVITY_EARTH // slow average of |a|
    private val recent = FloatArray(50) // last ~1 s of |a|
    private var ri = 0
    private var freeSince = 0L
    private var freeAt = 0L
    private var impactAt = 0L

    fun start() {
        if (on || acc == null) return
        on = true
        lastMoved = SystemClock.elapsedRealtime()
        stillFired = false
        sm.registerListener(this, acc, rate)
    }

    fun stop() {
        if (!on) return
        on = false
        sm.unregisterListener(this)
    }

    /** Seconds since the last movement. */
    fun stillS(): Long = (SystemClock.elapsedRealtime() - lastMoved) / 1000

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    override fun onSensorChanged(e: SensorEvent) {
        val now = SystemClock.elapsedRealtime()
        val (x, y, z) = Triple(e.values[0], e.values[1], e.values[2])
        val m = sqrt(x * x + y * y + z * z)
        avg += 0.05f * (m - avg)
        recent[ri] = m
        ri = (ri + 1) % recent.size
        if (rate != SensorManager.SENSOR_DELAY_GAME) freeSince = 0L // too slow to see a fall; stillness only

        if (abs(m - avg) > 0.8f) {
            lastMoved = now
            if (stillFired) {
                stillFired = false
                onEvent("moving")
            }
        }

        // Fall: free fall -> impact -> quiet.
        if (m < 3f) {
            if (freeSince == 0L) freeSince = now
            if (now - freeSince >= 80) freeAt = now
        } else {
            freeSince = 0L
        }
        if (freeAt > 0 && m > 24f && now - freeAt < 1000) {
            impactAt = now
            freeAt = 0
        }
        if (impactAt > 0 && now - impactAt > 2000) {
            impactAt = 0
            if (quiet()) onEvent("fall")
        }

        if (stillAfterS > 0 && !stillFired && now - lastMoved > stillAfterS * 1000L) {
            stillFired = true
            onEvent("still")
        }
    }

    /** Little movement over the last second (std dev of |a| < 1.5 m/s²). */
    private fun quiet(): Boolean {
        val mean = recent.average().toFloat()
        val v = recent.fold(0f) { a, r -> a + (r - mean) * (r - mean) } / recent.size
        return sqrt(v) < 1.5f
    }
}
