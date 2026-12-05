// Preflight (item 15): green / red checks before a demo or a real search, shown
// in the Console. Pure: the Drone hands in what it knows. Mission rows reuse the
// goal planner's requirement check (missions/*.yaml `requires`), so the
// preflight and goal chat can never disagree about what a mission needs.

import 'goal_planner.dart';
import 'missions.dart';
import 'scheduler.dart' show DroneInfo;

class CheckRow {
  const CheckRow(this.ok, this.title, this.detail);
  final bool ok;
  final String title;
  final String detail;
}

/// One device as the preflight sees it.
class PreDevice {
  const PreDevice({
    required this.name,
    required this.platform,
    this.battery = 100,
    this.charging = false,
    this.tempDc,
    this.thermal = 'none',
    this.linked,
  });
  final String name;
  final String platform; // android | web | linux | esp32 ...
  final int battery;
  final bool charging;
  final int? tempDc; // battery °C x10
  final String thermal; // Android thermal status
  final bool? linked; // control link to the leader; null = this drone can't tell
}

const _hotDc = 400; // camera work leaves a phone above 40 °C (D21)
const _lowBattery = 30;

List<CheckRow> preflight({
  required List<PreDevice> devices,
  required List<DroneInfo> plan,
  required MissionLibrary lib,
  required String leaderName,
}) {
  final phones = [for (final d in devices) if (d.platform == 'android') d.name];
  final unlinked = [for (final d in devices) if (d.linked == false) d.name];
  final low = [for (final d in devices) if (d.platform == 'android' && !d.charging && d.battery < _lowBattery) '${d.name} ${d.battery} %'];
  final hot = [
    for (final d in devices)
      if ((d.tempDc ?? 0) >= _hotDc || const {'moderate', 'severe', 'critical', 'emergency', 'shutdown'}.contains(d.thermal))
        '${d.name}${d.tempDc == null ? '' : ' ${(d.tempDc! / 10).round()} °C'}',
  ];
  final browsers = [for (final d in devices) if (d.platform == 'web') d.name];
  final rows = <CheckRow>[
    CheckRow(phones.length >= 2, 'Phones in the horde',
        phones.length >= 2 ? '${phones.length}: ${phones.join(', ')}' : 'only ${phones.length}: join at least 2 phones'),
    CheckRow(leaderName.isNotEmpty, 'Leader', leaderName.isNotEmpty ? leaderName : 'no leader yet: wait a few seconds'),
    CheckRow(unlinked.isEmpty, 'Links to the leader',
        unlinked.isEmpty ? 'every phone connected' : 'not connected: ${unlinked.join(', ')} (Wi-Fi off and on)'),
    CheckRow(low.isEmpty, 'Batteries', low.isEmpty ? 'all above $_lowBattery % or charging' : 'low: ${low.join(', ')} (plug in)'),
    CheckRow(hot.isEmpty, 'Temperature', hot.isEmpty ? 'no phone too hot' : 'hot: ${hot.join(', ')} (let it cool)'),
  ];
  for (final m in lib.missions) {
    if (m.hidden) continue;
    // Outside contact (Gateway SMS) is checked only for missions that offer it (Beacon).
    final outside = (m.raw['requires'] as Map?)?['outside_contact'] == true;
    final p = planGoal(m.title, lib, plan, intent: Intent(mission: m.id, outsideContact: outside, source: 'preflight'));
    final ready = p.status == Feasibility.possible;
    final detail = ready
        ? [for (final s in p.steps) '${s.label}: ${s.devices.join(', ')}'].join(' · ')
        : (p.missing.isNotEmpty ? p.missing.join(' · ') : p.summary);
    rows.add(CheckRow(ready, '${m.title} ready', detail));
  }
  rows.add(CheckRow(browsers.isNotEmpty, 'Browser Console (iPhone)',
      browsers.isNotEmpty ? 'connected: ${browsers.join(', ')}' : 'none: open the invite link in Safari'));
  return rows;
}
