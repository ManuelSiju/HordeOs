// Beacon mission, leader side: fusion of rescuer readings, contact records
// (dedupe by id + seq, store-and-forward age), Gateway SMS marking, SMS text.

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/findings.dart';
import 'package:hordeos/core/sos.dart';
import 'package:hordeos/tools/sms_tool.dart' show smsText;
import 'package:hordeos/tools/sms_view.dart' show maskNumber;

String name(String id) => id.toUpperCase();

Map<String, Object?> contact({int seq = 3, int heldS = 0, String by = 'a73'}) => {
  'id': '89033d59',
  'seq': seq,
  'message': 'Need help',
  'name': 'Oppo',
  'battery': 97,
  'last_moved_s': 40,
  'fix': {'lat_e6': 10344290, 'lon_e6': 76221990, 'accuracy_m': 100, 'age_s': 20},
  'by': by,
  'held_s': heldS,
};

void main() {
  test('closest rescuer = strongest smoothed RSSI; bands, not metres', () {
    final fu = SosFusion();
    fu.apply('a73', {
      'beacons': [
        {'id': '89033d59', 'rssi': -58, 'battery': 97, 'seq': 3, 'age_ms': 0},
      ],
    }, 10);
    fu.apply('j7', {
      'beacons': [
        {'id': '89033d59', 'rssi': -82, 'battery': 97, 'seq': 3, 'age_ms': 0},
      ],
    }, 10);
    final f = fu.fields(fu.tracks['89033d59']!, 11, name);
    expect(f['closest'], 'a73');
    expect(f['signal'], 'near · -58 dBm at A73');
    expect(f['heard_by'], 'A73 near · J7 far');
    expect(f['contact'], false);
    expect(f['delivered'], startsWith('not yet'));
    // Not heard for longer than staleS: nobody hears it right now.
    expect(fu.fields(fu.tracks['89033d59']!, 11 + staleS, name)['heard_by'], 'nobody right now');
  });

  test('contact record: dedupe by (id, seq) across rescuers; location age includes holding time', () {
    final fu = SosFusion();
    var (_, got) = fu.apply('a73', {
      'contacts': [contact(heldS: 30)],
    }, 100);
    expect(got, {'89033d59'});
    // The same record via another rescuer (or resent to the same leader): dropped.
    (_, got) = fu.apply('j7', {
      'contacts': [contact(by: 'j7')],
    }, 101);
    expect(got, isEmpty);
    final f = fu.fields(fu.tracks['89033d59']!, 100, name);
    expect(f['who'], 'Oppo');
    expect(f['reached_by'], 'A73');
    // Fix was 20 s old at contact, the rescuer held it 30 s before this leader got it.
    expect(f['location_age'], '50 s old');
    expect(f['map'], 'https://maps.google.com/?q=10.34429,76.22199');
    expect(f['last_moved'], 'no movement for 70 s'); // 40 s at contact + 30 s held
    expect(movedText(5, 100), 'moving at contact');
    expect(movedText(null, 0), startsWith('unknown'));
    // A newer record (message updated) replaces it.
    (_, got) = fu.apply('j7', {
      'contacts': [contact(seq: 4, by: 'j7')],
    }, 102);
    expect(got, {'89033d59'});
  });

  test('Gateway SMS marks the Finding once per record seq', () {
    final fu = SosFusion();
    fu.apply('a73', {
      'contacts': [contact()],
    }, 0);
    expect(fu.fields(fu.tracks['89033d59']!, 0, name)['delivered'], 'waiting for a Gateway');
    final sms = {
      'sms': [
        {'id': '89033d59', 'seq': 3, 'state': 'sent', 'to': '…210'},
      ],
    };
    // A Gateway that could not send yet says why; the Finding shows it.
    expect(
      fu.applySms('j7p', {
        'sms_wait': [
          {'id': '89033d59', 'reason': 'no SIM ready'},
        ],
      }),
      {'89033d59'},
    );
    expect(fu.fields(fu.tracks['89033d59']!, 0, name)['delivered'], 'not sent yet on J7P: no SIM ready; retrying');
    expect(fu.applySms('j7p', sms), {'89033d59'});
    expect(fu.applySms('j7p', sms), isEmpty); // repeat report: nothing new
    final f = fu.fields(fu.tracks['89033d59']!, 0, name);
    expect(f['sms_seq'], 3);
    expect(f['delivered'], 'SMS sent to …210 by J7P');
    // Unknown SOS (new leader without the track yet): ignored, the Gateway reports again later.
    expect(
      fu.applySms('j7p', {
        'sms': [
          {'id': 'deadbeef', 'seq': 1, 'state': 'sent'},
        ],
      }),
      isEmpty,
    );
  });

  test('SMS text carries who, message, location + age, map link', () {
    final fu = SosFusion();
    fu.apply('a73', {
      'contacts': [contact()],
    }, 0);
    final f = Finding(
      id: 'f-1',
      mission: 'beacon',
      label: 'SOS',
      high: true,
      confidence: 0,
      source: 'a73',
      checkedBy: '',
      clock: '',
      seen: 0,
    )..fields = fu.fields(fu.tracks['89033d59']!, 0, name);
    final text = smsText(f);
    expect(text, contains('SOS (HordeOS) from Oppo'));
    expect(text, contains('"Need help"'));
    expect(text, contains('10.34429, 76.22199 ±100 m (20 s old)'));
    expect(text, contains('https://maps.google.com/?q=10.34429,76.22199'));
    expect(text, contains('Reached by A73'));
    expect(maskNumber('+91 98765 43210'), '…210');
  });

  test('barometer floor: shown only when both phones have one (item 13)', () {
    // ~12 Pa per metre, ~3 m per floor; lower pressure = higher up.
    expect(floorText(null, 100000, 'A73'), isNull);
    expect(floorText(100000, null, 'A73'), isNull);
    expect(floorText(100000, 100010, 'A73'), 'same floor as A73 (barometer)');
    expect(floorText(100000, 100072, 'A73'), 'about 2 floors above A73 (barometer)');
    expect(floorText(100036, 100000, 'A73'), 'about 1 floor below A73 (barometer)');
    expect(floorText(90000, 100000, 'A73'), isNull); // 830 m: a glitch, not a building
    final fu = SosFusion();
    fu.apply('a73', {'contacts': [contact()]}, 100);
    expect(fu.fields(fu.tracks['89033d59']!, 100, name).containsKey('height'), isFalse);
    final fu2 = SosFusion();
    fu2.apply('a73', {'contacts': [{...contact(), 'pa': 100000, 'by_pa': 100072}]}, 100);
    expect(fu2.fields(fu2.tracks['89033d59']!, 100, name)['height'], 'about 2 floors above A73 (barometer)');
  });
}
