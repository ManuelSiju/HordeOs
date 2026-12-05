package dev.hordeos.hordeos

// Ears (item 11): listens on this phone and reports only events, never audio.
//
// One AudioRecord loop (16 kHz mono, 32 ms frames) runs two small detectors:
//  - whistle: a narrow tone 800-4000 Hz standing well above the rest of the band
//    (peak/mean >= 10x, and >= half of all energy in that one peak, which a
//    voice's harmonics never reach) and the noise floor, steady for >= 0.4 s;
//  - knock: 3+ sharp impulses (>= 12 dB over the floor, a 9 dB jump, that dies away
//    within ~100 ms) 120-900 ms apart within 3 s.
// "help": when a loud, voice-like sound lasts >= 0.3 s the loop pauses and the
// phone's own SpeechRecognizer listens for ~4 s, preferring offline recognition;
// a result containing a keyword (help, save, rakshikkane, bachao) is an event.
// If the phone cannot recognise speech offline, that is reported once and the
// whistle/knock detectors keep running.
//
// Events: {type: level, db} 4x per second; {type: sound, kind, conf, detail};
// {type: status, text}. Samples stay in this function's buffers.

import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

class EarsChannel(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    @Volatile private var running = false
    @Volatile private var paused = false
    private var thread: Thread? = null
    private var recognizer: SpeechRecognizer? = null
    private var speechOk = true
    private var speechFails = 0
    private var speechBroken = false // this app run: the recogniser failed, don't retry

    init {
        MethodChannel(messenger, "hordeos/ears").setMethodCallHandler(this)
        EventChannel(messenger, "hordeos/ears/events").setStreamHandler(this)
    }

    override fun onListen(args: Any?, events: EventChannel.EventSink?) { sink = events }
    override fun onCancel(args: Any?) { sink = null }

    private fun emit(m: Map<String, Any?>) = main.post { sink?.success(m) }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> { start(); result.success(true) }
            "stop" -> { stop(); result.success(true) }
            "speechAvailable" -> result.success(SpeechRecognizer.isRecognitionAvailable(context))
            else -> result.notImplemented()
        }
    }

    private fun start() {
        if (running) return
        running = true
        paused = false
        speechOk = !speechBroken && SpeechRecognizer.isRecognitionAvailable(context)
        if (!speechOk) emit(mapOf("type" to "status", "text" to "no speech recogniser: whistle and knock only"))
        thread = Thread({
            try { loop() } catch (e: Throwable) {
                Log.e("HordeOS", "ears loop died: $e")
                emit(mapOf("type" to "status", "text" to "microphone stopped ($e)"))
            }
        }, "hordeos-ears").also { it.start() }
    }

    private fun stop() {
        running = false
        thread?.join(500)
        thread = null
        main.post { recognizer?.destroy(); recognizer = null }
    }

    // ---- DSP loop -------------------------------------------------------------

    private val rate = 16000
    private val n = 512 // 32 ms

    private fun loop() {
        while (running) {
            if (paused) { Thread.sleep(100); continue }
            val minBuf = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            val rec = try {
                AudioRecord(MediaRecorder.AudioSource.MIC, rate, AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT, max(minBuf, n * 4))
            } catch (e: SecurityException) {
                emit(mapOf("type" to "status", "text" to "microphone permission missing")); running = false; return
            }
            if (rec.state != AudioRecord.STATE_INITIALIZED) {
                emit(mapOf("type" to "status", "text" to "microphone busy")); rec.release(); Thread.sleep(2000); continue
            }
            rec.startRecording()
            Log.i("HordeOS", "ears: recording (state ${rec.recordingState})")
            emit(mapOf("type" to "status", "text" to "listening"))
            try { listen(rec) } finally { rec.stop(); rec.release() }
        }
    }

    private val re = DoubleArray(n)
    private val im = DoubleArray(n)
    private val window = DoubleArray(n) { 0.5 - 0.5 * cos(2 * PI * it / (n - 1)) }

    private fun listen(rec: AudioRecord) {
        val buf = ShortArray(n)
        var floor = -60.0 // dBFS, slow minimum tracker
        var prevDb = -90.0
        var frame = 0L
        // whistle
        var tonalRun = 0; var tonalBin = -1; var tonalBest = 0.0
        // knock
        val impulses = ArrayDeque<Long>()
        var impulseAt = -100L; var impulsePeak = -90.0
        // voice
        var voiceRun = 0
        var coolUntil = 0L
        while (running && !paused) {
            var got = 0
            while (got < n) { val r = rec.read(buf, got, n - got); if (r <= 0) return; got += r }
            frame++
            var sum = 0.0
            for (i in 0 until n) { val x = buf[i] / 32768.0; sum += x * x; re[i] = x * window[i]; im[i] = 0.0 }
            val db = 10 * log10(sum / n + 1e-12)
            floor = if (db < floor) floor + 0.2 * (db - floor) else floor + 0.002 * (db - floor)
            if (frame % 8 == 0L) emit(mapOf("type" to "level", "db" to db.toInt(), "floor" to floor.toInt()))
            fft(re, im)
            val binHz = rate.toDouble() / n
            // band powers
            var voice = 0.0; var total = 0.0; var bandSum = 0.0; var peak = 0.0; var peakBin = 0; var bandBins = 0
            for (k in 1 until n / 2) {
                val p = re[k] * re[k] + im[k] * im[k]
                val hz = k * binHz
                total += p
                if (hz in 300.0..3400.0) voice += p
                if (hz in 800.0..4000.0) { bandSum += p; bandBins++; if (p > peak) { peak = p; peakBin = k } }
            }
            val ratio = peak / (bandSum / max(bandBins, 1) + 1e-15)
            // Share of all energy in the peak (±2 bins): a whistle is one pure tone
            // (> 0.5); a voice spreads over many harmonics (TTS "help" was 0.1-0.3).
            var peakPow = 0.0
            for (k in max(1, peakBin - 2)..min(n / 2 - 1, peakBin + 2)) peakPow += re[k] * re[k] + im[k] * im[k]
            val peakShare = peakPow / (total + 1e-15)
            val loud = db - floor
            // First 2 s: only learn the background level (it fired at start-up before).
            val cooling = frame < coolUntil || frame < 62
            if (frame < 62) floor = if (frame == 1L) db else min(floor, db) + 0.05 * (db - min(floor, db))

            // Whistle: tonal, loud, same pitch (±3 bins) for >= 12 frames.
            if (ratio >= 10 && peakShare >= 0.5 && loud >= 12 && (tonalBin < 0 || abs(peakBin - tonalBin) <= 3)) {
                tonalRun++; tonalBin = peakBin; tonalBest = max(tonalBest, ratio)
                if (tonalRun == 12 && !cooling) {
                    val conf = min(99.0, 55 + 8 * log10(tonalBest) * 2 + min(loud, 30.0) / 2).toInt()
                    emit(mapOf("type" to "sound", "kind" to "whistle", "conf" to conf,
                        "detail" to "${(peakBin * binHz).toInt()} Hz, ${loud.toInt()} dB over background"))
                    coolUntil = frame + 94 // 3 s
                }
            } else { tonalRun = 0; tonalBin = -1; tonalBest = 0.0 }

            // Knock: sharp onset that dies within 3 frames.
            if (loud >= 12 && db - prevDb >= 9 && frame - impulseAt > 3) { impulseAt = frame; impulsePeak = db}
            if (impulseAt > 0 && frame - impulseAt == 3L) {
                if (db < impulsePeak - 10) {
                    impulses.addLast(impulseAt)
                    while (impulses.isNotEmpty() && impulseAt - impulses.first() > 94) impulses.removeFirst()
                    val gaps = impulses.zipWithNext { a, b -> b - a }
                    val regular = gaps.isNotEmpty() && gaps.all { it in 4..28 } // 120-900 ms
                    if (impulses.size >= 3 && regular && !cooling) {
                        val conf = min(99, 55 + 10 * impulses.size).toInt()
                        emit(mapOf("type" to "sound", "kind" to "knock", "conf" to conf,
                            "detail" to "${impulses.size} knocks in ${((impulses.last() - impulses.first()) * 32)} ms"))
                        impulses.clear(); coolUntil = frame + 94
                    }
                }
                impulseAt = -100
            }

            // Voice-like: loud, energy mostly in the speech band, not a tone.
            val voiceShare = voice / (total + 1e-15)
            // Words have short gaps: count up on voice-like frames, down (not to zero) otherwise.
            if (speechOk && loud >= 12 && peakShare < 0.5 && voiceShare > 0.5) voiceRun++ else voiceRun = max(0, voiceRun - 2)
            if (voiceRun >= 8 && !cooling) {
                voiceRun = 0
                coolUntil = frame + 94
                paused = true // hand the mic to the recogniser
                emit(mapOf("type" to "status", "text" to "voice heard: checking for a call for help"))
                main.post { try { recognise() } catch (e: Exception) { Log.w("HordeOS", "ears recognise: $e"); paused = false } }
                return
            }
            prevDb = db
        }
    }

    // ---- "help" keyword --------------------------------------------------------

    private val keywords = listOf("help", "save", "rakshikkane", "rakshikku", "bachao", "sahayam")

    private fun recognise() {
        val r = recognizer ?: SpeechRecognizer.createSpeechRecognizer(context).also { recognizer = it }
        val resume = { paused = false }
        r.setRecognitionListener(object : RecognitionListener {
            override fun onResults(b: Bundle?) {
                speechFails = 0
                emit(mapOf("type" to "status", "text" to "speech: ${b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.take(40) ?: "nothing"}"))
                check(b, final = true); resume()
            }
            override fun onPartialResults(b: Bundle?) { check(b, final = false) }
            override fun onError(error: Int) {
                emit(mapOf("type" to "status", "text" to "speech check ended (code $error)"))
                if (error == SpeechRecognizer.ERROR_NETWORK || error == SpeechRecognizer.ERROR_NETWORK_TIMEOUT ||
                    error == SpeechRecognizer.ERROR_SERVER || error == 13 /* language unavailable */) {
                    speechOk = false; speechBroken = true
                    emit(mapOf("type" to "status", "text" to "speech needs an offline language pack here: whistle and knock only"))
                } else if (error != SpeechRecognizer.ERROR_NO_MATCH && error != SpeechRecognizer.ERROR_SPEECH_TIMEOUT && ++speechFails >= 2) {
                    // e.g. the Google app's recogniser crashing on an old phone (Oppo A11k).
                    speechOk = false; speechBroken = true
                    emit(mapOf("type" to "status", "text" to "speech recogniser not working here (error $error): whistle and knock only"))
                }
                resume()
            }
            override fun onReadyForSpeech(p: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(v: Float) {}
            override fun onBufferReceived(b: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onEvent(t: Int, p: Bundle?) {}
        })
        val i = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
        }
        try { r.startListening(i) } catch (e: Exception) { Log.w("HordeOS", "ears: $e"); resume() }
        main.postDelayed({ if (paused) { r.stopListening() } }, 4000)
        main.postDelayed({
            if (paused) { // no answer at all: the recogniser service died
                paused = false
                if (++speechFails >= 2 && speechOk) {
                    speechOk = false; speechBroken = true
                    emit(mapOf("type" to "status", "text" to "speech recogniser not answering here: whistle and knock only"))
                }
            }
        }, 6000) // never stay deaf
    }

    private var lastHelpMs = 0L

    private fun check(b: Bundle?, final: Boolean) {
        val texts = b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION) ?: return
        val scores = b.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)
        for ((idx, t) in texts.withIndex()) {
            val words = t.lowercase().split(Regex("[^a-z]+"))
            val hit = keywords.firstOrNull { k -> words.any { it == k } } ?: continue
            val now = System.nanoTime() / 1_000_000
            if (now - lastHelpMs < 5000) return
            lastHelpMs = now
            // Recogniser confidence when given (often -1 or 0 offline): else rank-based.
            val s = scores?.getOrNull(idx)?.takeIf { it > 0f }
            val conf = if (s != null) (60 + 39 * s).toInt() else if (final) 70 - 5 * idx else 60
            emit(mapOf("type" to "sound", "kind" to "help", "conf" to conf, "detail" to "heard \"$hit\""))
            return
        }
    }

    // In-place radix-2 FFT (n = 512).
    private fun fft(x: DoubleArray, y: DoubleArray) {
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while (j and bit != 0) { j = j xor bit; bit = bit shr 1 }
            j = j xor bit
            if (i < j) { var t = x[i]; x[i] = x[j]; x[j] = t; t = y[i]; y[i] = y[j]; y[j] = t }
        }
        var len = 2
        while (len <= n) {
            val ang = -2 * PI / len
            for (i in 0 until n step len) {
                for (k in 0 until len / 2) {
                    val wr = cos(ang * k); val wi = sin(ang * k)
                    val ur = x[i + k]; val ui = y[i + k]
                    val vr = x[i + k + len / 2] * wr - y[i + k + len / 2] * wi
                    val vi = x[i + k + len / 2] * wi + y[i + k + len / 2] * wr
                    x[i + k] = ur + vr; y[i + k] = ui + vi
                    x[i + k + len / 2] = ur - vr; y[i + k + len / 2] = ui - vi
                }
            }
            len = len shl 1
        }
    }
}
