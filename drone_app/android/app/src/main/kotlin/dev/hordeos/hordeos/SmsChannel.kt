package dev.hordeos.hordeos

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.telephony.SmsManager
import android.telephony.TelephonyManager
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Platform channel "hordeos/sms": the Gateway's way out (Beacon mission, docs/OWNER_GUIDE.md "Beacon").
 *
 * Two build flavors decide how an SOS leaves the phone:
 * - demo (sideloaded): the manifest declares SEND_SMS, so we send directly with
 *   SmsManager and report the radio's answer (sent / failed).
 * - store (Play Store): no SEND_SMS (Play policy). We open the SMS app with the
 *   message filled in; the owner presses Send.
 * We detect the flavor by asking whether SEND_SMS is declared, so no BuildConfig.
 *
 * Methods:
 * - info -> {direct, telephony, sim}: can this phone send by itself, does it
 *   have a phone radio, is a SIM ready.
 * - send({to, text}) -> "sent" | "opened" (store flavor), or an error.
 */
class SmsChannel(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    private val main = Handler(Looper.getMainLooper())
    private var nextId = 1

    init {
        MethodChannel(messenger, "hordeos/sms").setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "info" -> result.success(info())
            "send" -> send(call.argument<String>("to") ?: "", call.argument<String>("text") ?: "", result)
            else -> result.notImplemented()
        }
    }

    private fun direct(): Boolean = try {
        val pi = activity.packageManager.getPackageInfo(activity.packageName, PackageManager.GET_PERMISSIONS)
        pi.requestedPermissions?.contains(Manifest.permission.SEND_SMS) == true
    } catch (e: Exception) {
        false
    }

    private fun info(): Map<String, Any> {
        val tm = activity.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
        val telephony = activity.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY)
        return mapOf(
            "direct" to direct(),
            "telephony" to telephony,
            "sim" to (tm?.simState == TelephonyManager.SIM_STATE_READY),
        )
    }

    private fun send(to: String, text: String, result: MethodChannel.Result) {
        if (to.isBlank() || text.isBlank()) return result.error("sms", "no number or no text", null)
        if (!direct()) {
            // Store flavor: the owner sends it from their SMS app.
            return try {
                val i = Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:" + Uri.encode(to)))
                    .putExtra("sms_body", text)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                activity.startActivity(i)
                result.success("opened")
            } catch (e: Exception) {
                result.error("sms", "no SMS app: ${e.message}", null)
            }
        }
        if (activity.checkSelfPermission(Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) {
            return result.error("sms", "SMS permission not granted", null)
        }
        val tm = activity.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
        if (tm?.simState != TelephonyManager.SIM_STATE_READY) {
            return result.error("sms", "no SIM ready", null)
        }
        sendDirect(to, text, result)
    }

    /** Send every part; answer once the radio has reported on all of them (or 30 s). */
    @SuppressLint("UnspecifiedRegisterReceiverFlag")
    private fun sendDirect(to: String, text: String, result: MethodChannel.Result) {
        val sms: SmsManager = if (Build.VERSION.SDK_INT >= 31) {
            activity.getSystemService(SmsManager::class.java)
        } else {
            @Suppress("DEPRECATION") SmsManager.getDefault()
        }
        val parts = sms.divideMessage(text)
        val action = "dev.hordeos.hordeos.SMS_SENT." + nextId++
        var left = parts.size
        var error: String? = null
        var done = false
        lateinit var receiver: BroadcastReceiver

        fun finish() {
            if (done) return
            done = true
            try { activity.unregisterReceiver(receiver) } catch (_: Exception) {}
            if (error == null) {
                Log.i(SystemChannel.TAG, "[sms] sent ${parts.size} part(s)")
                result.success("sent")
            } else {
                Log.w(SystemChannel.TAG, "[sms] failed: $error")
                result.error("sms", error, null)
            }
        }

        receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                if (resultCode != Activity.RESULT_OK && error == null) {
                    error = when (resultCode) {
                        SmsManager.RESULT_ERROR_NO_SERVICE -> "no mobile service"
                        SmsManager.RESULT_ERROR_RADIO_OFF -> "radio off (airplane mode?)"
                        SmsManager.RESULT_ERROR_NULL_PDU -> "message rejected"
                        SmsManager.RESULT_ERROR_LIMIT_EXCEEDED -> "too many SMS (Android limit)"
                        9 -> "radio not available" // RESULT_RADIO_NOT_AVAILABLE (API 30+)
                        10 -> "network rejected the SMS" // RESULT_NETWORK_REJECT
                        else -> "send error $resultCode"
                    }
                }
                if (--left <= 0) finish()
            }
        }
        if (Build.VERSION.SDK_INT >= 33) {
            activity.registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
        } else {
            activity.registerReceiver(receiver, IntentFilter(action))
        }
        val sent = ArrayList<PendingIntent>()
        for (k in parts.indices) {
            val i = Intent(action).setPackage(activity.packageName)
            sent.add(PendingIntent.getBroadcast(activity, k, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT))
        }
        try {
            sms.sendMultipartTextMessage(to, null, parts, sent, null)
        } catch (e: Exception) {
            error = "send failed: ${e.message}"
            finish()
            return
        }
        main.postDelayed({
            if (!done) {
                error = error ?: "no answer from the radio in 30 s"
                finish()
            }
        }, 30_000)
    }
}
