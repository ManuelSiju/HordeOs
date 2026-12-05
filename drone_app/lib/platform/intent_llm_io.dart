// On-device intent model for goal chat (D25), Android only, via
// flutter_gemma (MediaPipe LLM inference). The model file is not bundled: the
// owner copies it to the phone once (docs/OWNER_GUIDE.md "Other features"):
//   adb push <model>.task /sdcard/Android/data/dev.hordeos.hordeos/files/models/
// Gemma 3 1B (licence acceptance needed on Hugging Face) or Qwen2.5-0.5B (Apache-2.0).
//
// A phone with the file loads it at start-up and runs one test goal. Under
// aiCheckSeconds it is [goalReady]: it offers "ai.goal" and understands goals for
// itself and for phones without the model (Drone.aiGoalHorde). A phone without
// the file, or too slow, simply doesn't offer it; nothing is shown on that phone.
//
// The model only reads intent (which mission, outside contact?). Strict JSON,
// one goal at a time; anything else -> null -> the next AI phone or the rules.

import 'dart:async';
import 'dart:io';

import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:path_provider/path_provider.dart';

import '../core/ask.dart';
import '../core/goal_planner.dart';
import '../core/intent_prompt.dart';
import '../core/missions.dart';

class IntentLlm {
  IntentLlm._();
  static final IntentLlm instance = IntentLlm._();

  static const budget = Duration(seconds: aiTrySeconds - 1);

  InferenceModel? _model;
  File? _file;
  bool _busy = false;
  bool _loading = false;
  bool _initialized = false;
  String _backend = '';
  String status = 'off';

  /// Loaded and passed the speed check: offers ai.goal.
  bool goalReady = false;

  /// Test goal time at start-up (ms), for the log.
  int? checkMs;

  bool get available => _file != null;

  Future<File?> _find() async {
    if (!Platform.isAndroid) return null;
    final dir = await getExternalStorageDirectory();
    if (dir == null) return null;
    final models = Directory('${dir.path}/models');
    if (!models.existsSync()) return null;
    for (final f in models.listSync().whereType<File>()) {
      if (f.path.endsWith('.task') || f.path.endsWith('.litertlm')) return f;
    }
    return null;
  }

  ModelType _typeOf(String path) {
    final p = path.toLowerCase();
    if (p.contains('qwen')) return ModelType.qwen;
    if (p.contains('deepseek')) return ModelType.deepSeek;
    return ModelType.gemmaIt;
  }

  /// Start-up: load the model if this phone has the file, then the speed check.
  /// Safe to call repeatedly; does nothing without a file.
  Future<void> start(MissionLibrary lib) async {
    if (!aiGoalOn || _model != null || _loading) return;
    _loading = true;
    try {
      _file ??= await _find();
      final f = _file;
      if (f == null) return; // no model on this phone: say nothing, others may have one
      status = 'loading ${f.uri.pathSegments.last}…';
      if (!_initialized) {
        await FlutterGemma.initialize();
        _initialized = true;
      }
      await FlutterGemma.installModel(modelType: _typeOf(f.path)).fromFile(f.path).install();
      // CPU only. Measured 5 Dec: on the A73 (Adreno) MediaPipe's GPU back end
      // loads Qwen2.5-0.5B, then its first answer emits token -1 and the native
      // detokenizer crashes the whole app (SIGSEGV, can't be caught in Dart); the
      // Oppo's old GPU rejects the OpenCL program outright.
      for (final backend in [PreferredBackend.cpu]) {
        try {
          _model = await FlutterGemma.getActiveModel(maxTokens: 512, preferredBackend: backend)
              .timeout(const Duration(seconds: 60));
          _backend = backend.name;
          break;
        } catch (e) {
          status = '${backend.name} failed, trying CPU…';
        }
      }
      if (_model == null) {
        status = 'failed to load on this phone';
        return;
      }
      // Speed check: one real goal, must be understood within aiCheckSeconds.
      final sw = Stopwatch()..start();
      final it = await parse('search this area for people', lib,
          limit: const Duration(seconds: aiCheckSeconds));
      checkMs = sw.elapsedMilliseconds;
      goalReady = it != null;
      status = goalReady
          ? 'ready: ${f.uri.pathSegments.last} ($_backend), test goal $checkMs ms'
          : 'too slow or unclear on this phone (test goal $checkMs ms): not offered';
      if (!goalReady) {
        final m = _model;
        _model = null;
        if (m != null && !_busy) await m.close(); // free its memory
      }
    } catch (e) {
      status = 'failed to load: $e';
      _model = null;
      goalReady = false;
    } finally {
      _loading = false;
    }
  }

  /// The model's reading of [goal], or null (no model, busy with another goal,
  /// over the time limit, or not valid JSON).
  Future<Intent?> parse(String goal, MissionLibrary lib, {Duration limit = budget}) async {
    final model = _model;
    if (model == null || _busy) return null;
    _busy = true;
    final sw = Stopwatch()..start();
    // The job keeps running after a timeout (generation can't be cancelled);
    // _busy clears only when it really ends, so goals never queue behind it.
    final job = () async {
      final s = await model.createSession(temperature: 0, topK: 1, systemInstruction: intentInstruction(lib));
      try {
        await s.addQueryChunk(Message.text(text: 'Goal: $goal', isUser: true));
        return await s.getResponse();
      } finally {
        await s.close();
      }
    }();
    unawaited(job.then((_) {}, onError: (_) {}).whenComplete(() => _busy = false));
    try {
      final reply = await job.timeout(limit);
      final it = parseModelIntent(reply, lib);
      lastMs = sw.elapsedMilliseconds;
      if (goalReady) {
        status = it == null ? 'answer not valid JSON ($lastMs ms)' : 'ready ($_backend, last goal $lastMs ms)';
      }
      return it;
    } on TimeoutException {
      if (goalReady) status = 'over ${limit.inSeconds} s';
      return null;
    } catch (e) {
      if (goalReady) status = 'error: $e';
      return null;
    }
  }

  /// Time of the last understood goal (ms).
  int? lastMs;
}
