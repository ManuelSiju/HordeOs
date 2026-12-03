package dev.hordeos.hordeos

import android.app.Activity
import android.hardware.SensorManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * "Fall check" (owner's choice, default off): channel "hordeos/motion".
 *
 * - watch({on, still_s}): start/stop the accelerometer watch (Motion.kt) while
 *   the app is open. Events on "hordeos/motion/events": "fall" | "still" | "moving".
 * - steady(bool): low-rate stillness for the leader score: "steady:still" after
 *   60 s without movement, "steady:moving" when it moves again.
 * - wake(): turn the screen on and show over the lock screen, so the person
 *   sees "Are you OK?" after a fall.
 * Android stops delivering accelerometer events to apps in the background;
 * during SOS the foreground service keeps its own Motion for last_moved_s.
 */
class MotionChannel(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private val motion = Motion(activity.applicationContext) { kind ->
        Log.i(SystemChannel.TAG, "[motion] $kind")
        main.post { sink?.success(kind) }
    }

    // Stability for the leader score (D11): still = no movement for 60 s. Low rate
    // (SENSOR_DELAY_NORMAL, ~5 Hz) so it costs little; events "steady:still" / "steady:moving".
    private val steady = Motion(activity.applicationContext, SensorManager.SENSOR_DELAY_NORMAL) { kind ->
        main.post { sink?.success("steady:$kind") }
    }.also { it.stillAfterS = 60 }

    init {
        MethodChannel(messenger, "hordeos/motion").setMethodCallHandler(this)
        EventChannel(messenger, "hordeos/motion/events").setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "watch" -> {
                if (!motion.available) return result.success(false)
                motion.stillAfterS = call.argument<Int>("still_s") ?: 0
                if (call.argument<Boolean>("on") == true) motion.start() else motion.stop()
                result.success(true)
            }
            "steady" -> {
                if (!steady.available) return result.success(false)
                if (call.arguments == true) steady.start() else steady.stop()
                result.success(true)
            }
            "wake" -> {
                wake()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun wake() {
        activity.runOnUiThread {
            if (Build.VERSION.SDK_INT >= 27) {
                activity.setShowWhenLocked(true)
                activity.setTurnScreenOn(true)
            } else {
                @Suppress("DEPRECATION")
                activity.window.addFlags(
                    WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
                )
            }
            // setTurnScreenOn only acts when the window is shown; a short wake lock turns it on now.
            try {
                val pm = activity.getSystemService(PowerManager::class.java)
                @Suppress("DEPRECATION")
                pm.newWakeLock(
                    PowerManager.SCREEN_BRIGHT_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP, "hordeos:areyouok"
                ).acquire(10_000)
            } catch (e: Exception) {
                Log.w(SystemChannel.TAG, "[motion] wake failed: ${e.message}")
            }
        }
    }
}
