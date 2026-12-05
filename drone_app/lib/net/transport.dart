// Network transport used by the drone core. The core never imports dart:io,
// so the same Drone runs natively (transport_io.dart: UDP + server + client)
// and in a browser (transport_web.dart: WebSocket client only).

import 'dart:typed_data';

import 'transport_stub.dart'
    if (dart.library.io) 'transport_io.dart'
    if (dart.library.js_interop) 'transport_web.dart' as impl;

const int controlPort = 7700; // WebSocket + HTTP (dashboard)
const int beaconPort = 7701; // UDP broadcast discovery

/// One WebSocket connection, server or client side. Text frames carry signed JSON;
/// binary frames carry camera frames on the data channel (/data).
abstract class WsConn {
  String get ip;
  bool get isClosed;
  void send(String text);
  void sendBytes(Uint8List bytes);
  void listen(void Function(String text) onText, void Function() onDone, {void Function(Uint8List bytes)? onBytes});
  Future<void> close();
}

/// What the HTTP server asks the drone for.
class ServerHandlers {
  ServerHandlers({
    required this.onControl,
    required this.onData,
    required this.view,
    required this.state,
    required this.dashboardHtml,
    this.webApp,
    this.dev,
    this.report,
    this.privacy,
  });

  /// A drone connected to /ws (signed control channel).
  final void Function(WsConn conn) onControl;

  /// A drone connected to /data (direct drone-to-drone frames; heavy data never
  /// goes through the leader).
  final void Function(WsConn conn) onData;

  /// Read-only snapshot for /view and /api/view (DEVELOPMENT_NOTES.md D8).
  final Map<String, Object?> Function() view;

  /// Small snapshot for GET /api/state: term, leader, peers, roles.
  final Map<String, Object?> Function() state;

  /// Last mission report as 'txt' or 'csv' (GET /report.txt, /report.csv), null if
  /// no mission has ended yet. Same exposure as /view (D8): text only, no images.
  final String? Function(String format)? report;

  /// The single-file dashboard.
  final Future<String> Function() dashboardHtml;

  /// The privacy policy (docs/privacy-policy.md, bundled), served as text at /privacy.
  final Future<String> Function()? privacy;

  /// The Flutter web build (served at /app/ for browsers, e.g. the iPhone
  /// Commander): bytes of one file by its path inside the build, null if absent.
  final Future<Uint8List?> Function(String path)? webApp;

  /// Test hooks for tools/devmesh.py (`POST /api/dev/<cmd>?k=v`): demo build only,
  /// and the server answers them only from 127.0.0.1, i.e. through `adb forward`
  /// from the laptop, never from the Wi-Fi. Null = no test hooks.
  final Future<Map<String, Object?>> Function(String cmd, Map<String, String> args)? dev;
}

abstract class Transport {
  /// False in a browser: no UDP, no server.
  bool get canServe;

  Future<void> startUdp(void Function(Uint8List data, String ip) onDatagram);

  /// Broadcast on every interface and unicast to [unicastIps].
  void sendDatagram(Uint8List data, List<String> unicastIps);

  Future<void> startServer(int port, ServerHandlers handlers);

  /// WebSocket client to another drone; [path] is /ws (control) or /data (frames).
  Future<WsConn?> connect(String ip, int port, {String path = '/ws'});

  /// This device's LAN IPv4 addresses (for the join string).
  Future<List<String>> localIps();

  Future<void> stop();
}

Transport createTransport() => impl.createTransport();
