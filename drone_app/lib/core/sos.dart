// Beacon mission, leader side (DEVELOPMENT_NOTES.md section 7a): fuse the rescuers' BLE
// readings into ONE Finding per SOS. Pure Dart, leader-local clock only.
//
// - Closest rescuer = highest smoothed RSSI heard in the last [staleS] seconds.
// - Rough zone = an RSSI band per rescuer (near / close / far). We never claim
//   metres: RSSI depends on walls, bodies and the phone model.
// - Contact record (message, name, battery, last fix + its age) arrives once a
//   rescuer reads the SOS phone over GATT. Merge by SOS id, keep the highest seq;
//   the same (id, seq) arriving via several rescuers is counted once.
// - Location age: the SOS phone measured the fix's age at contact time
//   (elapsed-realtime, no wall clock); the leader adds the time since contact.

const int nearDbm = -60;
const int closeDbm = -75;
const double staleS = 15;

String band(int rssi) => rssi >= nearDbm ? 'near' : (rssi >= closeDbm ? 'close' : 'far');

/// SOS phone movement: seconds since it last moved, measured on the SOS phone at
/// contact, plus the time since contact (we only know it has not reported moving).
String movedText(int? lastMovedS, int sinceContactS) {
  if (lastMovedS == null) return 'unknown (older app)';
  if (lastMovedS < 15) return 'moving at contact';
  final s = lastMovedS + sinceContactS;
  return 'no movement for ${s < 90 ? '$s s' : s < 5400 ? '${(s / 60).round()} min' : '${(s / 3600).round()} h'}';
}

String ageText(int s) =>
    s < 90 ? '$s s old' : (s < 5400 ? '${(s / 60).round()} min old' : '${(s / 3600).round()} h old');

/// Floor difference from air pressure (item 13). [sosPa] on the SOS phone and [byPa]
/// on the rescuer that reached it, both read at contact (seconds apart, so weather
/// cancels out). Air near the ground: ~12 Pa per metre; a floor ~3 m. Null (line
/// hidden) unless both phones have a barometer, or if the gap is implausible.
String? floorText(int? sosPa, int? byPa, String byName) {
  if (sosPa == null || byPa == null) return null;
  final metres = (byPa - sosPa) / 12.0; // lower pressure = higher up
  if (metres.abs() > 300) return null; // sensor glitch, not a building
  if (metres.abs() < 2) return 'same floor as $byName (barometer)';
  final n = (metres.abs() / 3).round().clamp(1, 100);
  return 'about $n floor${n == 1 ? '' : 's'} ${metres > 0 ? 'above' : 'below'} $byName (barometer)';
}

class SosTrack {
  SosTrack(this.id, this.firstSeen);
  final String id; // 8 hex, random per SOS
  final double firstSeen;
  final Map<String, (int, double)> heard = {}; // rescuer -> (smoothed rssi, when)
  int battery = 0;
  int seq = 0; // highest advert seq
  Map<String, Object?>? record; // full SOS from a contact
  int recordSeq = -1;
  double contactAt = 0;
  String contactBy = '';
  // Gateway delivery of the contact record (sms.send).
  int smsSeq = -1;
  String smsState = ''; // sent | opened
  String smsBy = '';
  String smsTo = ''; // masked number
  String waitBy = ''; // Gateway that tried and could not send yet
  String waitWhy = ''; // its reason (no SIM ready, no service...)
}

class SosFusion {
  final Map<String, SosTrack> tracks = {};

  void clear() => tracks.clear();

  /// One `ble.scan` task result from [rescuer]. Returns (changed ids, ids with a new contact record).
  (Set<String>, Set<String>) apply(String rescuer, Map<String, Object?> r, double now) {
    final changed = <String>{}, contacted = <String>{};
    for (final b in (r['beacons'] as List? ?? const [])) {
      if (b is! Map) continue;
      final id = '${b['id']}';
      if (id.length != 8) continue;
      final t = tracks.putIfAbsent(id, () => SosTrack(id, now));
      final ageMs = (b['age_ms'] as num?)?.toInt() ?? 0;
      t.heard[rescuer] = ((b['rssi'] as num?)?.toInt() ?? -100, now - ageMs / 1000);
      final seq = (b['seq'] as num?)?.toInt() ?? 0;
      if (seq >= t.seq) {
        t
          ..seq = seq
          ..battery = (b['battery'] as num?)?.toInt() ?? t.battery;
      }
      changed.add(id);
    }
    for (final c in (r['contacts'] as List? ?? const [])) {
      if (c is! Map) continue;
      final id = '${c['id']}';
      final seq = (c['seq'] as num?)?.toInt() ?? 0;
      if (id.length != 8) continue;
      final t = tracks.putIfAbsent(id, () => SosTrack(id, now));
      if (seq <= t.recordSeq) continue; // duplicate via another rescuer / resend
      final heldS = (c['held_s'] as num?)?.toInt() ?? 0; // how long the rescuer kept it (store-and-forward)
      t
        ..record = c.cast<String, Object?>()
        ..recordSeq = seq
        ..contactAt = now - heldS
        ..contactBy = '${c['by'] ?? rescuer}';
      if (c['battery'] is int && seq >= t.seq) t.battery = c['battery'] as int;
      changed.add(id);
      contacted.add(id);
    }
    return (changed, contacted);
  }

  /// One `sms.send` result from a Gateway. Returns the SOS ids newly marked.
  Set<String> applySms(String gateway, Map<String, Object?> r) {
    final out = <String>{};
    for (final e in (r['sms_wait'] as List? ?? const [])) {
      if (e is! Map) continue;
      final t = tracks['${e['id']}'];
      final why = '${e['reason'] ?? ''}';
      if (t == null || t.smsSeq >= 0 || (t.waitBy == gateway && t.waitWhy == why)) continue;
      t
        ..waitBy = gateway
        ..waitWhy = why;
      out.add(t.id);
    }
    for (final e in (r['sms'] as List? ?? const [])) {
      if (e is! Map) continue;
      final t = tracks['${e['id']}'];
      final seq = (e['seq'] as num?)?.toInt() ?? -1;
      if (t == null || seq <= t.smsSeq) continue; // unknown here (resent later) or already marked
      t
        ..smsSeq = seq
        ..smsState = '${e['state']}'
        ..smsBy = gateway
        ..smsTo = '${e['to'] ?? ''}';
      out.add(t.id);
    }
    return out;
  }

  /// Finding fields (DEVELOPMENT_NOTES.md section 9 vocabulary) for one SOS, as display text.
  Map<String, Object?> fields(SosTrack t, double now, String Function(String id) name) {
    final live = [
      for (final e in t.heard.entries)
        if (now - e.value.$2 < staleS) (e.key, e.value.$1),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final closest = live.isEmpty ? null : live.first;
    final rec = t.record;
    final fix = rec?['fix'];
    String place = 'no location from the SOS phone';
    String map = '';
    String locAge = rec == null ? 'unknown until a rescuer reaches it' : 'no fix';
    if (fix is Map && fix['lat_e6'] is int && fix['lon_e6'] is int) {
      final lat = (fix['lat_e6'] as int) / 1e6, lon = (fix['lon_e6'] as int) / 1e6;
      place = '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)} ±${fix['accuracy_m'] ?? '?'} m';
      map = 'https://maps.google.com/?q=${lat.toStringAsFixed(5)},${lon.toStringAsFixed(5)}'; // for the SMS reader
      final age = ((fix['age_s'] as num?)?.toInt() ?? 0) + (now - t.contactAt).round();
      locAge = ageText(age);
    }
    final lastHeard = t.heard.values.fold<double>(0, (a, h) => h.$2 > a ? h.$2 : a);
    return {
      'key': 'sos:${t.id}',
      'sos_id': t.id,
      'seq': t.recordSeq > t.seq ? t.recordSeq : t.seq,
      'contact': rec != null,
      'record_seq': t.recordSeq,
      'who': rec == null
          ? 'Unknown phone (unverified until a rescuer reaches it)'
          : '${(rec['name'] as String?)?.isNotEmpty == true ? rec['name'] : 'No name given'}',
      'message': '${rec?['message'] ?? ''}',
      'battery': '${t.battery} %',
      'signal': closest == null
          ? 'not heard for ${(now - lastHeard).round()} s'
          : '${band(closest.$2)} · ${closest.$2} dBm at ${name(closest.$1)}',
      'closest': closest?.$1 ?? '',
      'heard_by': live.isEmpty ? 'nobody right now' : [for (final h in live) '${name(h.$1)} ${band(h.$2)}'].join(' · '),
      'place': place,
      'location_age': locAge,
      'reached_by': rec == null ? '' : name(t.contactBy),
      if (rec != null && floorText(_int(rec['pa']), _int(rec['by_pa']), name(t.contactBy)) != null)
        'height': floorText(_int(rec['pa']), _int(rec['by_pa']), name(t.contactBy)),
      'last_moved': rec == null
          ? 'unknown until a rescuer reaches it'
          : movedText((rec['last_moved_s'] as num?)?.toInt(), (now - t.contactAt).round()),
      'map': map,
      'sms_seq': t.smsSeq,
      'delivered': t.smsSeq < 0
          ? (rec == null
                ? 'not yet: needs contact first'
                : t.waitBy.isNotEmpty
                ? 'not sent yet on ${name(t.waitBy)}: ${t.waitWhy}; retrying'
                : 'waiting for a Gateway')
          : t.smsState == 'opened'
          ? 'SMS to ${t.smsTo} opened on ${name(t.smsBy)} (owner sends)'
          : 'SMS sent to ${t.smsTo} by ${name(t.smsBy)}',
    };
  }
}

int? _int(Object? v) => v is num ? v.toInt() : null;
