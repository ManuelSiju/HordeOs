// Native transport (Android, Linux): UDP beacons, HTTP + WebSocket server, WebSocket client.

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'transport.dart';

Transport createTransport() => IoTransport();

class _IoConn implements WsConn {
  _IoConn(this._ws, this.ip);
  final WebSocket _ws;
  @override
  final String ip;
  bool _closed = false;

  @override
  bool get isClosed => _closed || _ws.closeCode != null;

  @override
  void send(String text) {
    if (isClosed) return;
    try {
      _ws.add(text);
    } catch (_) {
      _closed = true;
    }
  }

  @override
  void sendBytes(Uint8List bytes) {
    if (isClosed) return;
    try {
      _ws.add(bytes);
    } catch (_) {
      _closed = true;
    }
  }

  @override
  void listen(void Function(String text) onText, void Function() onDone, {void Function(Uint8List bytes)? onBytes}) {
    _ws.listen(
      (data) {
        if (data is String) {
          onText(data);
        } else if (data is List<int>) {
          onBytes?.call(data is Uint8List ? data : Uint8List.fromList(data));
        }
      },
      onDone: () {
        _closed = true;
        onDone();
      },
      onError: (_) {
        _closed = true;
      },
      cancelOnError: true,
    );
  }

  @override
  Future<void> close() async {
    _closed = true;
    try {
      await _ws.close();
    } catch (_) {}
  }
}

class IoTransport implements Transport {
  RawDatagramSocket? _udp;
  HttpServer? _server;
  final Queue<String> _sentHashes = Queue(); // our own broadcasts looping back
  List<InternetAddress> _targets = [InternetAddress('255.255.255.255')];
  Timer? _targetTimer;

  @override
  bool get canServe => true;

  @override
  Future<void> startUdp(void Function(Uint8List data, String ip) onDatagram) async {
    final sock = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      beaconPort,
      reuseAddress: true,
      reusePort: Platform.isLinux, // lets a Python drone on the same laptop share 7701
    );
    sock.broadcastEnabled = true;
    sock.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = sock.receive();
      if (dg == null) return;
      if (_sentHashes.contains(md5.convert(dg.data).toString())) return;
      onDatagram(dg.data, dg.address.address);
    });
    _udp = sock;
    await _refreshTargets();
    _targetTimer = Timer.periodic(const Duration(seconds: 10), (_) => _refreshTargets());
  }

  /// 255.255.255.255 plus a /24 directed broadcast per interface (Dart can't read
  /// netmasks; phone hotspots and home routers are /24). Hotspots often need the latter.
  Future<void> _refreshTargets() async {
    final out = <String>{'255.255.255.255'};
    for (final ip in await localIps()) {
      final parts = ip.split('.');
      if (parts.length == 4) out.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
    }
    _targets = out.map(InternetAddress.new).toList();
  }

  @override
  void sendDatagram(Uint8List data, List<String> unicastIps) {
    final sock = _udp;
    if (sock == null) return;
    _sentHashes.addLast(md5.convert(data).toString());
    while (_sentHashes.length > 256) {
      _sentHashes.removeFirst();
    }
    final targets = [..._targets, for (final ip in unicastIps) InternetAddress.tryParse(ip)].whereType<InternetAddress>();
    for (final addr in targets) {
      try {
        sock.send(data, addr, beaconPort);
      } catch (_) {
        // Network unreachable (Wi-Fi off): try again next second.
      }
    }
  }

  @override
  Future<void> startServer(int port, ServerHandlers handlers) async {
    final server = await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
    _server = server;
    server.listen((req) => _handle(req, handlers), onError: (_) {});
  }

  Future<void> _handle(HttpRequest req, ServerHandlers handlers) async {
    final ip = req.connectionInfo?.remoteAddress.address ?? '';
    try {
      switch (req.uri.path) {
        case '/ws':
          if (!WebSocketTransformer.isUpgradeRequest(req)) break;
          final ws = await WebSocketTransformer.upgrade(req);
          handlers.onControl(_IoConn(ws, ip));
          return;
        case '/data':
          if (!WebSocketTransformer.isUpgradeRequest(req)) break;
          final ws = await WebSocketTransformer.upgrade(req);
          handlers.onData(_IoConn(ws, ip));
          return;
        case '/view':
          if (!WebSocketTransformer.isUpgradeRequest(req)) break;
          final ws = await WebSocketTransformer.upgrade(req);
          void push() {
            if (ws.closeCode == null) ws.add(jsonEncode(handlers.view()));
          }
          push();
          final timer = Timer.periodic(const Duration(seconds: 1), (_) => push());
          ws.listen((_) {}, onDone: timer.cancel, onError: (_) => timer.cancel(), cancelOnError: true);
          return;
        case '/api/view':
        case '/api/state':
          final body = req.uri.path == '/api/view' ? handlers.view() : handlers.state();
          req.response.headers.contentType = ContentType.json;
          req.response.headers.set('Access-Control-Allow-Origin', '*');
          req.response.write(jsonEncode(body));
          await req.response.close();
          return;
        case '/':
        case '/index.html':
          req.response.headers.contentType = ContentType.html;
          req.response.headers.set('Cache-Control', 'no-store');
          req.response.write(await handlers.dashboardHtml());
          await req.response.close();
          return;
      }
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    } catch (_) {
      // Client went away mid-request; nothing to do.
    }
  }

  @override
  Future<WsConn?> connect(String ip, int port, {String path = '/ws'}) async {
    try {
      final ws = await WebSocket.connect('ws://$ip:$port$path').timeout(const Duration(seconds: 2));
      return _IoConn(ws, ip);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<String>> localIps() async {
    try {
      final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      return [
        for (final i in ifaces)
          if (!i.name.startsWith(RegExp(r'docker|br-|veth|virbr|lo')))
            for (final a in i.addresses)
              if (!a.isLoopback) a.address,
      ];
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> stop() async {
    _targetTimer?.cancel();
    _udp?.close();
    _udp = null;
    await _server?.close(force: true);
    _server = null;
  }
}
