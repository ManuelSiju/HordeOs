// HordeOS protocol v1 for the ESP32 lite drone: seal / open envelopes and the
// per-sender replay window. Same rules as drone_app/lib/core/envelope.dart and
// drone_py/hordeos_drone/envelope.py (DEVELOPMENT_NOTES.md section 5 + D2-D7):
//   wire = canonical(envelope without sig) with ,"sig":"<64 hex>" before the last }
//   verify = HMAC over the raw bytes with that suffix removed (no re-canonicalising)
//   checks: size -> sig suffix -> HMAC -> JSON -> v -> mesh -> replay -> term
// Portable C++ (host-tested in tests/esp32).
#pragma once

#include <map>
#include <string>

#include "hjson.h"
#include "sha256.h"

namespace hordeos {

static const size_t kMaxJson = 64 * 1024;

inline std::string seal(const uint8_t* key, size_t keyLen, const std::string& mesh, const std::string& from,
                        int64_t seq, const std::string& type, int64_t term, const Value& body) {
  Value env = Value::obj();
  env.set("v", Value::integer(1))
      .set("mesh", Value::str(mesh))
      .set("from", Value::str(from))
      .set("seq", Value::integer(seq))
      .set("type", Value::str(type))
      .set("term", Value::integer(term))
      .set("body", body);
  std::string c = canonical(env);
  std::string sig = hmacHex(key, keyLen, c);
  return c.substr(0, c.size() - 1) + ",\"sig\":\"" + sig + "\"}";
}

/// Per-sender 64-wide sliding window (D5): accept each seq once, drop anything
/// older than the window.
class ReplayGuard {
 public:
  bool accept(const std::string& from, int64_t seq) {
    auto& w = win_[from];
    if (!w.seen) { w.seen = true; w.top = seq; w.mask = 1; return true; }
    if (seq > w.top) {
      int64_t shift = seq - w.top;
      w.mask = shift >= 64 ? 1 : (w.mask << shift) | 1;
      w.top = seq;
      return true;
    }
    int64_t back = w.top - seq;
    if (back >= 64) return false;
    uint64_t bit = uint64_t(1) << back;
    if (w.mask & bit) return false;
    w.mask |= bit;
    return true;
  }
  void forget(const std::string& from) { win_.erase(from); }
  size_t size() const { return win_.size(); }

 private:
  struct Win { bool seen = false; int64_t top = 0; uint64_t mask = 0; };
  std::map<std::string, Win> win_;
};

/// Why a message was dropped ("" = accepted).
struct Opened {
  std::string drop;
  Value env;
};

/// Verify and parse one wire message. Replay and term are checked by the caller
/// (it knows the current term and owns the ReplayGuard).
inline Opened openWire(const uint8_t* key, size_t keyLen, const std::string& mesh, const std::string& raw) {
  Opened r;
  if (raw.size() > kMaxJson) { r.drop = "size"; return r; }
  // ...,"sig":"<64 hex>"}  = 8 + 64 + 2 characters at the end
  const size_t tail = 8 + 64 + 2;
  if (raw.size() < tail + 2 || raw.compare(raw.size() - tail, 8, ",\"sig\":\"") != 0 ||
      raw.compare(raw.size() - 2, 2, "\"}") != 0) {
    r.drop = "format";
    return r;
  }
  std::string sig = raw.substr(raw.size() - 66, 64);
  std::string signedPart = raw.substr(0, raw.size() - tail) + "}";
  if (!sameHex(hmacHex(key, keyLen, signedPart), sig)) { r.drop = "sig"; return r; }
  if (!parse(signedPart, r.env) || r.env.kind != Value::Obj) { r.drop = "json"; return r; }
  if (r.env.getInt("v") != 1) { r.drop = "version"; return r; }
  if (r.env.getStr("mesh") != mesh) { r.drop = "mesh"; return r; }
  return r;
}

/// mesh id = first 8 hex characters of SHA-256(key), as in crypto.dart / crypto.py.
inline std::string meshId(const uint8_t* key, size_t keyLen) {
  Sha256 s;
  s.update(key, keyLen);
  uint8_t d[32];
  s.finish(d);
  static const char* hex = "0123456789abcdef";
  std::string r;
  for (int i = 0; i < 4; i++) {
    r += hex[d[i] >> 4];
    r += hex[d[i] & 15];
  }
  return r;
}

}  // namespace hordeos
