// Join screen (CLAUDE.md section 9): device check, name, join with a code, create.
// Layout follows the UI/UX prototype v1.1 (docs/DESIGN.md). The SOS button (Beacon
// mission) needs no horde: the phone becomes a BLE beacon (Android only).

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../app_state.dart';
import '../../platform/ble.dart';
import '../overlays/qr_scanner.dart';
import '../theme.dart';
import '../widgets/ok_prompt.dart' show FallCheckRow;
import '../widgets/horde_mark.dart';

class JoinScreen extends StatefulWidget {
  const JoinScreen({super.key, required this.app});
  final AppState app;

  @override
  State<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends State<JoinScreen> {
  late final TextEditingController _name = TextEditingController(text: widget.app.deviceName);
  final TextEditingController _join = TextEditingController();

  @override
  void initState() {
    super.initState();
    _join.addListener(widget.app.clearError); // stale errors vanish as soon as you edit
  }

  @override
  void dispose() {
    _name.dispose();
    _join.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          children: [
            Row(
              children: [
                const HordeMark(size: 32),
                const SizedBox(width: 10),
                Text('HordeOS', style: HordeType.heading.copyWith(fontSize: 20)),
                const Spacer(),
                const ShadBadge.outline(child: Text('OFFLINE MESH')),
              ],
            ),
            const SizedBox(height: 24),
            Text('Join nearby compute', style: HordeType.title),
            const SizedBox(height: 6),
            Text('Lend sensors or processing. Works with zero internet.', style: HordeType.bodyMuted),
            const SizedBox(height: 20),
            if (app.removedNotice.isNotEmpty) ...[
              Text(app.removedNotice, style: HordeType.body.copyWith(color: HordeColors.warn)),
              const SizedBox(height: 4),
              Text('The horde has a new key. Ask for a new invite to join again.', style: HordeType.bodyMuted),
              const SizedBox(height: 16),
            ],
            // A browser can't see Wi-Fi, Bluetooth or battery: say what it is instead.
            if (kIsWeb) const _BrowserCard() else _DeviceCheckCard(check: app.check),
            const SizedBox(height: 20),
            ShadInput(controller: _name, placeholder: const Text("This phone's name")),
            const SizedBox(height: 16),
            if (!kIsWeb) ...[
              ShadButton.secondary(
                width: double.infinity,
                height: 52,
                enabled: !app.starting,
                leading: const Icon(LucideIcons.scanQrCode),
                onPressed: () async {
                  final code = await scanJoinQr(context);
                  if (code == null) return;
                  _join.text = code;
                  await app.join(code, _name.text);
                },
                child: const Text('Scan QR to join', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              ),
              const SizedBox(height: 12),
              Text('or paste a join code', style: HordeType.meta),
              const SizedBox(height: 8),
            ],
            ShadInput(
              controller: _join,
              placeholder: const Text('Join code (hordeos://join?...)'),
              minLines: 2,
              maxLines: 4,
              style: HordeType.meta.copyWith(color: HordeColors.text, fontSize: 15),
            ),
            const SizedBox(height: 12),
            ShadButton(
              size: ShadButtonSize.lg,
              width: double.infinity,
              height: 56,
              enabled: !app.starting,
              leading: const Icon(LucideIcons.logIn),
              onPressed: () => app.join(_join.text, _name.text),
              child: const Text('Join horde', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            if (app.canCreate) ...[
              const SizedBox(height: 10),
              ShadButton.outline(
                size: ShadButtonSize.lg,
                width: double.infinity,
                height: 52,
                enabled: !app.starting,
                onPressed: () => app.create(_name.text),
                child: const Text('Create new horde', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            ],
            if (app.error.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(app.error, style: HordeType.body.copyWith(color: HordeColors.warn)),
            ],
            if (app.starting) ...[
              const SizedBox(height: 16),
              const ShadProgress(),
            ],
            if (!kIsWeb) ...[
              const SizedBox(height: 20),
              _SosButton(app: app),
            ],
            const SizedBox(height: 24),
            const Divider(color: HordeColors.border, height: 1),
            const SizedBox(height: 14),
            Text(
              'Nothing is lent until you allow it: camera, mic, location and compute all start OFF.',
              style: HordeType.bodyMuted,
            ),
          ],
        ),
      ),
    );
  }
}

/// SOS: works without joining anything. Confirm first (no accidental SOS).
class _SosButton extends StatelessWidget {
  const _SosButton({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final orange = HordeRole.of('beacon').color;
    final ble = app.check?.ble;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ShadButton.outline(
        height: 56,
        decoration: ShadDecoration(border: ShadBorder.all(color: orange, width: 2, radius: BorderRadius.circular(12))),
        leading: Icon(LucideIcons.radio, color: orange),
        onPressed: app.starting
            ? null
            : () async {
                final ok = await showShadDialog<bool>(
                  context: context,
                  builder: (ctx) => ShadDialog.alert(
                    title: const Text('Send SOS?'),
                    description: const Text('This phone becomes a Bluetooth beacon. Rescuers with HordeOS nearby '
                        'can find it and read your message, name and last location. No Wi-Fi or internet needed.'),
                    actions: [
                      ShadButton.outline(child: const Text('Cancel'), onPressed: () => Navigator.of(ctx).pop(false)),
                      ShadButton(child: const Text('Start SOS'), onPressed: () => Navigator.of(ctx).pop(true)),
                    ],
                  ),
                );
                if (ok == true) {
                  if (ble == 'off') await Ble.requestEnable();
                  await app.startSos('Need help');
                }
              },
        child: Text('SOS · I need help', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: orange)),
      ),
      const SizedBox(height: 6),
      Text(
        ble == 'no'
            ? "This phone can't broadcast by Bluetooth, so SOS can't work here."
            : 'Works without joining a horde.${ble == 'off' ? ' Bluetooth will be turned on.' : ''}',
        style: HordeType.meta,
      ),
      if (ble != 'no') ...[const SizedBox(height: 10), FallCheckRow(app: app)],
    ]);
  }
}

/// Real checks only: Wi-Fi address, BLE advertising support, battery.
class _DeviceCheckCard extends StatelessWidget {
  const _DeviceCheckCard({required this.check});
  final DeviceCheck? check;

  @override
  Widget build(BuildContext context) {
    final c = check;
    final onWifi = c != null && c.ips.isNotEmpty;
    final status = c == null ? 'Checking…' : (onWifi ? 'Ready' : 'No Wi-Fi');
    final statusColor = c == null ? HordeColors.muted : (onWifi ? HordeColors.ok : HordeColors.warn);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: HordeColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HordeColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Text('Device check', style: HordeType.body.copyWith(fontWeight: FontWeight.w600)),
            const Spacer(),
            Text(status, style: HordeType.meta.copyWith(fontSize: 16, color: statusColor)),
          ]),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: c == null ? null : 1,
              minHeight: 6,
              color: statusColor,
              backgroundColor: HordeColors.elevated,
            ),
          ),
          const SizedBox(height: 8),
          if (c != null)
            Text(
              'WI-FI ${onWifi ? c.ips.first : 'none'} · BLE ADV ${c.ble.toUpperCase()} · '
              '${c.battery}%${c.charging ? ' CHARGING' : ''}',
              style: HordeType.meta,
            ),
          if (c != null && !onWifi)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text("Connect to the horde's Wi-Fi or hotspot (internet not needed).", style: HordeType.bodyMuted),
            ),
        ],
      ),
    );
  }
}

/// Web build (iPhone Safari, any browser): joins as the Commander's Console.
class _BrowserCard extends StatelessWidget {
  const _BrowserCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: HordeColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HordeColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Browser', style: HordeType.body.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(
          'Joins a horde to watch and command it (Console, Findings). It lends nothing. '
          "Easiest: point the iPhone Camera at a horde phone's invite QR.",
          style: HordeType.bodyMuted,
        ),
      ]),
    );
  }
}
