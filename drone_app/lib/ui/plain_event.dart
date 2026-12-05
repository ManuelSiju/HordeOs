// Plain-language view of an event-log line for the Events panel: what happened,
// why, and the effect, with an icon and a filter group. The log itself keeps the
// exact technical text (shown on tap and in the CSV export); this only translates.
// Protocol chatter (attempts, terms, leases) is marked technical and hidden by
// default.

import 'package:flutter/widgets.dart' show Color, IconData;
import 'package:shadcn_ui/shadcn_ui.dart' show LucideIcons;

import '../core/events.dart';
import 'theme.dart';

class PlainEvent {
  const PlainEvent(this.icon, this.color, this.title,
      {this.why = '', this.effect = '', this.group = 'devices', this.technical = false});
  final IconData icon;
  final Color color;
  final String title;
  final String why;
  final String effect;
  final String group; // findings | devices | security
  final bool technical;
}

/// Tool -> what a person calls that work.
const Map<String, String> _work = {
  'camera.stream': 'camera (Eyes)',
  'vision.detect': 'person detection (Brain)',
  'face.embed': 'face code (Brain)',
  'face.match': 'face search (Eyes)',
  'ble.scan': 'SOS listening (Finder)',
  'sms.send': 'SOS delivery (Gateway)',
  'mic.keywords': 'listening (Ears)',
};

String work(String tool) => _work[tool] ?? tool;

/// Why a signed message was refused, in words (envelope.dart Drop reasons).
String rejectReason(String code) => switch (code) {
      'sig' || 'format' || 'json' => 'not signed by this horde',
      'replay' => 'old message replayed',
      'term' => 'from an outdated leader',
      'oldkey' => 'signed with the old horde key',
      'mesh' => 'from another horde',
      'size' => 'too big',
      'version' => 'from an older app version',
      _ => code,
    };

/// "drone" -> "phone" in text a person reads.
String humanize(String s) => s
    .replaceAll(RegExp(r'\bdrones\b'), 'phones')
    .replaceAll(RegExp(r'\bdrone\b'), 'phone')
    .replaceAll(RegExp(r'\bDrone\b'), 'Phone')
    .replaceAll(RegExp(r'\bfailover\b'), 'leader change');

PlainEvent plainEvent(HordeEvent e) {
  final t = e.text;
  final warn = e.level == 'warn';
  RegExpMatch? m(String re) => RegExp(re).firstMatch(t);
  RegExpMatch? x;

  switch (e.kind) {
    case 'election':
      if ((x = m(r'^Leader is now (.+?), term \d+: (.*?)(; failover (\d+) ms after last contact)?$')) != null) {
        final ms = x!.group(4);
        // "A73 reports term 221" = learned from the leader itself, not a change of leader.
        final learned = x.group(2)!.contains('reports term');
        final why = learned ? 'already leading when this phone joined' : x.group(2)!;
        return PlainEvent(LucideIcons.crown, HordeColors.leader, '${learned ? 'Leader' : 'Leader changed'}: ${x.group(1)}',
            why: why, effect: ms == null ? '' : 'Recovery time $ms ms');
      }
      if ((x = m(r'^Leader (.+?) lost: (.*)$')) != null) {
        return PlainEvent(LucideIcons.crown, HordeColors.warn, '${x!.group(1)} stopped answering',
            why: x.group(2)!, effect: 'Another phone takes over');
      }
      if ((x = m(r'^Stepping down: (.*)$')) != null) {
        return PlainEvent(LucideIcons.crown, HordeColors.warn, 'Handing leadership over',
            why: x!.group(1)!, effect: 'The next best phone leads');
      }
      return PlainEvent(LucideIcons.crown, HordeColors.leader, humanize(t), technical: true);
    case 'security':
      if ((x = m(r'^Rejected (\w+) message from ([\d.]+): Drop\((\w+)')) != null) {
        return PlainEvent(LucideIcons.shieldX, HordeColors.warn, 'Rejected a message',
            why: '${rejectReason(x!.group(3)!)} (from ${x.group(2)})', effect: 'Ignored: nothing changed', group: 'security');
      }
      return PlainEvent(LucideIcons.shield, e.level == 'alert' ? HordeColors.alert : HordeColors.warn, humanize(t),
          group: 'security');
    case 'finding':
      return PlainEvent(LucideIcons.bell, e.level == 'alert' ? HordeColors.alert : HordeColors.text, humanize(t),
          group: 'findings');
    case 'note':
      if ((x = m(r'^(.+?) to the horde: (.*)$')) != null) {
        return PlainEvent(LucideIcons.messageSquare, HordeColors.text, 'Message from ${x!.group(1)}', why: x.group(2)!);
      }
      return PlainEvent(LucideIcons.messageSquare, HordeColors.text, t);
    case 'mission':
      return PlainEvent(LucideIcons.flag, HordeColors.brain, humanize(t), group: 'findings');
    case 'peer':
      if ((x = m(r'^Discovered (.+?) \(')) != null) {
        return PlainEvent(LucideIcons.smartphone, HordeColors.ok, '${x!.group(1)} joined', why: 'found on the Wi-Fi');
      }
      if ((x = m(r'^(.+?) left: (.*)$')) != null) {
        return PlainEvent(LucideIcons.logOut, HordeColors.subtle, '${x!.group(1)} left',
            why: x.group(2)!.isEmpty ? 'the owner left the horde' : x.group(2)!);
      }
      if ((x = m(r'^Forgot (.+?) \(silent')) != null) {
        return PlainEvent(LucideIcons.wifiOff, HordeColors.subtle, '${x!.group(1)} went offline',
            why: 'not heard for 30 s');
      }
      return PlainEvent(LucideIcons.wifi, warn ? HordeColors.warn : HordeColors.ok, humanize(t),
          technical: t.startsWith('Learned of'));
    case 'task':
      if ((x = m(r'^t-\d+ ([\w.]+) → (.+?) \((.+?)\): (.*)$')) != null) {
        return PlainEvent(LucideIcons.arrowRightLeft, HordeColors.text, '${x!.group(2)} does ${work(x.group(1)!)}',
            why: x.group(4)!);
      }
      if ((x = m(r'^t-\d+ ([\w.]+) pending: (.*)$')) != null) {
        return PlainEvent(LucideIcons.hourglass, HordeColors.warn, 'No phone for ${work(x!.group(1)!)} yet',
            why: x.group(2)!);
      }
      if ((x = m(r'^t-\d+ ([\w.]+) cancelled on (.+?): (.*)$')) != null) {
        return PlainEvent(LucideIcons.circleStop, HordeColors.warn, '${x!.group(2)} stopped ${work(x.group(1)!)}',
            why: x.group(3)!, effect: 'Moves to another phone if one can take it');
      }
      if ((x = m(r'^t-\d+ ([\w.]+) (resumed|restarted) on (.+?): .*?(\d+) ms after (.+?) was last heard')) != null) {
        return PlainEvent(LucideIcons.refreshCw, HordeColors.ok, '${work(x!.group(1)!)} moved to ${x.group(3)}',
            why: '${x.group(5)} stopped', effect: 'Back in ${x.group(4)} ms');
      }
      final tech = RegExp(r'attempt|lease|running on|^Started |^Stopped |Frames link|stale result').hasMatch(t);
      return PlainEvent(LucideIcons.cpu, warn ? HordeColors.warn : HordeColors.subtle, humanize(t), technical: tech);
    case 'role':
      return PlainEvent(LucideIcons.userCog, warn ? HordeColors.warn : HordeColors.text, humanize(t),
          technical: t.contains('(debug)'));
    case 'consent':
      return PlainEvent(LucideIcons.shieldCheck, warn ? HordeColors.warn : HordeColors.text, humanize(t));
    default: // info, tool, device: start-up and measurement details
      return PlainEvent(LucideIcons.info, e.level == 'alert' ? HordeColors.alert : HordeColors.subtle, humanize(t),
          technical: e.level != 'alert');
  }
}
