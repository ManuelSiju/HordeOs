// Optional on-device model for goal chat intent (item 9). Android only, through
// flutter_gemma; the web build and desktop always use the rules.
export 'intent_llm_stub.dart' if (dart.library.io) 'intent_llm_io.dart';
