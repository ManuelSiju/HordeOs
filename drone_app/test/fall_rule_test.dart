import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/fall_rule.dart';

void main() {
  test('fall check never asks on a charger; still is normal while working', () {
    String? r(String k, {bool c = false, bool w = false}) => okPromptReason(k, charging: c, working: w, stillAfterS: 300);
    expect(r('fall'), 'A fall was detected');
    expect(r('still'), 'No movement for 5 min');
    expect(r('fall', c: true), isNull);
    expect(r('still', c: true), isNull);
    expect(r('still', w: true), isNull);
    expect(r('fall', w: true), 'A fall was detected'); // a worker that falls may be hurt
    expect(r('moving'), isNull);
  });
}
