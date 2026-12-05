// Seek face codes (pure Dart, unit-tested in test/facecode_test.dart).
//
// MobileFaceNet turns an aligned 112 x 112 face into 128 floats. Signed JSON
// carries no floats (DEVELOPMENT_NOTES.md D2), so a code is the L2-normalised vector
// scaled to ints in -127..127. Two faces are compared by cosine similarity,
// shown as a percentage. A high similarity is a lead for a person to check,
// never an identification.

import 'dart:math' as math;

const int faceCodeLength = 128;
const int faceCodeScale = 127;

/// Floats from the model -> ints -127..127 (unit length before rounding).
List<int> faceCode(List<double> v) {
  var n = 0.0;
  for (final x in v) {
    n += x * x;
  }
  n = math.sqrt(n);
  if (n == 0) return List<int>.filled(v.length, 0);
  return [for (final x in v) (x / n * faceCodeScale).round().clamp(-faceCodeScale, faceCodeScale)];
}

/// True if [o] looks like a face code (list of 128 ints in range).
bool isFaceCode(Object? o) =>
    o is List && o.length == faceCodeLength && o.every((x) => x is int && x.abs() <= faceCodeScale);

/// Cosine similarity of two codes as a percentage, 0..100 (negative -> 0).
int similarity(List<int> a, List<int> b) {
  if (a.length != b.length || a.isEmpty) return 0;
  var dot = 0, na = 0, nb = 0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  if (na == 0 || nb == 0) return 0;
  final c = dot / math.sqrt(na.toDouble() * nb.toDouble());
  return (c * 100).round().clamp(0, 100);
}
