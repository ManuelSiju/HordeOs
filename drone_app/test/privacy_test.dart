import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/ui/overlays/consent_sheet.dart';

void main() {
  test('privacy policy is bundled and renders as plain lines (item 20)', () {
    expect(File('assets/privacy-policy.md').existsSync(), isTrue, reason: 'symlink to docs/privacy-policy.md');
    final md = File('assets/privacy-policy.md').readAsStringSync();
    final lines = policyLines(md).map((w) => ((w as Padding).child as Text).data!).toList();
    expect(lines.first, 'HordeOS privacy policy');
    expect(lines.any((l) => l.startsWith('|') || l.contains('---')), isFalse);
    expect(lines.any((l) => l.contains('Audio never leaves your phone')), isTrue);
  });
}
