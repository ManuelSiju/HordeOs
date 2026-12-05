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

  void Function(Uint8List data, String ip)? _onDatagram;
  bool _udpStopped = false;
  Timer? _rebindTimer;

  @override
  Future<void> startUdp(void Function(Uint8List data, String ip) onDatagram) async {
    _onDatagram = onDatagram;
    _udpStopped = false;
    await _bindUdp();
    await _refreshTargets();
    _targetTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_udp == null) _scheduleRebind(); // watchdog: never stay without beacons
      _refreshTargets();
    });
  }

  /// Bind UDP 7701. Found on the Oppo: when Wi-Fi drops (or is switched off and
  /// on) the socket closes for good, and the drone went deaf and mute to the horde
  /// until the app restarted. So a closed socket is re-bound every 2 s until it works.
  Future<void> _bindUdp() async {
    if (_udpStopped) return;
    try {
      final sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        beaconPort,
        reuseAddress: true,
        reusePort: Platform.isLinux, // lets a Python drone on the same laptop share 7701
      );
      sock.broadcastEnabled = true;
      sock.listen((event) {
        if (event == RawSocketEvent.closed || event == RawSocketEvent.readClosed) {
          _udpLost(sock);
          return;
        }
        if (event != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg == null) return;
        if (_sentHashes.contains(md5.convert(dg.data).toString())) return;
        _onDatagram?.call(dg.data, dg.address.address);
      }, onError: (Object _) {
        // A failed send (Wi-Fi gone: "Network is unreachable") is reported here, not
        // at send(). Ignore it: the next beacon tries again (it used to be an uncaught error).
      }, onDone: () => _udpLost(sock));
      _udp = sock;
    } catch (_) {
      _scheduleRebind(); // no network yet: try again shortly
    }
  }

  void _udpLost(RawDatagramSocket sock) {
    if (!identical(_udp, sock)) return;
    _udp = null;
    try {
      sock.close();
    } catch (_) {}
    _scheduleRebind();
  }

  void _scheduleRebind() {
    if (_udpStopped || _rebindTimer?.isActive == true) return;
    _rebindTimer = Timer(const Duration(seconds: 2), _bindUdp);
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
      } on SocketException catch (e) {
        // Network unreachable (Wi-Fi off): try again next second. A socket that
        // reports itself closed is re-bound.
        if (e.message.contains('closed')) return _udpLost(sock);
      } catch (_) {}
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
      if (req.uri.path == '/app' || req.uri.path.startsWith('/app/')) return await _webApp(req, handlers);
      final dev = handlers.dev;
      if (req.uri.path.startsWith('/api/dev/') && dev != null && ip == '127.0.0.1' && req.method == 'POST') {
        // Body (e.g. a base64 photo for Seek calibration) arrives as args['body'], <= 1 MB.
        final body = await utf8.decoder.bind(req).join().timeout(const Duration(seconds: 5));
        final out = await dev(req.uri.path.substring(9), {
          ...req.uri.queryParameters,
          if (body.isNotEmpty && body.length <= 1 << 20) 'body': body,
        });
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(out));
        await req.response.close();
        return;
      }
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
        case '/report.txt':
        case '/report.csv':
          final csv = req.uri.path.endsWith('.csv');
          final text = handlers.report?.call(csv ? 'csv' : 'txt');
          if (text == null) {
            req.response.statusCode = HttpStatus.notFound;
            req.response.write('No mission has ended on this drone yet.');
          } else {
            req.response.headers.contentType = ContentType(csv ? 'text' : 'text', csv ? 'csv' : 'plain', charset: 'utf-8');
            req.response.headers.set('Content-Disposition', 'inline; filename="hordeos-report.${csv ? 'csv' : 'txt'}"');
            req.response.write(text);
          }
          await req.response.close();
          return;
        case '/privacy':
          final policy = await handlers.privacy?.call();
          if (policy == null) {
            req.response.statusCode = HttpStatus.notFound;
          } else {
            req.response.headers.contentType = ContentType('text', 'plain', charset: 'utf-8');
            req.response.write(policy);
          }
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

  static const _types = {
    'html': 'text/html; charset=utf-8',
    'js': 'application/javascript',
    'mjs': 'application/javascript',
    'wasm': 'application/wasm', // needed for streaming compile
    'json': 'application/json',
    'png': 'image/png',
    'otf': 'font/otf',
    'ttf': 'font/ttf',
    'bin': 'application/octet-stream',
    'yaml': 'text/plain; charset=utf-8',
  };

  /// GET /app/... : the Flutter web build bundled in the APK (make webapp).
  Future<void> _webApp(HttpRequest req, ServerHandlers handlers) async {
    final res = req.response;
    if (req.uri.path == '/app') {
      res.statusCode = HttpStatus.movedPermanently;
      res.headers.set('Location', '/app/');
      return res.close();
    }
    // Decode once: the build's file names are themselves URL-encoded
    // ("Geist%5Bwght%5D.ttf"), so the browser asks for ".../Geist%255Bwght%255D.ttf".
    var rel = Uri.decodeComponent(req.uri.path.substring(5));
    if (rel.isEmpty || rel.endsWith('/')) rel = '${rel}index.html';
    final bytes = rel.contains('..') ? null : await handlers.webApp?.call(rel);
    if (bytes == null) {
      res.statusCode = HttpStatus.notFound;
      if (rel == 'index.html') {
        res.headers.contentType = ContentType.html;
        res.write('<p style="font:18px sans-serif">The web app is not in this build. Run <code>make webapp</code> '
            'before <code>make build</code>. The dashboard is at <a href="/">/</a>.</p>');
      }
      return res.close();
    }
    final ext = rel.contains('.') ? rel.substring(rel.lastIndexOf('.') + 1) : '';
    res.headers.set('Content-Type', _types[ext] ?? 'application/octet-stream');
    // index.html and the bootstrap change with every build; the rest is content-hashed or big.
    res.headers.set('Cache-Control',
        rel == 'index.html' || rel.startsWith('flutter') || rel == 'version.json' ? 'no-store' : 'max-age=3600');
    res.contentLength = bytes.length;
    res.add(bytes);
    await res.close();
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
    _udpStopped = true;
    _rebindTimer?.cancel();
    _targetTimer?.cancel();
    _udp?.close();
    _udp = null;
    await _server?.close(force: true);
    _server = null;
  }
}
