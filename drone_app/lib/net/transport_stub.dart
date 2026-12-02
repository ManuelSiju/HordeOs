// Fallback for platforms with neither dart:io nor JS (never used in practice).
import 'transport.dart';

Transport createTransport() => throw UnsupportedError('no transport for this platform');
