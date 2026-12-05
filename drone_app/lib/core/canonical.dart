// Canonical JSON: the exact bytes that get signed (docs/OWNER_GUIDE.md "Protocol").
//
// Must match Python's
//   json.dumps(obj, sort_keys=True, separators=(',', ':'), ensure_ascii=True)
// byte for byte. Floats are refused (Dart on the web prints 1.0 as "1",
// Python prints "1.0"), as are non-ASCII keys and ints beyond +/-(2^53-1).

const int maxSafeInt = 9007199254740991; // 2^53 - 1

class CanonicalError implements Exception {
  CanonicalError(this.message);
  final String message;
  @override
  String toString() => 'CanonicalError: $message';
}

/// Returns the canonical JSON text (always pure ASCII).
String canonical(Object? value) {
  final out = StringBuffer();
  _write(out, value, r'$');
  return out.toString();
}

void _write(StringBuffer out, Object? value, String path) {
  if (value == null) {
    out.write('null');
  } else if (value is bool) {
    out.write(value ? 'true' : 'false');
  } else if (value is int) {
    // On the web an integral double like 3.0 *is* an int; that is fine.
    if (value > maxSafeInt || value < -maxSafeInt) {
      throw CanonicalError('$path: integer outside +/-2^53');
    }
    out.write(value.toString());
  } else if (value is double) {
    throw CanonicalError('$path: floats are not allowed (use integers)');
  } else if (value is String) {
    _writeString(out, value);
  } else if (value is List) {
    out.write('[');
    for (var i = 0; i < value.length; i++) {
      if (i > 0) out.write(',');
      _write(out, value[i], '$path[$i]');
    }
    out.write(']');
  } else if (value is Map) {
    final keys = <String>[];
    for (final key in value.keys) {
      if (key is! String) throw CanonicalError('$path: object key $key is not a string');
      if (key.codeUnits.any((c) => c > 0x7f)) {
        throw CanonicalError('$path: object key "$key" is not ASCII');
      }
      keys.add(key);
    }
    keys.sort(); // ASCII only, so code-unit order == Python's code-point order
    out.write('{');
    for (var i = 0; i < keys.length; i++) {
      if (i > 0) out.write(',');
      _writeString(out, keys[i]);
      out.write(':');
      _write(out, value[keys[i]], '$path.${keys[i]}');
    }
    out.write('}');
  } else {
    throw CanonicalError('$path: unsupported type ${value.runtimeType}');
  }
}

// Escaping exactly like Python's ensure_ascii=True. Dart strings are UTF-16,
// so emoji are already surrogate pairs, the same as Python emits.
void _writeString(StringBuffer out, String s) {
  out.write('"');
  for (final c in s.codeUnits) {
    switch (c) {
      case 0x22:
        out.write(r'\"');
      case 0x5c:
        out.write(r'\\');
      case 0x0a:
        out.write(r'\n');
      case 0x0d:
        out.write(r'\r');
      case 0x09:
        out.write(r'\t');
      case 0x08:
        out.write(r'\b');
      case 0x0c:
        out.write(r'\f');
      default:
        if (c < 0x20 || c > 0x7e) {
          out.write(r'\u');
          out.write(c.toRadixString(16).padLeft(4, '0'));
        } else {
          out.writeCharCode(c);
        }
    }
  }
  out.write('"');
}
