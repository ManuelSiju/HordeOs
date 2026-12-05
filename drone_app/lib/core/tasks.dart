// Task table (DEVELOPMENT_NOTES.md section 7). The leader owns it; followers see a copy in
// every `state` message, so a new leader resumes from the last broadcast.
//
// Leases: each assigned task has a leader-local deadline (monotonic clock, never
// the wall clock). The assignee renews it with every heartbeat. Expiry moves the
// task back to pending; the next assignment gets a NEW attempt number, so a late
// result from the old attempt is recognised as stale and discarded.

const int defaultLeaseMs = 3000;
const int maxAttempts = 3;
const double toolCooldownS = 15; // a drone whose tool failed waits this long before getting that role again
const double healthyResetS = 20; // running this long without trouble resets retries

class Task {
  Task({
    required this.id,
    required this.mission,
    required this.role,
    required this.tool,
    this.needs = const [],
    Map<String, Object?>? input,
    this.assigned = '',
    this.attempt = 0,
    this.leaseMs = defaultLeaseMs,
    this.status = 'pending',
    this.retries = 0,
    this.reason = '',
  }) : input = input ?? {};

  final String id;
  final String mission;
  final String role; // mission role this task fills (brain, eyes, ...)
  final String tool; // the tool that runs it (vision.detect, camera.stream, ...)
  final List<String> needs; // consent keys the assignee must lend
  Map<String, Object?> input;
  String assigned; // drone id, '' when pending
  int attempt; // bumps on every (re)assignment
  int leaseMs;
  String status; // pending | assigned | running | done | failed
  int retries; // lease expiries / failures so far
  String reason; // human-readable: why it is where it is

  /// Leader-local lease deadline (seconds on the leader's monotonic clock). Not sent.
  double deadline = 0;

  /// Leader-local: when the current attempt was assigned (healthy-run check). Not sent.
  double since = 0;

  /// Leader-local, set when the task was moved off a lost drone: when that drone
  /// was last heard, and who it was. Cleared once the new holder reports results,
  /// which gives the measured migration time. Not sent.
  double? lostAt;
  String movedFrom = '';

  /// Leader-local, predictive handoff only (drain.dart): why the old holder handed
  /// it over ("predicted empty in ~2 min"), and the last time the old holder was
  /// seen still working on it (heartbeat or result). Downtime = first sign of the
  /// new holder working - [lastOutputAt], never below 0. Not sent.
  String predicted = '';
  double lastOutputAt = 0;

  bool get active => status == 'assigned' || status == 'running';

  Map<String, Object?> toJson() => {
        'id': id,
        'mission': mission,
        'role': role,
        'tool': tool,
        'needs': needs,
        'input': input,
        'assigned': assigned,
        'attempt': attempt,
        'lease_ms': leaseMs,
        'status': status,
        'retries': retries,
        'reason': reason,
      };

  static Task fromJson(Map<String, Object?> j) => Task(
        id: '${j['id']}',
        mission: '${j['mission'] ?? ''}',
        role: '${j['role'] ?? ''}',
        tool: '${j['tool'] ?? ''}',
        needs: [for (final n in (j['needs'] as List? ?? const [])) '$n'],
        input: (j['input'] as Map?)?.cast<String, Object?>(),
        assigned: '${j['assigned'] ?? ''}',
        attempt: (j['attempt'] as num?)?.toInt() ?? 0,
        leaseMs: (j['lease_ms'] as num?)?.toInt() ?? defaultLeaseMs,
        status: '${j['status'] ?? 'pending'}',
        retries: (j['retries'] as num?)?.toInt() ?? 0,
        reason: '${j['reason'] ?? ''}',
      );
}

/// What happened to a task in one step, for the event log.
class TaskChange {
  TaskChange(this.task, this.text, {this.level = 'info', this.previous = ''});
  final Task task;
  final String text;
  final String level; // info | warn | alert
  final String previous; // drone that held it before (expiry, cancel)
}

class TaskTable {
  final Map<String, Task> tasks = {};
  int _next = 1;

  /// 'role|droneId' -> leader-local time until which that drone is not given
  /// that role again: its tool just failed there (e.g. a permission dialog is
  /// open, the camera is busy). Stops the fail -> new task -> fail loop.
  final Map<String, double> cooldown = {};

  bool coolingDown(String role, String drone, double now) => (cooldown['$role|$drone'] ?? 0) > now;

  Iterable<Task> get all => tasks.values;
  Task? operator [](String id) => tasks[id];

  Task create({
    required String mission,
    required String role,
    required String tool,
    List<String> needs = const [],
    Map<String, Object?>? input,
    String reason = '',
  }) {
    final t = Task(id: 't-${_next++}', mission: mission, role: role, tool: tool, needs: needs, input: input, reason: reason);
    tasks[t.id] = t;
    return t;
  }

  /// Give [task] to [drone]: new attempt number, fresh lease.
  void assign(Task task, String drone, double now, String reason) {
    task
      ..assigned = drone
      ..attempt += 1
      ..status = 'assigned'
      ..reason = reason
      ..deadline = now + task.leaseMs / 1000
      ..since = now;
  }

  /// Drop a task for good (late results for it are then discarded as stale).
  void remove(Task task) => tasks.remove(task.id);

  /// Back to pending (consent withdrawn, drone left...). The next assign bumps the attempt.
  void unassign(Task task, String reason) {
    task
      ..assigned = ''
      ..status = 'pending'
      ..reason = reason;
  }

  /// A heartbeat or ack from [from] says it is running (id, attempt). Renews the lease
  /// only if that is the current attempt held by that drone.
  bool renew(String id, int attempt, String from, double now, {bool running = true}) {
    final t = tasks[id];
    if (t == null || !t.active || t.assigned != from || t.attempt != attempt) return false;
    t.deadline = now + t.leaseMs / 1000;
    if (running) t.status = 'running';
    // A task that has run fine for a while gets its retry budget back, so a long
    // mission survives more than three drone losses over its lifetime.
    if (t.retries > 0 && now - t.since >= healthyResetS) t.retries = 0;
    return true;
  }

  /// Move active tasks off drones that are gone, without waiting for the lease.
  /// [lost] returns (last heard, why) for a drone that is gone, or null if it is
  /// alive. Counts as a retry, like a lease expiry.
  List<TaskChange> migrateLost(double now, (double, String)? Function(String drone) lost,
      String Function(String id) name) {
    final out = <TaskChange>[];
    for (final t in tasks.values) {
      if (!t.active) continue;
      final gone = lost(t.assigned);
      if (gone == null) continue;
      final who = t.assigned;
      t
        ..retries += 1
        ..lostAt = gone.$1
        ..movedFrom = who;
      if (t.retries >= maxAttempts) {
        t
          ..assigned = ''
          ..status = 'failed'
          ..reason = 'failed after $maxAttempts attempts (last: ${name(who)} ${gone.$2})';
        out.add(TaskChange(t, '${t.id} ${t.tool} failed: ${t.reason}', level: 'alert', previous: who));
      } else {
        unassign(t, 'moved off ${name(who)}: ${gone.$2}');
        out.add(TaskChange(t, '${t.id} ${t.tool}: moving off ${name(who)} (${gone.$2})', level: 'warn', previous: who));
      }
    }
    return out;
  }

  /// The task for a result, or null when the result is stale (old attempt, other drone).
  Task? current(String id, int attempt, String from) {
    final t = tasks[id];
    if (t == null || t.assigned != from || t.attempt != attempt || !t.active) return null;
    return t;
  }

  /// Expire overdue leases. Each expiry counts as a retry; after [maxAttempts]
  /// real failures the task fails (alert, no infinite loop). Attempt ids keep
  /// bumping on every assignment (stale-result check), but consent hand-backs
  /// are not failures.
  List<TaskChange> expire(double now, String Function(String id) name) {
    final out = <TaskChange>[];
    for (final t in tasks.values) {
      if (!t.active || now < t.deadline) continue;
      final who = t.assigned;
      t.retries += 1;
      if (t.retries >= maxAttempts) {
        t
          ..assigned = ''
          ..status = 'failed'
          ..reason = 'failed after $maxAttempts attempts (last: lease expired on ${name(who)})';
        out.add(TaskChange(t, '${t.id} ${t.tool} failed: ${t.reason}', level: 'alert', previous: who));
      } else {
        unassign(t, 'lease expired on ${name(who)} (attempt ${t.attempt})');
        out.add(TaskChange(t, '${t.id} ${t.tool}: lease expired on ${name(who)} after ${t.leaseMs} ms',
            level: 'warn', previous: who));
      }
    }
    return out;
  }

  /// A drone reported it cannot run the task. A tool error counts towards
  /// [maxAttempts]; an owner withdrawing consent ([counts] false) is not a
  /// failure: the task just goes back to pending for someone else.
  void fail(Task t, String reason, {bool counts = true, double? now}) {
    if (!counts) {
      unassign(t, reason);
      return;
    }
    if (now != null && t.assigned.isNotEmpty) cooldown['${t.role}|${t.assigned}'] = now + toolCooldownS;
    t.retries += 1;
    if (t.retries >= maxAttempts) {
      t
        ..assigned = ''
        ..status = 'failed'
        ..reason = reason;
    } else {
      unassign(t, reason);
    }
  }

  void clear() {
    tasks.clear();
    cooldown.clear();
  }

  List<Map<String, Object?>> toJson() => [for (final t in tasks.values) t.toJson()];

  /// Take over a table from the last `state` (new leader). Every active lease gets
  /// a fresh deadline: the assignee has one lease period to show it is still alive.
  void adopt(List<Object?> rows, double now) {
    tasks.clear();
    for (final r in rows) {
      if (r is! Map) continue;
      final t = Task.fromJson(r.cast<String, Object?>());
      t
        ..deadline = now + t.leaseMs / 1000
        ..since = now;
      tasks[t.id] = t;
      final n = int.tryParse(t.id.replaceFirst('t-', '')) ?? 0;
      if (n >= _next) _next = n + 1;
    }
  }
}
