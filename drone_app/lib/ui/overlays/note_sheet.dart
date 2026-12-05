// Horde message (Console "Message"): type a short text, Send -> every phone in
// the horde shows it as a pop-up and logs it in Events (Drone.sendNote).

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../app_state.dart';
import '../../core/drone.dart';
import '../theme.dart';

Future<void> showNoteSheet(BuildContext context, AppState app) {
  final c = TextEditingController();
  return showShadSheet<void>(
    context: context,
    side: ShadSheetSide.bottom,
    builder: (ctx) => ShadSheet(
      title: Text('Message the horde', style: HordeType.heading),
      description: Text('Every phone gets a pop-up.', style: HordeType.bodyMuted),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ShadInput(
            controller: c,
            autofocus: true,
            maxLength: Drone.noteMaxChars,
            maxLines: 3,
            minLines: 1,
            placeholder: const Text('e.g. Meet at the north gate'),
          ),
          const SizedBox(height: 12),
          ShadButton(
            size: ShadButtonSize.lg,
            leading: const Icon(LucideIcons.send, size: 18),
            onPressed: () {
              if (c.text.trim().isEmpty) return;
              if (app.drone?.sendNote(c.text) != true) {
                ShadToaster.of(ctx).show(const ShadToast.destructive(title: Text('Not sent: no link to the leader')));
                return;
              }
              Navigator.of(ctx).pop();
            },
            child: const Text('Send'),
          ),
        ]),
      ),
    ),
  );
}

/// The pop-up on every screen: who sent it and the text, until OK.
class NoteBanner extends StatelessWidget {
  const NoteBanner({super.key, required this.from, required this.text, required this.onClose});
  final String from;
  final String text;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black54,
      child: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: Container(
            margin: const EdgeInsets.all(16),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: HordeColors.elevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HordeColors.text),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Icon(LucideIcons.messageSquare, color: HordeColors.text, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text('Message from $from', style: HordeType.label)),
              ]),
              const SizedBox(height: 10),
              Text(text, style: HordeType.heading.copyWith(fontSize: 20)),
              const SizedBox(height: 14),
              ShadButton(onPressed: onClose, child: const Text('OK')),
            ]),
          ),
        ),
      ),
    );
  }
}
