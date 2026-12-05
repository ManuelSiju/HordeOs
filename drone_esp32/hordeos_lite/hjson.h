// Tiny JSON for the ESP32 lite drone: parse, and write the protocol's canonical
// form (DEVELOPMENT_NOTES.md D2/D3) byte for byte like Python
// json.dumps(sort_keys=True, separators=(',',':'), ensure_ascii=True):
//   - object keys sorted (std::map, ASCII keys), no whitespace;
//   - integers only (D2): a number with '.', 'e' or 'E' is a parse error;
//   - strings: \" \\ \b \f \n \r \t, other control chars and every non-ASCII
//     code point as \uXXXX (lowercase hex, UTF-16 surrogate pairs).
// Portable C++ (the host test in tests/esp32 builds the same file).
#pragma once

#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include <map>
#include <memory>
#include <string>
#include <vector>

namespace hordeos {

struct Value {
  enum Kind { Null, Bool, Int, Str, Arr, Obj } kind = Null;
  bool b = false;
  int64_t i = 0;
  std::string s;
  std::vector<Value> a;
  std::map<std::string, Value> o;

  static Value null() { return Value(); }
  static Value boolean(bool v) { Value x; x.kind = Bool; x.b = v; return x; }
  static Value integer(int64_t v) { Value x; x.kind = Int; x.i = v; return x; }
  static Value str(const std::string& v) { Value x; x.kind = Str; x.s = v; return x; }
  static Value arr() { Value x; x.kind = Arr; return x; }
  static Value obj() { Value x; x.kind = Obj; return x; }

  Value& set(const std::string& k, const Value& v) { kind = Obj; o[k] = v; return *this; }
  Value& push(const Value& v) { kind = Arr; a.push_back(v); return *this; }
  const Value* get(const std::string& k) const {
    if (kind != Obj) return nullptr;
    auto it = o.find(k);
    return it == o.end() ? nullptr : &it->second;
  }
  std::string getStr(const std::string& k, const std::string& def = "") const {
    const Value* v = get(k);
    return v && v->kind == Str ? v->s : def;
  }
  int64_t getInt(const std::string& k, int64_t def = 0) const {
    const Value* v = get(k);
    return v && v->kind == Int ? v->i : def;
  }
};

// ------------------------------------------------------------------ writing
inline void putHex4(std::string& out, uint32_t u) {
  static const char* hex = "0123456789abcdef";
  out += "\\u";
  for (int sh = 12; sh >= 0; sh -= 4) out += hex[(u >> sh) & 15];
}

inline void writeString(std::string& out, const std::string& s) {
  out += '"';
  size_t i = 0;
  while (i < s.size()) {
    uint8_t c = uint8_t(s[i]);
    uint32_t cp;
    int n;
    if (c < 0x80) { cp = c; n = 1; }
    else if ((c >> 5) == 6 && i + 1 < s.size()) { cp = ((c & 31) << 6) | (uint8_t(s[i + 1]) & 63); n = 2; }
    else if ((c >> 4) == 14 && i + 2 < s.size()) {
      cp = ((c & 15) << 12) | ((uint8_t(s[i + 1]) & 63) << 6) | (uint8_t(s[i + 2]) & 63); n = 3;
    } else if ((c >> 3) == 30 && i + 3 < s.size()) {
      cp = ((c & 7) << 18) | ((uint8_t(s[i + 1]) & 63) << 12) | ((uint8_t(s[i + 2]) & 63) << 6) | (uint8_t(s[i + 3]) & 63);
      n = 4;
    } else { cp = 0xfffd; n = 1; }  // broken UTF-8: replacement char
    i += n;
    switch (cp) {
      case '"': out += "\\\""; continue;
      case '\\': out += "\\\\"; continue;
      case '\b': out += "\\b"; continue;
      case '\f': out += "\\f"; continue;
      case '\n': out += "\\n"; continue;
      case '\r': out += "\\r"; continue;
      case '\t': out += "\\t"; continue;
    }
    if (cp < 0x20 || (cp >= 0x7f && cp < 0x10000)) putHex4(out, cp);
    else if (cp >= 0x10000) {
      cp -= 0x10000;
      putHex4(out, 0xd800 + (cp >> 10));
      putHex4(out, 0xdc00 + (cp & 0x3ff));
    } else out += char(cp);  // printable ASCII (0x20..0x7e), as Python
  }
  out += '"';
}

inline void writeCanonical(std::string& out, const Value& v) {
  switch (v.kind) {
    case Value::Null: out += "null"; break;
    case Value::Bool: out += v.b ? "true" : "false"; break;
    case Value::Int: {
      char buf[24];
      snprintf(buf, sizeof(buf), "%lld", (long long)v.i);
      out += buf;
      break;
    }
    case Value::Str: writeString(out, v.s); break;
    case Value::Arr:
      out += '[';
      for (size_t k = 0; k < v.a.size(); k++) {
        if (k) out += ',';
        writeCanonical(out, v.a[k]);
      }
      out += ']';
      break;
    case Value::Obj: {
      out += '{';
      bool first = true;
      for (const auto& e : v.o) {  // std::map: byte order = Python's sort for ASCII keys
        if (!first) out += ',';
        first = false;
        writeString(out, e.first);
        out += ':';
        writeCanonical(out, e.second);
      }
      out += '}';
      break;
    }
  }
}

inline std::string canonical(const Value& v) {
  std::string out;
  writeCanonical(out, v);
  return out;
}

// ------------------------------------------------------------------ parsing
class Parser {
 public:
  explicit Parser(const std::string& s) : s_(s) {}
  bool parse(Value& out) {
    ws();
    if (!value(out, 0)) return false;
    ws();
    return p_ == s_.size();
  }

 private:
  const std::string& s_;
  size_t p_ = 0;
  void ws() { while (p_ < s_.size() && (s_[p_] == ' ' || s_[p_] == '\n' || s_[p_] == '\r' || s_[p_] == '\t')) p_++; }
  bool lit(const char* w) {
    size_t n = strlen(w);
    if (s_.compare(p_, n, w) != 0) return false;
    p_ += n;
    return true;
  }
  static void utf8(std::string& o, uint32_t cp) {
    if (cp < 0x80) o += char(cp);
    else if (cp < 0x800) { o += char(0xc0 | (cp >> 6)); o += char(0x80 | (cp & 63)); }
    else if (cp < 0x10000) { o += char(0xe0 | (cp >> 12)); o += char(0x80 | ((cp >> 6) & 63)); o += char(0x80 | (cp & 63)); }
    else { o += char(0xf0 | (cp >> 18)); o += char(0x80 | ((cp >> 12) & 63)); o += char(0x80 | ((cp >> 6) & 63)); o += char(0x80 | (cp & 63)); }
  }
  bool hex4(uint32_t& u) {
    if (p_ + 4 > s_.size()) return false;
    u = 0;
    for (int k = 0; k < 4; k++) {
      char c = s_[p_++];
      u <<= 4;
      if (c >= '0' && c <= '9') u |= c - '0';
      else if (c >= 'a' && c <= 'f') u |= c - 'a' + 10;
      else if (c >= 'A' && c <= 'F') u |= c - 'A' + 10;
      else return false;
    }
    return true;
  }
  bool string(std::string& o) {
    if (s_[p_] != '"') return false;
    p_++;
    while (p_ < s_.size()) {
      char c = s_[p_++];
      if (c == '"') return true;
      if (uint8_t(c) < 0x20) return false;
      if (c != '\\') { o += c; continue; }
      if (p_ >= s_.size()) return false;
      char e = s_[p_++];
      switch (e) {
        case '"': o += '"'; break;
        case '\\': o += '\\'; break;
        case '/': o += '/'; break;
        case 'b': o += '\b'; break;
        case 'f': o += '\f'; break;
        case 'n': o += '\n'; break;
        case 'r': o += '\r'; break;
        case 't': o += '\t'; break;
        case 'u': {
          uint32_t u;
          if (!hex4(u)) return false;
          if (u >= 0xd800 && u < 0xdc00 && p_ + 6 <= s_.size() && s_[p_] == '\\' && s_[p_ + 1] == 'u') {
            p_ += 2;
            uint32_t lo;
            if (!hex4(lo)) return false;
            u = 0x10000 + ((u - 0xd800) << 10) + (lo - 0xdc00);
          }
          utf8(o, u);
          break;
        }
        default: return false;
      }
    }
    return false;
  }
  bool value(Value& v, int depth) {
    if (depth > 32 || p_ >= s_.size()) return false;
    char c = s_[p_];
    if (c == '{') {
      p_++;
      v = Value::obj();
      ws();
      if (p_ < s_.size() && s_[p_] == '}') { p_++; return true; }
      while (true) {
        ws();
        std::string k;
        if (p_ >= s_.size() || !string(k)) return false;
        for (char ch : k)
          if (uint8_t(ch) >= 0x80) return false;  // D3: object keys are ASCII
        ws();
        if (p_ >= s_.size() || s_[p_++] != ':') return false;
        ws();
        Value x;
        if (!value(x, depth + 1)) return false;
        v.o[k] = x;
        ws();
        if (p_ >= s_.size()) return false;
        if (s_[p_] == ',') { p_++; continue; }
        if (s_[p_] == '}') { p_++; return true; }
        return false;
      }
    }
    if (c == '[') {
      p_++;
      v = Value::arr();
      ws();
      if (p_ < s_.size() && s_[p_] == ']') { p_++; return true; }
      while (true) {
        ws();
        Value x;
        if (!value(x, depth + 1)) return false;
        v.a.push_back(x);
        ws();
        if (p_ >= s_.size()) return false;
        if (s_[p_] == ',') { p_++; continue; }
        if (s_[p_] == ']') { p_++; return true; }
        return false;
      }
    }
    if (c == '"') { v = Value::str(""); return string(v.s); }
    if (lit("true")) { v = Value::boolean(true); return true; }
    if (lit("false")) { v = Value::boolean(false); return true; }
    if (lit("null")) { v = Value::null(); return true; }
    if (c == '-' || (c >= '0' && c <= '9')) {
      bool neg = c == '-';
      if (neg) p_++;
      if (p_ >= s_.size() || s_[p_] < '0' || s_[p_] > '9') return false;
      uint64_t n = 0;
      while (p_ < s_.size() && s_[p_] >= '0' && s_[p_] <= '9') {
        n = n * 10 + uint64_t(s_[p_++] - '0');
        if (n > 9007199254740991ULL) return false;  // D2: fits +-(2^53-1)
      }
      if (p_ < s_.size() && (s_[p_] == '.' || s_[p_] == 'e' || s_[p_] == 'E')) return false;  // D2: no floats
      v = Value::integer(neg ? -int64_t(n) : int64_t(n));
      return true;
    }
    return false;
  }
};

inline bool parse(const std::string& s, Value& out) { return Parser(s).parse(out); }

}  // namespace hordeos
