// Goal chat planner (item 9): a person types a goal, the horde answers whether it
// can do it with the phones present right now. Deterministic and pure Dart (runs
// on every phone and in the web build; no LLM needed).
//
//   1. Intent: which mission the goal is about (mission `keywords`, rules below)
//      and whether it wants to reach people outside the horde (SMS).
//      An optional on-device LLM may supply the same Intent; it never decides
//      feasibility.
//   2. Feasibility: the mission's `requires` block vs the live capability
//      manifests (tools offered + consent lent, the same test the scheduler uses):
//        POSSIBLE      every need has a phone -> plan with a reason per phone
//        PARTIAL       something is missing -> what works + exactly what is missing
//        OUT_OF_SCOPE  no mission does this (or only a hidden, experimental one)

import 'missions.dart';
import 'scheduler.dart';

enum Feasibility { possible, partial, outOfScope }

class Intent {
  const Intent({this.mission, this.outsideContact = false, this.matched = const [], this.source = 'rules', this.by = ''});
  final String? mission; // mission id, null = nothing matched
  final bool outsideContact;
  final List<String> matched; // goal words that decided it (shown as the reason)
  final String source; // rules | llm
  final String by; // phone whose AI model understood the goal (llm only)
}

class PlanStep {
  const PlanStep(this.role, this.label, this.devices, this.reason);
  final String role;
  final String label; // what the step needs, in words
  final List<String> devices; // phone names
  final String reason;
}

class GoalPlan {
  GoalPlan(this.status, {this.mission, this.intent, this.steps = const [], this.missing = const [], this.notes = const [], required this.summary});
  final Feasibility status;
  final Mission? mission;
  final Intent? intent;
  final List<PlanStep> steps; // what works (assigned)
  final List<String> missing; // exact missing device / capability, one line each
  final List<String> notes; // optional extras not present, inputs asked at Start
  final String summary;

  String get statusWord => switch (status) {
        Feasibility.possible => 'POSSIBLE',
        Feasibility.partial => 'PARTIAL',
        Feasibility.outOfScope => 'OUT_OF_SCOPE',
      };
}

/// Words that mean "reach someone outside the horde".
const _outsideWords = {
  'sms', 'text', 'texts', 'texting', 'notify', 'police', 'ambulance', 'family', 'relatives',
  'outside', 'contact', 'hospital', 'authorities', 'helpline',
};

/// Goals HordeOS clearly does not do, even if a mission keyword appears
/// ("search the web for the weather" is not a Sweep).
const _offTopic = {
  'weather', 'translate', 'music', 'song', 'movie', 'pizza', 'food', 'stock', 'bitcoin', 'email',
  'homework', 'joke', 'recipe', 'game', 'web', 'google', 'youtube', 'fly', 'flight',
};

List<String> _words(String s) =>
    s.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty).toList();

bool _hit(String keyword, String word) => word == keyword || (keyword.length > 3 && word.startsWith(keyword));

/// Rules intent parser: the mission whose keywords match the most goal words
/// (ties: mission priority). Hidden missions are matched too, so the answer can
/// say they are experimental instead of "I don't know".
Intent parseIntent(String goal, MissionLibrary lib) {
  final words = _words(goal);
  final outside = words.any(_outsideWords.contains) || goal.toLowerCase().contains('send it out');
  if (words.any(_offTopic.contains)) return Intent(outsideContact: outside);
  Mission? best;
  var bestHits = <String>[];
  for (final m in lib.missions) {
    final hits = [for (final w in words) if (m.keywords.any((k) => _hit(k, w))) w];
    if (hits.length > bestHits.length) {
      best = m;
      bestHits = hits;
    }
  }
  return Intent(mission: best?.id, outsideContact: outside, matched: bestHits);
}

class _Need {
  _Need(Map raw)
      : role = '${raw['role']}',
        tool = '${raw['tool']}',
        label = '${raw['label'] ?? raw['tool']}',
        hardware = raw['hardware'] as String?,
        many = raw['many'] == true,
        when = raw['when'] as String?,
        id = '${raw['id'] ?? raw['role']}';
  final String id, role, tool, label;
  final String? hardware, when;
  final bool many; // every qualified phone helps (Eyes, Finders), else one phone
}

List<_Need> _list(Object? x) => [for (final r in (x as List? ?? const [])) if (r is Map) _Need(r)];

String _consentName(String c) => switch (c) {
      'sms' => 'Send SMS',
      'internet' => 'Internet',
      _ => '${c[0].toUpperCase()}${c.substring(1)}',
    };

/// Exactly why nobody can fill [n], naming phones and the switch to flip.
String _missingLine(_Need n, List<DroneInfo> devices) {
  final c = consentFor(n.tool);
  final notLent = [for (final d in devices) if (d.tools.contains(n.tool) && c != null && d.consent[c] != true) d.name];
  if (notLent.isNotEmpty) {
    return 'Missing ${n.label}: ${notLent.join(', ')} can, but ${notLent.length == 1 ? 'does' : 'do'} not lend '
        '${_consentName(c!)} (turn it on in the Consent sheet)';
  }
  final busy = [for (final d in devices) if (d.tools.contains(n.tool) && d.whyNot(n.tool) != null) '${d.name} (${d.whyNot(n.tool)})'];
  if (busy.isNotEmpty) return 'Missing ${n.label}: ${busy.join(', ')}';
  return 'Missing ${n.label}: no phone here has ${n.hardware ?? n.tool}; add one to the horde';
}

/// Feasibility of [goal] with the [devices] present now (self + live peers;
/// browsers included, they simply offer no tools).
GoalPlan planGoal(String goal, MissionLibrary lib, List<DroneInfo> devices, {Intent? intent}) {
  final it = intent ?? parseIntent(goal, lib);
  final m = it.mission == null ? null : lib[it.mission!];
  final offer = 'HordeOS can find people with cameras (Sweep), locate phones sending SOS (Beacon) '
      'or find one person by face (Seek).';
  if (m == null) {
    return GoalPlan(Feasibility.outOfScope, intent: it, summary: "That isn't something this horde can do. $offer");
  }
  if (m.hidden) {
    return GoalPlan(Feasibility.outOfScope,
        mission: m, intent: it, summary: '${m.title} (${m.subtitle}) is experimental and not offered yet. $offer');
  }
  final req = (m.raw['requires'] as Map?) ?? const {};
  final needs = _list(req['needs']);
  final extras = _list(req['extras']);
  final steps = <PlanStep>[];
  final missing = <String>[];
  final notes = <String>[];
  final used = <String>{}; // phones holding a one-phone role (Brain, Gateway)

  List<DroneInfo> qualified(String tool) => [for (final d in devices) if (d.whyNot(tool) == null) d];

  for (final n in needs) {
    final q = qualified(n.tool);
    if (q.isEmpty) {
      missing.add(_missingLine(n, devices));
      continue;
    }
    if (n.many) {
      // Prefer phones without a one-phone role; share only if nobody else can.
      final free = q.where((d) => !used.contains(d.id)).toList();
      final pick = free.isEmpty ? q : free;
      steps.add(PlanStep(n.role, n.label, [for (final d in pick) d.name],
          '${_consentName(consentFor(n.tool) ?? n.tool)} lent${free.isEmpty ? ' (shared with another role)' : ''}'));
    } else {
      q.sort((a, b) {
        if (n.role == 'brain') return b.brainScore.compareTo(a.brainScore);
        if (a.charging != b.charging) return a.charging ? -1 : 1;
        return b.battery.compareTo(a.battery);
      });
      final d = q.first;
      used.add(d.id);
      steps.add(PlanStep(n.role, n.label, [d.name],
          n.role == 'brain' ? 'fastest at detection (score ${d.brainScore}), ${d.power}' : '${_consentName(consentFor(n.tool) ?? n.tool)} lent, ${d.power}'));
    }
  }
  var wantedExtraMissing = false;
  for (final x in extras) {
    final wanted = x.when == 'outside_contact' && it.outsideContact;
    if (x.when == 'outside_contact' && !it.outsideContact) continue;
    final q = qualified(x.tool).where((d) => !used.contains(d.id) || x.many).toList();
    if (q.isEmpty) q.addAll(qualified(x.tool));
    if (q.isEmpty) {
      if (wanted) {
        wantedExtraMissing = true;
        missing.add(_missingLine(x, devices));
      } else {
        notes.add('Optional: ${x.label} (none now)');
      }
      continue;
    }
    used.add(q.first.id);
    steps.add(PlanStep(x.role, x.label, [q.first.name], '${_consentName(consentFor(x.tool) ?? x.tool)} lent'));
  }
  if (it.outsideContact && req['outside_contact'] != true) {
    missing.add("Reaching people outside: ${m.title} keeps its findings inside the horde (texting out is built for Beacon SOS only)");
    wantedExtraMissing = true;
  }
  final minDevices = (req['min_devices'] as num?)?.toInt() ?? 1;
  final phones = devices.where((d) => d.tools.isNotEmpty).length;
  if (phones < minDevices) {
    missing.add('Missing phones: ${m.title} needs at least $minDevices, the horde has $phones');
  }
  for (final i in m.inputs.where((i) => i.required)) {
    notes.add('At Start: ${i.label}');
  }
  final status = missing.isEmpty ? Feasibility.possible : Feasibility.partial;
  final why = it.matched.isEmpty ? '' : ' (from "${it.matched.join('", "')}")';
  final summary = status == Feasibility.possible
      ? '${m.title} can do this now$why: ${m.goal}.'
      : steps.isEmpty && !wantedExtraMissing
          ? '${m.title} fits this goal$why, but no phone here can do its work yet.'
          : '${m.title} fits this goal$why. Part of it works now; see what is missing.';
  return GoalPlan(status, mission: m, intent: it, steps: steps, missing: missing, notes: notes, summary: summary);
}
