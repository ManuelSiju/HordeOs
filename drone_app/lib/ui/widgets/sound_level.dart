// sound_level LiveSurface (Ears): how loud it is here against the background,
// and the last sounds this phone recognised. No audio is shown, kept or sent.

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../tools/ears_view.dart';
import '../theme.dart';

class SoundLevelSurface extends StatelessWidget {
  const SoundLevelSurface({super.key});

  static String _word(String kind) => switch (kind) {
        'help' => 'Call for help',
        'knock' => 'Knocking',
        'whistle' => 'Whistle',
        _ => kind,
      };

  @override
  Widget build(BuildContext context) {
    final ears = HordeRole.of('ears');
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: HordeColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HordeColors.border),
      ),
      child: ListView(children: [
        Row(children: [
          Icon(LucideIcons.ear, color: ears.color, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: ValueListenableBuilder<String>(
              valueListenable: EarsView.status,
              builder: (_, s, _) => Text(s.isEmpty ? 'Starting the microphone…' : s, style: HordeType.body),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        ValueListenableBuilder<(int, int)?>(
          valueListenable: EarsView.level,
          builder: (_, v, _) {
            final db = v?.$1 ?? -90, floor = v?.$2 ?? -90;
            final over = (db - floor).clamp(0, 40);
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('SOUND NOW', style: HordeType.label),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: ((db + 90) / 90).clamp(0.0, 1.0),
                  minHeight: 14,
                  backgroundColor: HordeColors.border,
                  color: over >= 15 ? ears.color : HordeColors.muted,
                ),
              ),
              const SizedBox(height: 4),
              Text(v == null ? '—' : '${over.round()} dB above the background', style: HordeType.meta),
            ]);
          },
        ),
        const SizedBox(height: 16),
        Text('HEARD HERE', style: HordeType.label),
        ValueListenableBuilder<List<EarsEvent>>(
          valueListenable: EarsView.recent,
          builder: (_, list, _) => list.isEmpty
              ? Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Nothing yet. Audio never leaves this phone; only what it recognises does.',
                      style: HordeType.bodyMuted),
                )
              : Column(children: [
                  for (final e in list)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(children: [
                        Expanded(child: Text('${_word(e.kind)} · ${e.conf} %', style: HordeType.body)),
                        Text(e.clock, style: HordeType.meta),
                      ]),
                    ),
                ]),
        ),
      ]),
    );
  }
}
