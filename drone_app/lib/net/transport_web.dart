// Browser transport: no UDP and no server (browsers can't), only a WebSocket
// client to a drone taken from the join string. Used by the iPhone (Safari).

import 'dart:async';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'transport.dart';

Transport createTransport() => WebTransport();

class _WebConn implements WsConn {
  _WebConn(this._channel, this.ip);
  final WebSocketChannel _channel;
  @override
  final String ip;
  bool _closed = false;

  @override
  bool get isClosed => _closed;

  @override
  void send(String text) {
    if (!_closed) _channel.sink.add(text);
  }

  @override
  void listen(void Function(String text) onText, void Function() onDone) {
    _channel.stream.listen(
      (data) {
        if (data is String) onText(data);
      },
      onDone: () {
        _closed = true;
        onDone();
      },
      onError: (_) => _closed = true,
      cancelOnError: true,
    );
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _channel.sink.close();
  }
}

class WebTransport implements Transport {
  @override
  bool get canServe => false;

  @override
  Future<void> startUdp(void Function(Uint8List data, String ip) onDatagram) async {}

  @override
  void sendDatagram(Uint8List data, List<String> unicastIps) {}

  @override
  Future<void> startServer(int port, ServerHandlers handlers) async {}

  @override
  Future<WsConn?> connect(String ip, int port) async {
    try {
      final channel = WebSocketChannel.connect(Uri.parse('ws://$ip:$port/ws'));
      await channel.ready.timeout(const Duration(seconds: 2));
      return _WebConn(channel, ip);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<String>> localIps() async => [];

  @override
  Future<void> stop() async {}
}
