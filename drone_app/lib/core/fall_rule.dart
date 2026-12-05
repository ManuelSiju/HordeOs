// Fall check decision (item 14), pure so it can be unit-tested.
// The motion sensor reports "fall" (free fall + impact + quiet) or "still"
// (no movement for N s). On a charger neither means the owner is hurt: a phone
// set down on its charger can look like a short drop, and phones lie still on
// chargers all day (bug bash: demo phones went into auto-SOS on the table).
// A phone doing horde work (camera on a tripod, Brain) also lies still normally.

/// Why to ask "Are you OK?", or null to stay quiet.
String? okPromptReason(String kind, {required bool charging, required bool working, required int stillAfterS}) {
  if (charging) return null;
  if (kind == 'fall') return 'A fall was detected';
  if (kind == 'still' && !working) return 'No movement for ${stillAfterS ~/ 60} min';
  return null;
}
