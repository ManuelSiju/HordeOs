package dev.hordeos.hordeos

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CrashLog.install(this)
        SystemChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        FrameChannel(flutterEngine.dartExecutor.binaryMessenger)
        FaceChannel(flutterEngine.dartExecutor.binaryMessenger)
        BleChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        EarsChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger) // Ears: events only, never audio
        SmsChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        MotionChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        CompassChannel(this, flutterEngine.dartExecutor.binaryMessenger)
    }
}
