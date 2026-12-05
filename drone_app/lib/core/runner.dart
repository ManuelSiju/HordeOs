// Task runner: the drone side of the task table. Every second (and on every
// task.assign) it compares the tasks the leader gave this drone with the tool
// instances it is running, and starts or stops tools to match.
//
// Tools register a starter per tool name ("camera.stream", "vision.detect").
// The registered names are exactly the `tools` this drone advertises, so the
// leader never assigns a tool that isn't here.

import 'tasks.dart';

/// A running tool. [stop] must release camera/model/sockets.
abstract class ToolInstance {
  Future<void> stop();
}

/// What a tool may do while it runs.
class ToolContext {
  ToolContext({required this.task, required this.report, required this.fail});
  final Task task;

  /// Send a task.result to the leader (small JSON, ≤ 64 KB).
  final void Function(Map<String, Object?> result) report;

  /// Give the task back (tool error, missing permission).
  final void Function(String reason) fail;
}

typedef ToolStarter = Future<ToolInstance> Function(ToolContext ctx);

class TaskRunner {
  TaskRunner({required this.onAck, required this.onResult, required this.onFail, required this.log});

  final void Function(Task t) onAck;
  final void Function(Task t, Map<String, Object?> result) onResult;
  final void Function(Task t, String reason) onFail;
  final void Function(String text, String level) log;

  final Map<String, ToolStarter> tools = {};
  final Map<String, (Task, ToolInstance)> running = {}; // task id -> (task at start, instance)
  final Set<String> _starting = {};

  /// (id, attempt) of every running task, for heartbeats (lease renewal).
  List<List<Object>> runningList() => [for (final e in running.values) [e.$1.id, e.$1.attempt]];

  /// Make the running set equal to [mine] (tasks assigned to this drone).
  Future<void> reconcile(List<Task> mine) async {
    final wanted = {for (final t in mine) t.id: t};
    for (final id in running.keys.toList()) {
      // Two reconciles can overlap (each awaits stop()): the other may have
      // removed this one already (crashed with a null check before).
      final entry = running[id];
      if (entry == null) continue;
      final (task, inst) = entry;
      final w = wanted[id];
      if (w == null || w.attempt != task.attempt) {
        running.remove(id);
        log('Stopped ${task.tool} (${task.id} attempt ${task.attempt})${w == null ? '' : ': new attempt ${w.attempt}'}',
            'info');
        try {
          await inst.stop();
        } catch (_) {}
      }
    }
    for (final t in wanted.values) {
      final key = '${t.id}#${t.attempt}';
      if (running.containsKey(t.id) || _starting.contains(key)) continue;
      final starter = tools[t.tool];
      if (starter == null) {
        onFail(t, '${t.tool} is not available on this drone');
        continue;
      }
      _starting.add(key);
      try {
        final inst = await starter(ToolContext(
          task: t,
          report: (r) => onResult(t, r),
          fail: (reason) => onFail(t, reason),
        ));
        running[t.id] = (t, inst);
        log('Started ${t.tool} (${t.id} attempt ${t.attempt})', 'info');
        onAck(t);
      } catch (e) {
        onFail(t, '${t.tool} failed to start: ${e is StateError ? e.message : e}');
      } finally {
        _starting.remove(key);
      }
    }
  }

  Future<void> stopAll() => reconcile(const []);
}
