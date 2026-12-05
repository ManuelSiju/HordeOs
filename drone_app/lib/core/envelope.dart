// Seal and open signed envelopes (docs/OWNER_GUIDE.md "Protocol"). Port of envelope.py.
//
// Wire form: canonical JSON of the envelope without "sig", with
// ,"sig":"<64 hex>" inserted before the final '}'. The receiver checks the
// HMAC over the raw text minus that suffix, so it never re-canonicalizes.

import 'dart:convert';

import 'canonical.dart';
import 'crypto.dart';
import 'replay.dart';

const int protocolVersion = 1;
const int maxJsonBytes = 64 * 1024;
const int sigSuffixLen = 74; // ,"sig":" + 64 hex + "}
final RegExp _suffix = RegExp(r',"sig":"([0-9a-f]{64})"\}$');

/// Messages that may carry an older term: they are how a drone learns the term.
const Set<String> termExempt = {'beacon', 'hello'};

/// A message we refuse. reason: size, format, sig, json, version, mesh, replay, term.
class Drop implements Exception {
  Drop(this.reason, [this.detail = '']);
  final String reason;
  final String detail;
  @override
  String toString() => detail.isEmpty ? 'Drop($reason)' : 'Drop($reason: $detail)';
}

String sealEnvelope(List<int> key, String mesh, String sender, int seq, String type, int term,
    Map<String, Object?> body) {
  return sealRaw(key, {
    'v': protocolVersion,
    'mesh': mesh,
    'from': sender,
    'seq': seq,
    'type': type,
    'term': term,
    'body': body,
  });
}

String sealRaw(List<int> key, Map<String, Object?> env) => signCanonical(key, canonical(env));

String signCanonical(List<int> key, String canon) {
  final sig = hmacHex(key, ascii.encode(canon));
  return '${canon.substring(0, canon.length - 1)},"sig":"$sig"}';
}

/// Top-level mesh id of a canonical wire message, without parsing it. Keys are
/// sorted, so "body" comes before "mesh" and only seq, sig, term, type, v follow:
/// the LAST "mesh":" is the envelope's own.
String? wireMesh(String raw) {
  final i = raw.lastIndexOf('"mesh":"');
  if (i < 0) return null;
  final j = raw.indexOf('"', i + 8);
  if (j < 0 || j - (i + 8) > 64) return null;
  return raw.substring(i + 8, j);
}

/// Verify and parse. Returns the envelope map (including "sig") or throws [Drop].
Map<String, dynamic> openEnvelope(List<int> key, String mesh, String raw,
    {ReplayGuard? replay, int? currentTerm}) {
  if (raw.length > maxJsonBytes || utf8.encode(raw).length > maxJsonBytes) {
    throw Drop('size', '${raw.length} chars');
  }
  final match = _suffix.firstMatch(raw);
  if (match == null || raw.length < sigSuffixLen + 2) throw Drop('format', 'missing or malformed sig');
  // Another horde on the same Wi-Fi is not an attack (docs/OWNER_GUIDE.md D14): read the
  // top-level mesh id before the HMAC so the caller can drop it silently.
  final other = wireMesh(raw);
  if (other != null && other != mesh) throw Drop('mesh', 'mesh=$other');
  final signed = '${raw.substring(0, raw.length - sigSuffixLen)}}';
  if (!hmacEqual(hmacHex(key, utf8.encode(signed)), match.group(1)!)) {
    throw Drop('sig', 'HMAC mismatch');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException catch (e) {
    throw Drop('json', e.message);
  }
  if (decoded is! Map<String, dynamic>) throw Drop('json', 'not an object');
  final env = decoded;
  bool isInt(Object? v) => v is int;
  if (!isInt(env['v']) ||
      env['mesh'] is! String ||
      env['from'] is! String ||
      !isInt(env['seq']) ||
      env['type'] is! String ||
      !isInt(env['term']) ||
      env['body'] is! Map<String, dynamic>) {
    throw Drop('json', 'envelope field missing or wrong type');
  }
  if (env['v'] != protocolVersion) throw Drop('version', 'v=${env['v']}');
  if (env['mesh'] != mesh) throw Drop('mesh', 'mesh=${env['mesh']}');
  checkFresh(env, replay: replay, currentTerm: currentTerm);
  return env;
}

/// Steps 7-8 (replay, term). Split out so a drone can first look at env['from'].
void checkFresh(Map<String, dynamic> env, {ReplayGuard? replay, int? currentTerm}) {
  final from = env['from'] as String;
  if (replay != null && !replay.accept(from, env['seq'] as int)) {
    throw Drop('replay', 'seq=${env['seq']} from ${from.length > 8 ? from.substring(0, 8) : from}');
  }
  if (currentTerm != null && !termExempt.contains(env['type']) && (env['term'] as int) < currentTerm) {
    throw Drop('term', 'term ${env['term']} < $currentTerm');
  }
}
