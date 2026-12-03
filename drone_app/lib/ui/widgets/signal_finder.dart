// LiveSurface `signal_finder` (Beacon rescuer, "Finder"): cold -> hot meter from
// THIS phone's smoothed RSSI to one SOS phone. Walk; if the number rises you are
// getting closer. Bands, not metres (RSSI depends on walls, bodies, phone model).
// Updates once a second, no continuous animation. With a compass, an arrow points
// to the strongest side after the rescuer turns a full circle (lib/core/direction.dart);
// the arrow turns with the phone, which is the only thing that moves.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart' show LucideIcons;

import '../../core/sos.dart' show closeDbm, nearDbm;
import '../../core/sos.dart' show band;
import '../../tools/ble_view.dart';
import '../theme.dart';

class SignalFinderSurface extends StatelessWidget {
  const SignalFinderSurface({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<BeaconTrack>>(
      valueListenable: BleView.beacons,
      builder: (context, beacons, _) => ValueListenableBuilder<String?>(
        valueListenable: BleView.focus,
        builder: (context, focus, _) {
          if (beacons.isEmpty) {
            return ValueListenableBuilder<String>(
              valueListenable: BleView.status,
              builder: (context, s, _) => _Empty(status: s),
            );
          }
          final t = beacons.where((b) => b.id == focus).firstOrNull ?? beacons.first;
          return _Meter(t: t, others: beacons.length - 1);
        },
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(HordeRole.of('beacon').icon, color: HordeColors.muted, size: 34),
          const SizedBox(height: 10),
          Text('No SOS heard yet', style: HordeType.heading),
          const SizedBox(height: 4),
          Text(status.isEmpty ? 'Listening for SOS phones by Bluetooth.' : status,
              textAlign: TextAlign.center, style: HordeType.bodyMuted),
        ]),
      ),
    );
  }
}

class _Meter extends StatelessWidget {
  const _Meter({required this.t, required this.others});
  final BeaconTrack t;
  final int others;

  @override
  Widget build(BuildContext context) {
    final rssi = t.rssi.round();
    // -100 dBm = cold (0), -40 dBm = hot (1).
    final heat = ((rssi + 100) / 60).clamp(0.0, 1.0);
    final word = rssi >= nearDbm ? 'HOT' : (rssi >= closeDbm ? 'WARM' : 'COLD');
    // Cold blue -> hot Beacon orange (alert red stays reserved for alerts).
    final color = Color.lerp(HordeColors.sentinel, HordeRole.of('beacon').color, heat)!;
    final reached = t.contactSeq >= 0;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The meter: a tall bar filled from the bottom.
        Container(
          width: 44,
          decoration: BoxDecoration(color: HordeColors.elevated, borderRadius: BorderRadius.circular(12)),
          alignment: Alignment.bottomCenter,
          child: FractionallySizedBox(
            heightFactor: 0.06 + heat * 0.94,
            widthFactor: 1,
            child: Container(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12))),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('SOS ${t.id.toUpperCase()}${others > 0 ? ' · +$others more' : ''}',
                style: HordeType.label.copyWith(color: HordeRole.of('beacon').color)),
            const SizedBox(height: 6),
            Text(word, style: HordeType.roleName.copyWith(color: color)),
            Text('$rssi dBm · ${band(rssi)}', style: HordeType.keyNumber.copyWith(fontSize: 26)),
            const SizedBox(height: 10),
            ValueListenableBuilder<Heading?>(
              valueListenable: BleView.heading,
              builder: (context, h, _) => h == null || h.none
                  ? Text('Walk slowly. If the number rises, you are getting closer.', style: HordeType.bodyMuted)
                  : _Direction(g: t.direction, h: h, color: color),
            ),
            const SizedBox(height: 10),
            Text('SOS phone battery ${t.battery} %', style: HordeType.meta),
            Text(
              t.contacting
                  ? 'Reading the SOS…'
                  : reached
                      ? 'Contact made: the SOS reached the horde'
                      : 'Get closer to read the SOS (contact at $contactDbm dBm)',
              style: HordeType.meta.copyWith(color: reached ? HordeColors.ok : HordeColors.muted),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// Arrow to the strongest side (body-shadow sweep), or how to get one.
class _Direction extends StatelessWidget {
  const _Direction({required this.g, required this.h, required this.color});
  final DirectionGuess g;
  final Heading h;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final bearing = g.bearing;
    final String title, note;
    if (bearing != null) {
      title = 'Strongest this way';
      note = '+${g.spreadDb} dB vs other sides · turn again to recheck';
    } else if (g.covered < DirectionSweep.needCovered) {
      title = 'Turn slowly in a full circle';
      note = 'Phone flat in front of you · ${g.covered}/${DirectionSweep.sectors} directions';
    } else {
      title = 'No side is clearly stronger';
      note = 'Walk and watch the number';
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(color: HordeColors.elevated, shape: BoxShape.circle),
          child: bearing == null
              ? const Icon(LucideIcons.rotateCw, size: 26, color: HordeColors.muted)
              : Transform.rotate(
                  angle: (bearing - h.deg) * math.pi / 180, // clockwise from the top of the phone
                  child: Icon(LucideIcons.arrowUp, size: 34, color: color),
                ),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(title, style: HordeType.body)),
      ]),
      const SizedBox(height: 4),
      Text(note, style: HordeType.meta),
      if (h.calibrate)
        Text('Compass unsure: move it in a figure 8', style: HordeType.meta.copyWith(color: HordeColors.warn)),
    ]);
  }
}
