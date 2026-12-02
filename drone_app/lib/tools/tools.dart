// Tool registration. Native Android gets the real tools (camera, model); the web
// build and Linux desktop get none (no camera plugin / TFLite runtime there).
export 'tools_stub.dart' if (dart.library.io) 'tools_io.dart';
