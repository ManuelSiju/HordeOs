// Key rotation on revoke (docs/OWNER_GUIDE.md "Security"). Pure Dart (works on the web).
//
// Problem: the horde shares ONE mesh key. To remove a drone we need a new key
// that the removed drone cannot learn, even though it knows the old key and can
// read every LAN message.
//
// Solution: every drone makes an X25519 key pair at start and publishes the
// public half (`kx`) in its signed manifest. On revoke the leader makes a new
// mesh key and, for each remaining drone, wraps it with a key only those two
// can compute:  wrap = HKDF-SHA256(X25519(leader, drone), info) ;
// box = ChaCha20-Poly1305(wrap, new key). The removed drone has neither
// private key, so it cannot open any box.
//
// Limits (README): a member could have swapped `kx` values in flight before the
// revoke (it knew the old key); drones without `kx` (Python, ESP32) can't be
// re-keyed and drop out; per-device keys are roadmap.

import 'dart:convert';

import 'package:cryptography/cryptography.dart';

final _x25519 = X25519();
final _aead = Chacha20.poly1305Aead();
final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

class KeyExchange {
  KeyExchange._(this._pair, this.publicB64);

  final SimpleKeyPair _pair;

  /// This drone's public X25519 key, base64url without padding (43 chars).
  final String publicB64;

  static Future<KeyExchange> create() async {
    final pair = await _x25519.newKeyPair();
    final pub = await pair.extractPublicKey();
    return KeyExchange._(pair, _b64(pub.bytes));
  }

  Future<SecretKey> _wrapKey(String theirB64, String info) async {
    final shared = await _x25519.sharedSecretKey(
      keyPair: _pair,
      remotePublicKey: SimplePublicKey(_unb64(theirB64), type: KeyPairType.x25519),
    );
    return _hkdf.deriveKey(secretKey: shared, info: utf8.encode('hordeos-rekey-v1|$info'));
  }

  /// Leader: seal [newKey] for the drone whose public key is [theirB64].
  /// [info] binds the box to this revoke (old mesh id, recipient id).
  Future<Map<String, String>> wrap(String theirB64, List<int> newKey, String info) async {
    final box = await _aead.encrypt(newKey, secretKey: await _wrapKey(theirB64, info));
    return {'n': _b64(box.nonce), 'c': _b64(box.cipherText), 'm': _b64(box.mac.bytes)};
  }

  /// Follower: open the box the leader ([leaderB64]) made for us. Throws if it
  /// was not made for us or was changed.
  Future<List<int>> unwrap(String leaderB64, Map<String, Object?> box, String info) async {
    final sealed = SecretBox(_unb64('${box['c']}'), nonce: _unb64('${box['n']}'), mac: Mac(_unb64('${box['m']}')));
    return _aead.decrypt(sealed, secretKey: await _wrapKey(leaderB64, info));
  }
}

String _b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
List<int> _unb64(String s) => base64Url.decode(s + '=' * ((4 - s.length % 4) % 4));
