// Headless Dart drone for interop testing on a laptop (no Flutter UI):
//   dart run tool/headless_drone.dart "<join string>" [name] [port]
// Runs the exact same core as the phone app, with the native transport.

import 'dart:io';

import 'package:hordeos/core/crypto.dart';
import 'package:hordeos/core/drone.dart';
import 'package:hordeos/core/profile.dart';
import 'package:hordeos/net/transport.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tool/headless_drone.dart "<join string>" [name] [port]');
    exit(2);
  }
  final join = parseJoinString(args[0]);
  final name = args.length > 1 ? args[1] : 'dart-headless';
  final port = args.length > 2 ? int.parse(args[2]) : 7790;
  final profile = Profile(name, platform: 'linux')..live.addAll({'battery': 60, 'charging': false, 'link': 80});
  final drone = Drone(
    key: join.key,
    id: newUuid(),
    profile: profile,
    transport: createTransport(),
    port: port,
    bootCount: 1,
    seeds: join.peers,
    dashboardHtml: () async => File('assets/dashboard/index.html').existsSync()
        ? File('assets/dashboard/index.html').readAsStringSync()
        : 'HordeOS (dashboard missing)',
    onEvent: (e) => stdout.writeln('[${name.padLeft(10)}] ${e.kind.padRight(8)} ${e.text}'),
  );
  await drone.start();
  ProcessSignal.sigint.watch().listen((_) async {
    await drone.stop();
    exit(0);
  });
}
