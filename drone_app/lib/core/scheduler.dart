// Mission-pack scheduler (the default planner; no LLM). Runs on the leader
// every tick. Pure: reads the mission, the drones' manifests and the task table,
// and changes only the table. Every decision carries a human-readable reason.
//
// Rules (docs/OWNER_GUIDE.md "Election, scores and roles" and "Tasks"):
// - A role's first tool is its anchor: a drone qualifies for the role when its
//   manifest offers that tool AND its owner lends the consent the tool needs.
// - Singular roles (brain, gateway): one task, given to the best qualified drone
//   (brain: highest brain score). Sticky: it stays until its lease expires or the
//   drone stops qualifying (no flapping).
// - Multi roles (eyes, ears, sentinel, default): one task per qualified drone. A
//   drone that holds a singular role is skipped while another qualified drone
//   exists, except for `default` ("every other drone", e.g. Beacon rescuers: the
//   Gateway phone scans too).
// - Required roles with no qualified drone keep a pending task with the reason.
//   `optional: true` roles get tasks only when someone qualifies.

import 'missions.dart';
import 'tasks.dart';

const singularRoles = {'brain', 'gateway'};
const multiRoles = {'eyes', 'ears', 'sentinel', 'default'};

/// Consent key a tool needs (null = none).
String? consentFor(String tool) {
  if (tool == 'camera.stream' || tool == 'face.match') return 'camera'; // face.match: own camera, frames stay here
  if (tool.startsWith('vision.') || tool.startsWith('pose.') || tool.startsWith('face.')) return 'compute';
  if (tool.startsWith('mic.')) return 'mic';
  if (tool.startsWith('gps.')) return 'location';
  if (tool.startsWith('uplink.')) return 'internet';
  if (tool.startsWith('sms.')) return 'sms';
  if (tool.startsWith('ble.')) return 'bluetooth';
  return null;
}

/// What the scheduler needs to know about one live drone.
class DroneInfo {
  DroneInfo({
    required this.id,
    required this.name,
    required this.tools,
    required this.consent,
    this.brainScore = 0,
    this.charging = false,
    this.battery = 100,
    this.relay = false,
    this.drainWhy,
    this.hotCameraC,
  });
  final String id;
  final String name;
  final Set<String> tools;
  final Map<String, Object?> consent;
  final int brainScore;
  final bool charging;
  final int battery;
  final bool relay; // low battery: Relay, no tool work (leader decides, Drone.relays)
  final String? drainWhy; // predicted to fail soon (drain.dart): why, e.g. "predicted empty in ~2 min"
  /// Battery °C when this phone is too hot for camera work and a cooler phone lends
  /// its camera (Drone._droneInfos decides, with hysteresis); null otherwise.
  final int? hotCameraC;

  /// Why this drone can't take [tool], or null if it can.
  String? whyNot(String tool) {
    if (relay) return drainWhy ?? 'battery $battery % (Relay)';
    if (!tools.contains(tool)) return 'no $tool';
    final c = consentFor(tool);
    if (c != null && consent[c] != true) return '$c not lent';
    if (hotCameraC != null && c == 'camera') return 'hot ($hotCameraC °C): camera work goes to a cooler phone';
    return null;
  }

  String get power => charging ? 'charging' : 'battery $battery %';
}

class Scheduler {
  /// One planning step. Returns the changes for the event log.
  static List<TaskChange> step({
    required Mission mission,
    required TaskTable table,
    required List<DroneInfo> drones,
    required double now,
    Map<String, String> holds = const {}, // tool -> why it can't be given out yet (private input missing)
  }) {
    final out = <TaskChange>[];
    final byId = {for (final d in drones) d.id: d};
    final mine = table.all.where((t) => t.mission == mission.id).toList();

    // 1. Assigned tasks whose drone no longer qualifies (consent withdrawn, tool gone):
    //    cancel now, don't wait for the lease (privacy: stop using what isn't lent).
    for (final t in mine.where((t) => t.active)) {
      final d = byId[t.assigned];
      if (d == null) continue; // gone or silent: the lease decides
      final why = d.whyNot(t.tool);
      if (why != null) {
        final prev = t.assigned;
        table.unassign(t, 'cancelled on ${d.name}: $why');
        out.add(TaskChange(t, '${t.id} ${t.tool} cancelled on ${d.name}: $why', level: 'warn', previous: prev));
      }
    }

    final roles = mission.roles;
    final singularHolders = <String>{
      for (final t in mine)
        if (t.active && singularRoles.contains(t.role) && roles[t.role]?.exclusive != false) t.assigned,
    };

    // 2. Singular roles.
    for (final entry in roles.entries) {
      final role = entry.key;
      if (!singularRoles.contains(role) || entry.value.tools.isEmpty) continue;
      final tool = entry.value.tools.first;
      final qualified = holds.containsKey(tool)
          ? <DroneInfo>[]
          : drones.where((d) => d.whyNot(tool) == null && !table.coolingDown(role, d.id, now)).toList();
      var task = mine.where((t) => t.role == role && t.status != 'failed').firstOrNull;
      if (task == null) {
        if (qualified.isEmpty && entry.value.optional) continue;
        task = table.create(mission: mission.id, role: role, tool: tool, needs: [?consentFor(tool)]);
        mine.add(task);
        out.add(TaskChange(task, '${task.id} $tool created for role ${_roleName(mission, role)}'));
      }
      if (task.active) continue;
      if (qualified.isEmpty) {
        var why = holds[tool] ?? _nobody(tool, drones, table, role, now);
        // Keep "why it left" visible (lease expired / moved off X), add what it waits for.
        final left = RegExp(r'^(lease expired|moved off|cancelled)[^;]*').stringMatch(task.reason);
        if (left != null) why = '$left; $why';
        if (task.reason != why) {
          task.reason = why;
          out.add(TaskChange(task, '${task.id} $tool pending: $why', level: 'warn'));
        }
        continue;
      }
      qualified.sort((a, b) => b.brainScore != a.brainScore ? b.brainScore - a.brainScore : a.id.compareTo(b.id));
      final pick = qualified.first;
      var reason = role == 'brain'
          ? 'best brain score ${pick.brainScore} of ${qualified.length} lending compute, ${pick.power}'
          : '$tool offered and ${consentFor(tool) ?? 'nothing'} lent';
      // Migration: say where it came from ("moved from A73: silent 3.1 s; best ...").
      if (task.reason.startsWith('moved off ')) reason = 'moved from ${task.reason.substring(10)}; $reason';
      table.assign(task, pick.id, now, reason);
      if (entry.value.exclusive) singularHolders.add(pick.id);
      out.add(TaskChange(task, '${task.id} $tool → ${pick.name} (${_roleName(mission, role)}): $reason'));
    }

    // 3. Multi roles: one task per qualified drone.
    final brainTask = mine.where((t) => t.role == 'brain' && t.status != 'failed').firstOrNull;
    for (final entry in roles.entries) {
      final role = entry.key;
      if (!multiRoles.contains(role) || entry.value.tools.isEmpty) continue;
      final tool = entry.value.tools.first;
      var qualified = holds.containsKey(tool)
          ? <DroneInfo>[]
          : drones.where((d) => d.whyNot(tool) == null && !table.coolingDown(role, d.id, now)).toList();
      final free = qualified.where((d) => !singularHolders.contains(d.id)).toList();
      if (free.isNotEmpty && role != 'default') qualified = free;
      final roleTasks = mine.where((t) => t.role == role && t.status != 'failed').toList();
      final holding = {for (final t in roleTasks.where((t) => t.active)) t.assigned};
      for (final d in qualified..sort((a, b) => a.id.compareTo(b.id))) {
        if (holding.contains(d.id)) continue;
        var task = roleTasks.where((t) => !t.active).firstOrNull;
        if (task == null) {
          task = table.create(
            mission: mission.id,
            role: role,
            tool: tool,
            needs: [?consentFor(tool)],
            input: {if (brainTask != null && tool == 'camera.stream') 'to': brainTask.id},
          );
          roleTasks.add(task);
          mine.add(task);
        }
        final reason = '${consentFor(tool) ?? tool} lent${brainTask != null && tool == 'camera.stream' ? ', frames go to the Brain' : ''}';
        table.assign(task, d.id, now, reason);
        holding.add(d.id);
        out.add(TaskChange(task, '${task.id} $tool → ${d.name} (${_roleName(mission, role)}): $reason'));
      }
      // One task per phone: a phone that left does not need its own task waiting.
      // Keep at most one pending (with its reason) and only while nobody holds the role.
      final spare = roleTasks.where((t) => t.status == 'pending').toList();
      for (final t in spare.skip(holding.isEmpty && !entry.value.optional ? 1 : 0)) {
        table.remove(t);
        roleTasks.remove(t);
        mine.remove(t);
        out.add(TaskChange(t, '${t.id} $tool closed: ${_roleName(mission, role)} runs on every phone that can, '
            'no spare task needed'));
      }
      if (roleTasks.isEmpty && !entry.value.optional) {
        final task = table.create(mission: mission.id, role: role, tool: tool, needs: [?consentFor(tool)]);
        mine.add(task);
        task.reason = holds[tool] ?? _nobody(tool, drones, table, role, now);
        out.add(TaskChange(task, '${task.id} $tool pending: ${task.reason}', level: 'warn'));
      }
      for (final t in roleTasks.where((t) => t.status == 'pending')) {
        final why = qualified.isEmpty ? holds[tool] ?? _nobody(tool, drones, table, role, now) : 'waiting for another drone with ${consentFor(tool) ?? tool} lent';
        if (t.reason.startsWith('lease expired') || t.reason.startsWith('cancelled') || t.reason.startsWith('moved off')) {
          // keep the "why it left" reason visible, add what it waits for
          if (!t.reason.contains('; ')) t.reason = '${t.reason}; $why';
        } else if (t.reason != why) {
          t.reason = why;
        }
      }
    }
    return out;
  }

  /// Role per drone from the active tasks: drone id -> (role, reason).
  static Map<String, (String, String)> roles(TaskTable table, String missionId, {Set<String> shared = const {}}) {
    final out = <String, (String, String)>{};
    for (final t in table.all) {
      if (t.mission != missionId || !t.active) continue;
      final prev = out[t.assigned];
      // A singular role (Brain) outranks a multi role on the RoleCard, unless it is
      // shared (`exclusive: false`): then the camera role shows (its live surface is useful).
      final outranks = singularRoles.contains(t.role) && !shared.contains(t.role);
      final prevShared = prev != null && shared.contains(prev.$1);
      if (prev == null || outranks || prevShared) out[t.assigned] = (t.role, t.reason);
    }
    return out;
  }

  static String _nobody(String tool, List<DroneInfo> drones, TaskTable table, String role, double now) {
    final c = consentFor(tool);
    final cooling = drones.where((d) => d.whyNot(tool) == null && table.coolingDown(role, d.id, now)).toList();
    if (cooling.isNotEmpty) return '$tool failed on ${cooling.map((d) => d.name).join(', ')}; retrying in ${toolCooldownS.round()} s';
    final offering = drones.where((d) => d.tools.contains(tool)).toList();
    if (offering.isEmpty) return 'no drone offers $tool';
    return offering.length == 1
        ? '1 drone offers $tool but does not lend ${c ?? 'it'}'
        : '${offering.length} drones offer $tool, none lends ${c ?? 'it'}';
  }

  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// The name people see (Beacon's `default` role is "Finder"), not the YAML key.
  static String _roleName(Mission m, String role) => m.roles[role]?.label ?? _cap(role);
}
