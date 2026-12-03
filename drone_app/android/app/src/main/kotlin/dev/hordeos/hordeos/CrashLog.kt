package dev.hordeos.hordeos

import android.content.Context
import android.os.SystemClock
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Crash and exception log, one file per device: <app external files>/crash.log
 * (`adb pull /sdcard/Android/data/<pkg>/files/crash.log`, read by `make soak`).
 *
 * Native uncaught exceptions (any thread, including the SOS service) and Dart /
 * Flutter errors (sent over the "hordeos/system" channel, method "crash") are
 * appended as entries starting with "=== ". The wall-clock time here is only for
 * humans reading the file; nothing in the mesh uses it. Capped at 256 KB: the
 * older half moves to crash.log.1.
 */
object CrashLog {
    private const val MAX_BYTES = 256 * 1024

    fun file(ctx: Context): File? = ctx.getExternalFilesDir(null)?.let { File(it, "crash.log") }

    @Synchronized
    fun append(ctx: Context, kind: String, text: String) {
        try {
            val f = file(ctx) ?: return
            if (f.exists() && f.length() > MAX_BYTES) f.renameTo(File(f.parentFile, "crash.log.1"))
            val now = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date())
            val up = SystemClock.elapsedRealtime() / 1000
            f.appendText("=== $now (uptime ${up}s) $kind\n${text.trimEnd()}\n")
        } catch (_: Throwable) {
            // Never let logging a crash cause another one.
        }
    }

    /** Write native uncaught exceptions to the file, then let Android handle them as before. */
    fun install(ctx: Context) {
        val app = ctx.applicationContext
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        if (previous is Handler) return
        Thread.setDefaultUncaughtExceptionHandler(Handler(app, previous))
    }

    private class Handler(val ctx: Context, val previous: Thread.UncaughtExceptionHandler?) :
        Thread.UncaughtExceptionHandler {
        override fun uncaughtException(t: Thread, e: Throwable) {
            append(ctx, "native crash (thread ${t.name})", e.stackTraceToString().lines().take(40).joinToString("\n"))
            previous?.uncaughtException(t, e)
        }
    }
}
