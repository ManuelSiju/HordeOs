package dev.hordeos.hordeos

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.YuvImage
import android.media.ExifInterface
import android.os.Handler
import android.os.Looper
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.Face
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import com.google.mlkit.vision.face.FaceLandmark
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.atan2
import kotlin.math.hypot

/**
 * Platform channel "hordeos/faces" (Seek mission): ML Kit face detection (bundled
 * model, works offline) + aligned 112 x 112 crops for MobileFaceNet.
 *
 * - inJpeg {jpeg}: faces in a still photo (Brain, enrolment).
 * - inYuv {width, height, planes, rowStrides, pixelStrides, rotation}: faces in a
 *   camera frame (Eyes), rotated upright and scaled to <= 640 px first.
 *   Both -> [{rgb: 112*112*3 bytes, box: [x, y, w, h] permille of the upright image}],
 *   largest face first, at most 5, faces smaller than 40 px skipped.
 * - evidence {box, maxSide}: JPEG of the LAST frame around one face (face plus
 *   context), for a possible match only -> {jpeg, box: face box in permille of the crop}.
 * - forget: drop the last frame.
 *
 * Privacy (docs/OWNER_GUIDE.md "Seek"): only the newest frame is kept, in memory, until the
 * next call; crops go to Dart for embedding and are dropped there. Nothing is
 * written to disk or logged.
 *
 * Alignment: the eyes (ML Kit landmarks) are placed where MobileFaceNet's training
 * crops have them, (38.3, 51.7) and (73.5, 51.5) in 112 x 112, by a similarity
 * transform. Without eye landmarks the face box is scaled to fill the crop.
 */
class FaceChannel(messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val detector = FaceDetection.getClient(
        FaceDetectorOptions.Builder()
            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_FAST)
            .setLandmarkMode(FaceDetectorOptions.LANDMARK_MODE_ALL)
            .setMinFaceSize(0.08f)
            .build()
    )
    private var last: Bitmap? = null // newest upright frame, for evidence() only

    init {
        MethodChannel(messenger, "hordeos/faces").setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        worker.execute {
            try {
                val out: Any? = when (call.method) {
                    "inJpeg" -> {
                        val jpeg = call.argument<ByteArray>("jpeg")!!
                        faces(scaled(upright(jpeg, BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)), 1024))
                    }
                    "inYuv" -> faces(frame(call))
                    "evidence" -> evidence(call)
                    "forget" -> { keep(null); true }
                    else -> { main.post { result.notImplemented() }; return@execute }
                }
                main.post { result.success(out) }
            } catch (e: Throwable) {
                main.post { result.error("faces", e.toString(), null) }
            }
        }
    }

    private fun keep(b: Bitmap?) {
        val old = last
        last = b
        if (old != null && old !== b) old.recycle()
    }

    /**
     * Phone cameras store most photos sideways plus an EXIF "orientation" tag, and
     * BitmapFactory ignores that tag. Rotate/flip by it, or ML Kit sees a sideways
     * face and finds none (seen with a gallery photo from the A73, orientation 6).
     */
    private fun upright(jpeg: ByteArray, bmp: Bitmap): Bitmap {
        val o = try {
            ExifInterface(ByteArrayInputStream(jpeg)).getAttributeInt(
                ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        } catch (e: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
        val m = Matrix()
        when (o) {
            ExifInterface.ORIENTATION_ROTATE_90 -> m.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> m.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> m.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> m.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> m.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> { m.postRotate(90f); m.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_TRANSVERSE -> { m.postRotate(270f); m.postScale(-1f, 1f) }
            else -> return bmp
        }
        val out = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, true)
        if (out !== bmp) bmp.recycle()
        return out
    }

    private fun scaled(bmp: Bitmap, maxSide: Int): Bitmap {
        val s = minOf(1f, maxSide.toFloat() / maxOf(bmp.width, bmp.height))
        if (s >= 1f) return bmp
        val out = Bitmap.createScaledBitmap(bmp, (bmp.width * s).toInt(), (bmp.height * s).toInt(), true)
        bmp.recycle()
        return out
    }

    /** Camera planes -> upright bitmap, longest side <= 640. */
    private fun frame(call: MethodCall): Bitmap {
        val w = call.argument<Int>("width")!!
        val h = call.argument<Int>("height")!!
        val planes = call.argument<List<ByteArray>>("planes")!!
        val rs = call.argument<List<Int>>("rowStrides")!!
        val ps = call.argument<List<Int>>("pixelStrides")!!
        val rotation = call.argument<Int>("rotation") ?: 0
        val nv21 = if (planes.size == 1) planes[0] else FrameChannel.toNv21(w, h, planes, rs, ps)
        val raw = ByteArrayOutputStream()
        YuvImage(nv21, ImageFormat.NV21, w, h, null).compressToJpeg(Rect(0, 0, w, h), 90, raw)
        val bmp = BitmapFactory.decodeByteArray(raw.toByteArray(), 0, raw.size())
        val s = minOf(1f, 640f / maxOf(w, h))
        val m = Matrix().apply {
            postScale(s, s)
            if (rotation != 0) postRotate(rotation.toFloat())
        }
        val out = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, true)
        if (out !== bmp) bmp.recycle()
        return out
    }

    private fun faces(bmp: Bitmap): List<Map<String, Any>> {
        keep(bmp)
        val found = Tasks.await(detector.process(InputImage.fromBitmap(bmp, 0)))
            .filter { it.boundingBox.width() >= 40 && looksLikeFace(it) }
            .sortedByDescending { it.boundingBox.width() * it.boundingBox.height() }
            .take(5)
        return found.map { f ->
            val b = f.boundingBox
            mapOf(
                "rgb" to aligned(bmp, f),
                "box" to listOf(
                    b.left * 1000 / bmp.width, b.top * 1000 / bmp.height,
                    b.width() * 1000 / bmp.width, b.height() * 1000 / bmp.height,
                ),
            )
        }
    }

    /**
     * Fast-mode ML Kit sometimes "finds" a face in a texture (a keyboard gave a
     * 73 % "match" in testing). A real, usable face has both eyes found, level-ish
     * and a plausible distance apart for the box; anything else is not compared.
     */
    private fun looksLikeFace(f: Face): Boolean {
        val l = f.getLandmark(FaceLandmark.LEFT_EYE)?.position ?: return false
        val r = f.getLandmark(FaceLandmark.RIGHT_EYE)?.position ?: return false
        val w = f.boundingBox.width().toFloat()
        val dist = hypot(r.x - l.x, r.y - l.y)
        val tilt = Math.abs(r.y - l.y) / maxOf(1f, Math.abs(r.x - l.x))
        return dist >= 0.2f * w && dist <= 0.7f * w && tilt < 0.6f
    }

    /** 112 x 112 RGB bytes, eyes at MobileFaceNet's reference points when ML Kit found them. */
    private fun aligned(src: Bitmap, f: Face): ByteArray {
        val size = 112
        val l = f.getLandmark(FaceLandmark.LEFT_EYE)?.position
        val r = f.getLandmark(FaceLandmark.RIGHT_EYE)?.position
        val m = Matrix()
        if (l != null && r != null) {
            // ML Kit's LEFT_EYE is the subject's left eye = right side of the image.
            val (ix0, iy0, ix1, iy1) = if (l.x < r.x) listOf(l.x, l.y, r.x, r.y) else listOf(r.x, r.y, l.x, l.y)
            val dist = hypot(ix1 - ix0, iy1 - iy0)
            val angle = Math.toDegrees(atan2((iy1 - iy0).toDouble(), (ix1 - ix0).toDouble())).toFloat()
            val s = (73.5f - 38.3f) / dist
            m.postTranslate(-(ix0 + ix1) / 2f, -(iy0 + iy1) / 2f)
            m.postRotate(-angle)
            m.postScale(s, s)
            m.postTranslate((38.3f + 73.5f) / 2f, 51.6f)
        } else {
            val b = f.boundingBox
            val s = size.toFloat() / maxOf(b.width(), b.height())
            m.postTranslate(-b.exactCenterX(), -b.exactCenterY())
            m.postScale(s, s)
            m.postTranslate(size / 2f, size / 2f)
        }
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        Canvas(out).drawBitmap(src, m, Paint(Paint.FILTER_BITMAP_FLAG))
        val px = IntArray(size * size)
        out.getPixels(px, 0, size, 0, 0, size, size)
        out.recycle()
        val rgb = ByteArray(size * size * 3)
        var i = 0
        for (p in px) {
            rgb[i++] = (p shr 16 and 0xff).toByte()
            rgb[i++] = (p shr 8 and 0xff).toByte()
            rgb[i++] = (p and 0xff).toByte()
        }
        return rgb
    }

    /** Face plus context from the last frame, as a JPEG; box = the face inside the crop. */
    private fun evidence(call: MethodCall): Map<String, Any>? {
        val bmp = last ?: return null
        val box = call.argument<List<Int>>("box")!!
        val maxSide = call.argument<Int>("maxSide") ?: 320
        val fx = box[0] * bmp.width / 1000; val fy = box[1] * bmp.height / 1000
        val fw = box[2] * bmp.width / 1000; val fh = box[3] * bmp.height / 1000
        val pad = maxOf(fw, fh) // one face size of context on every side
        val x0 = (fx - pad).coerceAtLeast(0); val y0 = (fy - pad).coerceAtLeast(0)
        val x1 = (fx + fw + pad).coerceAtMost(bmp.width); val y1 = (fy + fh + pad).coerceAtMost(bmp.height)
        val crop = Bitmap.createBitmap(bmp, x0, y0, x1 - x0, y1 - y0)
        val s = minOf(1f, maxSide.toFloat() / maxOf(crop.width, crop.height))
        val out = if (s < 1f) Bitmap.createScaledBitmap(crop, (crop.width * s).toInt(), (crop.height * s).toInt(), true) else crop
        val o = ByteArrayOutputStream()
        out.compress(Bitmap.CompressFormat.JPEG, 70, o)
        val cw = x1 - x0; val ch = y1 - y0
        val res = mapOf(
            "jpeg" to o.toByteArray(),
            "box" to listOf((fx - x0) * 1000 / cw, (fy - y0) * 1000 / ch, fw * 1000 / cw, fh * 1000 / ch),
        )
        if (out !== crop) out.recycle()
        if (crop !== bmp) crop.recycle()
        return res
    }
}
