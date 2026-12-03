// Revoke key rotation (lib/core/rekey.dart): only the intended drone opens its box.

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/crypto.dart';
import 'package:hordeos/core/rekey.dart';

void main() {
  test('leader wraps the new key; the recipient opens it, the removed drone cannot', () async {
    final leader = await KeyExchange.create();
    final follower = await KeyExchange.create();
    final removed = await KeyExchange.create();
    final newK = newKey();
    const info = '90430a45|follower-id';

    final box = await leader.wrap(follower.publicB64, newK, info);
    expect(await follower.unwrap(leader.publicB64, box, info), newK);

    // The removed drone knows the old key and sees the message, but not the X25519 secret.
    await expectLater(removed.unwrap(leader.publicB64, box, info), throwsA(anything));
    // A box is bound to its recipient and revoke (info): replaying it elsewhere fails.
    await expectLater(follower.unwrap(leader.publicB64, box, '90430a45|other-id'), throwsA(anything));
    // Tampered ciphertext is rejected (Poly1305 MAC).
    final bad = Map<String, String>.of(box)..['c'] = box['c']!.replaceRange(0, 1, box['c']![0] == 'A' ? 'B' : 'A');
    await expectLater(follower.unwrap(leader.publicB64, bad, info), throwsA(anything));
    expect(leader.publicB64.length, 43);
  });
}
