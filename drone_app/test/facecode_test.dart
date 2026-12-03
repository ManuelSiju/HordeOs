import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/facecode.dart';

void main() {
  final rng = math.Random(7);
  List<double> randomVec() => [for (var i = 0; i < faceCodeLength; i++) rng.nextDouble() * 2 - 1];

  test('codes are ints in range and pass isFaceCode', () {
    final c = faceCode(randomVec().map((x) => x * 37).toList());
    expect(c.length, faceCodeLength);
    expect(isFaceCode(c), isTrue);
    expect(c.map((x) => x.abs()).reduce(math.max), lessThanOrEqualTo(faceCodeScale));
  });

  test('same vector at any scale -> 100 %', () {
    final v = randomVec();
    expect(similarity(faceCode(v), faceCode([for (final x in v) x * 0.01])), 100);
  });

  test('opposite -> 0 %, unrelated -> low', () {
    final v = randomVec();
    expect(similarity(faceCode(v), faceCode([for (final x in v) -x])), 0);
    expect(similarity(faceCode(v), faceCode(randomVec())), lessThan(30));
  });

  test('a slightly changed face stays close', () {
    final v = randomVec();
    final w = [for (final x in v) x + (rng.nextDouble() - 0.5) * 0.2];
    expect(similarity(faceCode(v), faceCode(w)), greaterThan(95));
  });

  test('isFaceCode rejects wrong shapes', () {
    expect(isFaceCode([1, 2, 3]), isFalse);
    expect(isFaceCode(List<int>.filled(128, 200)), isFalse);
    expect(isFaceCode(List<double>.filled(128, 0.5)), isFalse);
    expect(isFaceCode(null), isFalse);
  });
}
