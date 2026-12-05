// LiveSurface: the role's live view on the Drone screen, picked by the mission's
// `live_surface` value (CLAUDE.md section 9). Unknown values fall back to `none`.
// Built: camera_boxes (Eyes), signal_finder (Beacon rescuer), outbox (Gateway),
// face_boxes (Seek Eyes: same preview, boxes from this phone's own face check),
// `none` (idle / Relay "saving power" / waiting for a task). `sos` is the SOS
// phone's own screen (drone_sos.dart, no horde). sound_level (Ears): live level
// meter + the last sounds recognised on this phone (sound_level.dart).

import 'package:flutter/material.dart';

import '../theme.dart';
import 'camera_surface.dart';
import '../../tools/sms_view.dart';
import 'signal_finder.dart';
import 'sound_level.dart';

export '../../tools/sms_view.dart' show OutboxRow;

class LiveSurface extends StatelessWidget {
  const LiveSurface({
    super.key,
    required this.kind,
    required this.role,
    this.missionTitle,
    this.waiting = false,
    this.idle,
  });

  final String kind;
  final HordeRole role;
  final String? missionTitle;

  /// A mission runs but the leader has no task for this phone.
  final bool waiting;

  /// What `none` shows on an idle phone: the horde, events...
  final Widget? idle;

  @override
  Widget build(BuildContext context) {
    final Widget child;
    if (waiting) {
      child = _Waiting(missionTitle: missionTitle ?? 'the mission');
    } else if (role.key == 'relay') {
      child = const _Relay(); // Relay never animates, whatever the mission says
    } else {
      child = switch (kind) {
        'camera_boxes' || 'face_boxes' => CameraBoxesSurface(missionTitle: missionTitle ?? ''),
        'signal_finder' => const SignalFinderSurface(),
        'sound_level' => const SoundLevelSurface(),
        'outbox' => ValueListenableBuilder<List<OutboxRow>>(
            valueListenable: SmsView.outbox,
            builder: (context, rows, _) => _Outbox(rows: rows),
          ),
        _ => idle ?? _RoleIdle(role: role),
      };
    }
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: HordeColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: HordeColors.border),
      ),
      child: child,
    );
  }
}

class _RoleIdle extends StatelessWidget {
  const _RoleIdle({required this.role});
  final HordeRole role;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(role.icon, color: role.color, size: 34),
          const SizedBox(height: 8),
          Text(role.name, style: HordeType.heading),
          Text(role.desc, style: HordeType.bodyMuted),
        ],
      ),
    );
  }
}

/// Mission running, no task here (nothing lent that the mission needs, or every
/// slot is taken). The banner above says the same; this says how to help.
class _Waiting extends StatelessWidget {
  const _Waiting({required this.missionTitle});
  final String missionTitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.hourglass_empty_rounded, color: HordeColors.muted, size: 34),
          const SizedBox(height: 10),
          Text('Ready', style: HordeType.heading),
          const SizedBox(height: 4),
          Text(
            'This phone joins $missionTitle as soon as the leader has a task it can do. '
            'Lend camera or processing (below) to help now.',
            textAlign: TextAlign.center,
            style: HordeType.bodyMuted,
          ),
        ]),
      ),
    );
  }
}

/// Relay: low power, passes messages only. Dimmed to 72 %, no motion at all.
class _Relay extends StatelessWidget {
  const _Relay();

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: 0.72,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(HordeRole.of('relay').icon, color: HordeColors.relay, size: 34),
            const SizedBox(height: 10),
            Text('Saving power', style: HordeType.heading),
            const SizedBox(height: 4),
            Text('Passing messages only. Camera, mic and AI work have moved to other phones.',
                textAlign: TextAlign.center, style: HordeType.bodyMuted),
          ]),
        ),
      ),
    );
  }
}

/// Gateway: messages for the outside world and whether they got out.
class _Outbox extends StatelessWidget {
  const _Outbox({required this.rows});
  final List<OutboxRow> rows;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('OUTBOX · TO THE OUTSIDE WORLD', style: HordeType.label.copyWith(color: HordeColors.gateway)),
        const SizedBox(height: 10),
        Expanded(
          child: rows.isEmpty
              ? Center(child: Text('Nothing to send yet.', style: HordeType.bodyMuted))
              : ListView(children: [
                  for (final r in rows)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        Expanded(child: Text('${r.what} → ${r.to}', style: HordeType.body)),
                        Text(r.state,
                            style: HordeType.meta.copyWith(
                                color: r.state == 'sent' || r.state == 'opened' ? HordeColors.ok : HordeColors.warn)),
                      ]),
                    ),
                ]),
        ),
        Text('Messages are kept until they get out.', style: HordeType.meta),
      ]),
    );
  }
}
