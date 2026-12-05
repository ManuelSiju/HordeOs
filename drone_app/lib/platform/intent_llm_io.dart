// On-device intent model for goal chat (item 9), Android only, via flutter_gemma
// (MediaPipe LLM inference). Off by default (Console switch). The model file is
// not bundled: the owner copies it to the phone once (docs/OWNER_GUIDE.md):
//   adb push <model>.task /sdcard/Android/data/dev.hordeos.hordeos/files/models/
// Gemma 3 1B (licence acceptance needed on Hugging Face) or Qwen2.5-0.5B (Apache-2.0).
//
// The model only reads intent (which mission, outside contact?). Strict JSON,
// 3 s budget per goal, one goal at a time; anything else -> null -> rules.

import 'dart:async';
import 'dart:io';

import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:path_provider/path_provider.dart';

import '../core/goal_planner.dart';
import '../core/intent_prompt.dart';
import '../core/missions.dart';

class IntentLlm {
  IntentLlm._();
  static final IntentLlm instance = IntentLlm._();

  static const budget = Duration(seconds: 3);

  InferenceModel? _model;
  File? _file;
  bool _busy = false;
  bool _loading = false;
  bool _initialized = false;
  String _backend = '';
  String status = 'off';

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

  /// Load the model once (outside the 3 s budget). Safe to call repeatedly.
  Future<void> warmUp({required bool enabled}) async {
    if (!enabled) {
      status = 'off';
      final m = _model;
      _model = null;
      if (m != null && !_busy) await m.close(); // free its memory (~600 MB)
      return;
    }
    if (_model != null || _loading) return;
    _loading = true;
    try {
      _file ??= await _find();
      final f = _file;
      if (f == null) {
        status = 'no model file on this phone';
        return;
      }
      status = 'loading ${f.uri.pathSegments.last}…';
      if (!_initialized) {
        await FlutterGemma.initialize();
        _initialized = true;
      }
      await FlutterGemma.installModel(modelType: _typeOf(f.path)).fromFile(f.path).install();
      // GPU first; old GPUs (Oppo A11k) reject MediaPipe's OpenCL program and the
      // load can hang, so give each back end a time limit and fall back to CPU.
      for (final backend in [PreferredBackend.gpu, PreferredBackend.cpu]) {
        try {
          _model = await FlutterGemma.getActiveModel(maxTokens: 512, preferredBackend: backend)
              .timeout(const Duration(seconds: 60));
          _backend = backend.name;
          break;
        } catch (e) {
          status = '${backend.name} failed, trying CPU…';
        }
      }
      status = _model == null ? 'failed to load on this phone' : 'ready: ${f.uri.pathSegments.last} ($_backend)';
    } catch (e) {
      status = 'failed to load: $e';
      _model = null;
    } finally {
      _loading = false;
    }
  }

  Future<Intent?> parse(String goal, MissionLibrary lib, {required bool enabled}) async {
    if (!enabled) return null;
    final model = _model;
    if (model == null) {
      unawaited(warmUp(enabled: true)); // next goal may use it
      return null;
    }
    if (_busy) return null; // a slow earlier goal still runs: rules now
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
      final reply = await job.timeout(budget);
      final it = parseModelIntent(reply, lib);
      status = it == null
          ? 'answer not valid JSON (${sw.elapsedMilliseconds} ms): rules used'
          : 'ready ($_backend, last goal ${sw.elapsedMilliseconds} ms)';
      return it;
    } on TimeoutException {
      status = 'over ${budget.inSeconds} s: rules used';
      return null;
    } catch (e) {
      status = 'error: $e';
      return null;
    }
  }
}
