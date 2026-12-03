import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/missions.dart';
import 'package:hordeos/core/secrets.dart';

void main() {
  final seek = Mission.parse(File('../missions/seek.yaml').readAsStringSync());
  final code = List<int>.generate(128, (i) => (i % 21) - 10);

  test('photo stays out of the public inputs', () {
    final s = MissionSecrets();
    final pub = s.start(seek, {'photo': 'BASE64JPEG', 'name': 'Asha'});
    expect(pub, {'photo': true, 'name': 'Asha'});
    expect(s.held['photo'], 'BASE64JPEG');
    expect(s.held['min'], isA<int>());
  });

  test('Brain gets the photo, Eyes wait for the code', () {
    final s = MissionSecrets()..start(seek, {'photo': 'P'});
    expect(s.secretFor('face.embed'), {'photo': 'P'});
    expect(s.holds().keys, ['face.match']);
    expect(s.holds()['face.match'], contains('waiting'));
    expect(s.secretFor('camera.stream'), isNull);
  });

  test('code arrives: photo deleted, Eyes get code + threshold', () {
    final s = MissionSecrets()..start(seek, {'photo': 'P'});
    expect(s.acceptEmbedResult({'code': code, 'faces': 2}), contains('photo deleted'));
    expect(s.held.containsKey('photo'), isFalse);
    expect(s.holds(), isEmpty);
    expect(s.secretFor('face.match')!['code'], code);
    expect(s.secretFor('face.match')!['min'], s.held['min']);
    expect(s.secretFor('face.embed'), isEmpty); // work done, nothing to hand out
  });

  test('no face in the photo: Eyes hold with that reason', () {
    final s = MissionSecrets()..start(seek, {'photo': 'P'});
    s.acceptEmbedResult({'faces': 0});
    expect(s.holds()['face.match'], contains('no face found'));
  });

  test('new leader without photo or code says so', () {
    final s = MissionSecrets();
    expect(s.holds()['face.embed'], contains('start Seek again'));
    expect(s.holds()['face.match'], contains('lost with the old leader'));
  });

  test('a bad code is refused', () {
    final s = MissionSecrets()..start(seek, {'photo': 'P'});
    s.acceptEmbedResult({'code': [1, 2, 3]});
    expect(s.held.containsKey('code'), isFalse);
    expect(s.held['photo'], 'P');
  });

  test('prune and clear wipe everything', () {
    final s = MissionSecrets()..start(seek, {'photo': 'P'});
    s.mine['t-1'] = {'photo': 'P'};
    s.mine['t-2'] = {'code': code};
    s.prune({'t-2'});
    expect(s.mine.keys, ['t-2']);
    s.clear();
    expect(s.mine, isEmpty);
    expect(s.held, isEmpty);
  });
}
