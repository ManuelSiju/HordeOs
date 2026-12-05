// Mesh key, mesh id, HMAC and the join string. Pure Dart: works on the web too.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const int keyBytes = 32; // 256-bit shared mesh key

Uint8List newKey() {
  final rng = Random.secure();
  return Uint8List.fromList(List.generate(keyBytes, (_) => rng.nextInt(256)));
}

/// First 8 hex chars of SHA-256(key). Public; identifies the horde.
String meshId(List<int> key) => sha256.convert(key).toString().substring(0, 8);

String hmacHex(List<int> key, List<int> data) => Hmac(sha256, key).convert(data).toString();

/// Constant-time comparison of two hex strings.
bool hmacEqual(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

String _b64url(List<int> data) => base64Url.encode(data).replaceAll('=', '');

Uint8List _unb64url(String text) => base64Url.decode(text + '=' * ((4 - text.length % 4) % 4));

/// `hordeos://join?m=<mesh id>&k=<base64url key>&p=ip:port,ip:port[&w=<ssid>&wp=<password>]`
/// `w`/`wp`: the horde's own Wi-Fi (a phone hosting a LocalOnlyHotspot, item 10).
String makeJoinString(List<int> key, List<String> peers, {String? wifiSsid, String? wifiPass}) {
  var out = 'hordeos://join?m=${meshId(key)}&k=${_b64url(key)}';
  if (peers.isNotEmpty) out += '&p=${peers.join(',')}';
  if (wifiSsid != null && wifiSsid.isNotEmpty) {
    out += '&w=${Uri.encodeQueryComponent(wifiSsid)}&wp=${Uri.encodeQueryComponent(wifiPass ?? '')}';
  }
  return out;
}

class JoinInfo {
  JoinInfo(this.key, this.peers, {this.wifiSsid, this.wifiPass});
  final Uint8List key;
  final List<String> peers;
  final String? wifiSsid; // join this Wi-Fi first (horde-hosted hotspot)
  final String? wifiPass;
}

/// Throws FormatException if malformed or the mesh id doesn't match the key.
JoinInfo parseJoinString(String text) {
  // The invite QR may hold a link to the web app with the code after '#':
  // http://<phone>:7700/app/#hordeos://join?... -> take the hordeos:// part.
  if (!text.contains('hordeos://') && text.contains('%')) text = Uri.decodeComponent(text);
  final at = text.indexOf('hordeos://');
  if (at > 0) text = text.substring(at);
  final uri = Uri.tryParse(text.trim());
  if (uri == null || uri.scheme != 'hordeos' || uri.host != 'join') {
    throw const FormatException('not a hordeos://join string');
  }
  final q = uri.queryParameters;
  final Uint8List key;
  try {
    key = _unb64url(q['k'] ?? '');
  } on FormatException {
    throw const FormatException('join string has no valid key');
  }
  if (key.length != keyBytes) throw const FormatException('mesh key must be 32 bytes');
  if ((q['m'] ?? meshId(key)) != meshId(key)) {
    throw const FormatException('mesh id does not match key (typo?)');
  }
  final peers = (q['p'] ?? '').split(',').where((p) => p.isNotEmpty).toList();
  final w = q['w'];
  return JoinInfo(key, peers, wifiSsid: (w == null || w.isEmpty) ? null : w, wifiPass: q['wp']);
}
