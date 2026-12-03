package dev.hordeos.hordeos

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Rect
import android.graphics.YuvImage
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * Platform channel "hordeos/frames": image work that is slow in Dart on old phones.
 * Everything runs on one background thread; replies go back on the main thread.
 *
 * - yuvToJpeg {width, height, planes, rowStrides, pixelStrides, rotation, maxSide, quality}
 *   camera frame (NV21 single plane, or YUV_420_888 three planes) -> JPEG, rotated
 *   upright and scaled so the longest side is <= maxSide. (Eyes: 480 px, q70.)
 * - jpegToRgb {jpeg, size} -> {rgb: size*size*3 bytes, w, h}: model input for the
 *   Brain (stretched to size x size; w/h are the JPEG's own size).
 * - scaleJpeg {jpeg, maxSide, quality} -> smaller JPEG (Finding snapshots).
 */
class FrameChannel(messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, "hordeos/frames").setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        worker.execute {
            try {
                val out: Any? = when (call.method) {
                    "yuvToJpeg" -> yuvToJpeg(call)
                    "jpegToRgb" -> jpegToRgb(call)
                    "scaleJpeg" -> scaleJpeg(call)
                    else -> { main.post { result.notImplemented() }; return@execute }
                }
                main.post { result.success(out) }
            } catch (e: Throwable) {
                main.post { result.error("frame", e.toString(), null) }
            }
        }
    }

    private fun yuvToJpeg(call: MethodCall): ByteArray {
        val w = call.argument<Int>("width")!!
        val h = call.argument<Int>("height")!!
        val planes = call.argument<List<ByteArray>>("planes")!!
        val rowStrides = call.argument<List<Int>>("rowStrides")!!
        val pixelStrides = call.argument<List<Int>>("pixelStrides")!!
        val rotation = call.argument<Int>("rotation") ?: 0
        val maxSide = call.argument<Int>("maxSide") ?: 480
        val quality = call.argument<Int>("quality") ?: 70

        val nv21 = if (planes.size == 1) planes[0] else toNv21(w, h, planes, rowStrides, pixelStrides)
        val raw = ByteArrayOutputStream()
        YuvImage(nv21, ImageFormat.NV21, w, h, null).compressToJpeg(Rect(0, 0, w, h), 90, raw)
        val bmp = BitmapFactory.decodeByteArray(raw.toByteArray(), 0, raw.size())
        val scale = minOf(1f, maxSide.toFloat() / maxOf(w, h))
        val m = Matrix().apply {
            postScale(scale, scale)
            if (rotation != 0) postRotate(rotation.toFloat())
        }
        val out = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, true)
        bmp.recycle()
        return compress(out, quality)
    }

    companion object {
    /** YUV_420_888 (any strides) -> NV21 (Y plane, then interleaved V/U). Also used by FaceChannel. */
    fun toNv21(w: Int, h: Int, planes: List<ByteArray>, rs: List<Int>, ps: List<Int>): ByteArray {
        val out = ByteArray(w * h * 3 / 2)
        var o = 0
        val y = planes[0]
        for (row in 0 until h) {
            System.arraycopy(y, row * rs[0], out, o, w)
            o += w
        }
        val u = planes[1]
        val v = planes[2]
        for (row in 0 until h / 2) {
            for (col in 0 until w / 2) {
                val iu = row * rs[1] + col * ps[1]
                val iv = row * rs[2] + col * ps[2]
                out[o++] = if (iv < v.size) v[iv] else 0
                out[o++] = if (iu < u.size) u[iu] else 0
            }
        }
        return out
    }
    }

    private fun jpegToRgb(call: MethodCall): Map<String, Any> {
        val jpeg = call.argument<ByteArray>("jpeg")!!
        val size = call.argument<Int>("size") ?: 320
        val bmp = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
        val scaled = Bitmap.createScaledBitmap(bmp, size, size, true)
        val px = IntArray(size * size)
        scaled.getPixels(px, 0, size, 0, 0, size, size)
        val rgb = ByteArray(size * size * 3)
        var i = 0
        for (p in px) {
            rgb[i++] = (p shr 16 and 0xff).toByte()
            rgb[i++] = (p shr 8 and 0xff).toByte()
            rgb[i++] = (p and 0xff).toByte()
        }
        val res = mapOf("rgb" to rgb, "w" to bmp.width, "h" to bmp.height)
        if (scaled !== bmp) scaled.recycle()
        bmp.recycle()
        return res
    }

    private fun scaleJpeg(call: MethodCall): ByteArray {
        val jpeg = call.argument<ByteArray>("jpeg")!!
        val maxSide = call.argument<Int>("maxSide") ?: 320
        val quality = call.argument<Int>("quality") ?: 60
        val bmp = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
        val s = minOf(1f, maxSide.toFloat() / maxOf(bmp.width, bmp.height))
        val out = if (s < 1f) Bitmap.createScaledBitmap(bmp, (bmp.width * s).toInt(), (bmp.height * s).toInt(), true) else bmp
        val bytes = compress(out, quality)
        if (out !== bmp) out.recycle()
        bmp.recycle()
        return bytes
    }

    private fun compress(b: Bitmap, quality: Int): ByteArray {
        val o = ByteArrayOutputStream()
        b.compress(Bitmap.CompressFormat.JPEG, quality, o)
        return o.toByteArray()
    }
}
