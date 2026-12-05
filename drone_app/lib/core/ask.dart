// Remote AI goal understanding (D25). A phone whose on-device model loaded and
// passed a speed check (test goal < 8 s) offers the tool "ai.goal". The goal bar
// on a phone without it sends the goal to the best ai.goal phone, through the
// leader, as signed messages:
//   asker --ask--> leader --ask--> AI phone --ask.reply--> leader --ask.reply--> asker
// The leader picks by brain score (the reason is shown), gives each AI phone 10 s,
// and moves on to the next one if it is slow or leaves; with none left the asker
// plans with the built-in rules. The model only returns the intent (which mission,
// outside contact?); the plan is always the deterministic feasibility planner.

/// Build switch, OFF by default (experimental): `--dart-define=AI_GOAL=true` turns it on.
/// Measured 5 Dec, Qwen2.5-0.5B on the A73 (CPU): Oppo -> A73 median 2992 ms, max
/// 3494 ms, but only 8 of 16 goals read right (it picks Seek for most), so the
/// built-in rules stay the planner's reader until a better small model fits.
const aiGoalOn = bool.fromEnvironment('AI_GOAL', defaultValue: false);

const aiGoalTool = 'ai.goal';

/// Longest goal sent to another phone.
const askMaxChars = 300;

/// Per AI phone; the leader then tries the next one.
const aiTrySeconds = 10;

/// A phone passes the speed check if the test goal is understood within this.
const aiCheckSeconds = 8;

/// Shown once, under the plan, when the horde has no AI phone at all.
const aiNoneText = 'No phone in this horde can run the AI model yet. Planned with built-in rules.';

/// Shown when AI phones exist but none answered in time (slow, busy or gone).
const aiFailText = "The AI model couldn't read this goal in time. Planned with built-in rules.";

class AiGoalReply {
  const AiGoalReply({this.mission, this.outside = false, this.by = '', this.error = ''});
  const AiGoalReply.failed(this.error)
      : mission = null,
        outside = false,
        by = '';
  final String? mission; // 'none' = the model says no mission fits
  final bool outside;
  final String by; // display name of the phone whose model understood the goal
  final String error; // 'none' (no AI phone) or 'failed'; empty when understood
  bool get ok => error.isEmpty && mission != null;
}

/// A phone that might understand a goal: `ai` = offers ai.goal, `linked` = the
/// leader can reach it now.
typedef AskCandidate = ({String id, String name, bool ai, bool linked, int brainScore});

/// The best AI phone not yet [tried]: highest brain score, then the lower id so
/// every run picks the same. Null when none is left.
AskCandidate? pickAnswerer(Iterable<AskCandidate> candidates, {Set<String> tried = const {}}) {
  final ok = [for (final c in candidates) if (c.ai && c.linked && !tried.contains(c.id)) c]
    ..sort((a, b) => a.brainScore != b.brainScore ? b.brainScore.compareTo(a.brainScore) : a.id.compareTo(b.id));
  return ok.isEmpty ? null : ok.first;
}
