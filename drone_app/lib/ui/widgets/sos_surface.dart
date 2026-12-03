// LiveSurface `sos` (Beacon role, the person in trouble): black and calm. Battery,
// how many rescuers made contact, how the SOS goes out, the last location's age and
// the message rescuers read. Nothing here animates (saves battery, no panic).

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../theme.dart';

class SosSurface extends StatefulWidget {
  const SosSurface({super.key, required this.sos, required this.onMessage});

  /// SosService status: battery, mode, advertising, rescuers, fix_age_s, message, error.
  final Map<String, Object?> sos;
  final void Function(String text) onMessage;

  @override
  State<SosSurface> createState() => _SosSurfaceState();
}

class _SosSurfaceState extends State<SosSurface> {
  late final TextEditingController _msg = TextEditingController(text: '${widget.sos['message'] ?? ''}');

  @override
  void dispose() {
    _msg.dispose();
    super.dispose();
  }

  static String _age(int s) => s < 90 ? '$s s' : s < 5400 ? '${(s / 60).round()} min' : '${(s / 3600).round()} h';

  @override
  Widget build(BuildContext context) {
    final s = widget.sos;
    final rescuers = [for (final r in (s['rescuers'] as List? ?? const [])) '$r'];
    final mode = switch (s['mode']) {
      'fast' => 'fast',
      'balanced' => 'balanced (battery 20-50 %)',
      'low' => 'low power: 10 s of every 30 s',
      _ => 'starting',
    };
    final err = '${s['error'] ?? ''}';
    final fixAge = s['fix_age_s'];
    final orange = HordeRole.of('beacon').color;
    return ColoredBox(
      color: Colors.black,
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text('${s['battery'] ?? '–'}%', style: HordeType.keyNumber.copyWith(fontSize: 56, color: HordeColors.text)),
          Text('BATTERY', style: HordeType.label),
          const SizedBox(height: 18),
          Text(
            rescuers.isEmpty
                ? 'No rescuer has reached you yet'
                : '${rescuers.length} rescuer${rescuers.length == 1 ? '' : 's'} reached you',
            style: HordeType.heading.copyWith(color: rescuers.isEmpty ? HordeColors.text : orange),
          ),
          if (rescuers.isNotEmpty) Text(rescuers.join(', '), style: HordeType.bodyMuted),
          const SizedBox(height: 14),
          Text(
            err.isNotEmpty
                ? 'Not broadcasting: $err'
                : s['advertising'] == true
                    ? 'Broadcasting SOS by Bluetooth · $mode'
                    : 'Paused to save battery · $mode',
            style: HordeType.body.copyWith(color: err.isNotEmpty ? HordeColors.warn : HordeColors.muted),
          ),
          Text(
            fixAge is int ? 'Last location: ${_age(fixAge)} old' : 'No location yet (rescuers use signal strength)',
            style: HordeType.bodyMuted,
          ),
          const SizedBox(height: 18),
          Text('MESSAGE FOR RESCUERS', style: HordeType.label),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: ShadInput(controller: _msg, maxLength: 140, placeholder: const Text('Need help'))),
            const SizedBox(width: 8),
            ShadButton.secondary(
              onPressed: () {
                FocusScope.of(context).unfocus();
                widget.onMessage(_msg.text);
              },
              child: const Text('Update'),
            ),
          ]),
        ],
      ),
    );
  }
}
