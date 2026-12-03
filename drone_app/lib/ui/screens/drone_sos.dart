// Drone screen for a phone in SOS (role Beacon, CLAUDE.md section 7a). Same
// building blocks as every Drone screen (RoleCard + LiveSurface `sos`), no horde:
// the phone is a BLE beacon run by a foreground service, so this screen can be
// closed and reopened without stopping the SOS.

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../app_state.dart';
import '../theme.dart';
import '../widgets/role_card.dart';
import '../widgets/sos_surface.dart';

class SosDroneView extends StatelessWidget {
  const SosDroneView({super.key, required this.app});
  final AppState app;

  Future<void> _confirmStop(BuildContext context) async {
    final ok = await showShadDialog<bool>(
      context: context,
      builder: (ctx) => ShadDialog.alert(
        title: const Text('Stop SOS?'),
        description: const Text('Rescuers will no longer be able to find this phone.'),
        actions: [
          ShadButton.outline(child: const Text('Keep SOS on'), onPressed: () => Navigator.of(ctx).pop(false)),
          ShadButton.destructive(child: const Text('Stop SOS'), onPressed: () => Navigator.of(ctx).pop(true)),
        ],
      ),
    );
    if (ok == true) await app.stopSos();
  }

  @override
  Widget build(BuildContext context) {
    final s = app.sos;
    final rescuers = (s['rescuers'] as List? ?? const []).length;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            RoleCard(
              role: HordeRole.of('beacon'),
              reason: 'Sending SOS by Bluetooth. No horde, Wi-Fi or internet needed.',
              metrics: [
                RoleMetric('${s['battery'] ?? '–'}%', 'BATTERY'),
                RoleMetric('$rescuers', 'RESCUERS REACHED'),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: SosSurface(sos: s, onMessage: app.setSosMessage),
              ),
            ),
            const SizedBox(height: 12),
            ShadButton.outline(
              height: 52,
              onPressed: () => _confirmStop(context),
              child: const Text('Stop SOS', style: TextStyle(fontSize: 16)),
            ),
          ]),
        ),
      ),
    );
  }
}
