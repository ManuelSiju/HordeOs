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

  bool _showPaste = kIsWeb; // a browser has no QR scanner: the code field is the way in
  bool? _hostWifi; // null = follow the suggestion (charging phone hosts)

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final busy = app.starting;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          children: [
            Row(
              children: [
                const HordeMark(size: 32),
                const SizedBox(width: 10),
                Text('HordeOS', style: HordeType.title),
              ],
            ),
            const SizedBox(height: 8),
            Text('Phones nearby team up as one computer. No internet needed.', style: HordeType.bodyMuted),
            const SizedBox(height: 16),
            if (app.removedNotice.isNotEmpty) ...[
              Text(app.removedNotice, style: HordeType.body.copyWith(color: HordeColors.warn)),
              const SizedBox(height: 4),
              Text('Ask for a new invite to join again.', style: HordeType.bodyMuted),
              const SizedBox(height: 16),
            ],
            // A browser can't see Wi-Fi, Bluetooth or battery: say what it is instead.
            if (kIsWeb) const _BrowserCard() else _DeviceCheckCard(check: app.check),
            const SizedBox(height: 16),
            ShadInput(controller: _name, placeholder: const Text("This phone's name")),
            const SizedBox(height: 14),
            if (!kIsWeb)
              ShadButton(
                width: double.infinity,
                height: 60,
                enabled: !busy,
                leading: const Icon(LucideIcons.scanQrCode, size: 22),
                onPressed: () async {
                  final code = await scanJoinQr(context);
                  if (code == null) return;
                  _join.text = code;
                  await app.join(code, _name.text);
                },
                child: const Text('Scan QR to join', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
            if (app.canCreate && !kIsWeb)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Host the Wi-Fi on this phone', style: HordeType.body),
                      Text(
                        (app.check?.charging ?? false)
                            ? 'No router needed: other phones join from the QR.'
                            : 'Best on a phone that is charging: hosting uses battery.',
                        style: HordeType.meta,
                      ),
                    ]),
                  ),
                  ShadSwitch(
                    value: _hostWifi ?? app.suggestHostWifi,
                    onChanged: busy ? null : (v) => setState(() => _hostWifi = v),
                  ),
                ]),
              ),
            if (app.canCreate) ...[
              const SizedBox(height: 10),
              ShadButton.outline(
                width: double.infinity,
                height: 60,
                enabled: !busy,
                leading: const Icon(LucideIcons.plus, size: 22),
                onPressed: () => app.create(_name.text, hostWifi: !kIsWeb && (_hostWifi ?? app.suggestHostWifi)),
                child: const Text('Start a new horde', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
            ],
            if (app.joinNote.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(app.joinNote, style: HordeType.body),
            ],
            if (!_showPaste)
              ShadButton.link(
                onPressed: () => setState(() => _showPaste = true),
                child: Text('Have a join code? Paste it', style: HordeType.meta.copyWith(color: HordeColors.text)),
              )
            else ...[
              const SizedBox(height: 14),
              ShadInput(
                controller: _join,
                placeholder: const Text('Join code from a horde phone (Invite)'),
                minLines: 2,
                maxLines: 4,
                style: HordeType.meta.copyWith(color: HordeColors.text, fontSize: 15),
              ),
              const SizedBox(height: 10),
              ShadButton.secondary(
                width: double.infinity,
                height: 52,
                enabled: !busy,
                leading: const Icon(LucideIcons.logIn),
                onPressed: () => app.join(_join.text, _name.text),
                child: const Text('Join with this code', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            ],
            if (app.error.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(app.error, style: HordeType.body.copyWith(color: HordeColors.warn)),
            ],
            if (busy) ...[const SizedBox(height: 14), const ShadProgress()],
            const SizedBox(height: 8),
            Text(
              'Nothing is lent until you allow it: camera, mic, location and compute start OFF.',
              style: HordeType.meta,
            ),
            // SOS stands apart: it is not about joining anything.
            if (!kIsWeb) ...[const SizedBox(height: 22), _SosButton(app: app)],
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
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: orange.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: orange.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('In trouble?', style: HordeType.heading.copyWith(fontSize: 17, color: orange)),
          const SizedBox(height: 4),
          Text(
            ble == 'no'
                ? "This phone can't broadcast by Bluetooth, so SOS can't work here."
                : 'SOS makes this phone a beacon rescuers can find, without joining anything.',
            style: HordeType.bodyMuted,
          ),
          const SizedBox(height: 10),
          ShadButton.outline(
            height: 56,
            decoration: ShadDecoration(
              border: ShadBorder.all(color: orange, width: 2, radius: BorderRadius.circular(12)),
            ),
            leading: Icon(LucideIcons.radio, color: orange),
            onPressed: app.starting
                ? null
                : () async {
                    final ok = await showShadDialog<bool>(
                      context: context,
                      builder: (ctx) => ShadDialog.alert(
                        title: const Text('Send SOS?'),
                        description: const Text(
                          'This phone becomes a Bluetooth beacon. Rescuers with HordeOS nearby '
                          'can find it and read your message, name and last location. No Wi-Fi or internet needed.',
                        ),
                        actions: [
                          ShadButton.outline(
                            child: const Text('Cancel'),
                            onPressed: () => Navigator.of(ctx).pop(false),
                          ),
                          ShadButton(child: const Text('Start SOS'), onPressed: () => Navigator.of(ctx).pop(true)),
                        ],
                      ),
                    );
                    if (ok == true) {
                      if (ble == 'off') await Ble.requestEnable();
                      await app.startSos('Need help');
                    }
                  },
            child: Text(
              'SOS · I need help',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: orange),
            ),
          ),
          if (ble != 'no') ...[const SizedBox(height: 10), FallCheckRow(app: app)],
        ],
      ),
    );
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
    // Only "Ready" or what is missing; details (IP, advertising support) go to the log.
    final missing = c == null
        ? 'Checking…'
        : onWifi
        ? (c.ble == 'off' ? 'Bluetooth is off (SOS turns it on)' : '')
        : "Connect to the horde's Wi-Fi or hotspot (no internet needed)";
    final ready = c != null && onWifi;
    final statusColor = c == null ? HordeColors.muted : (ready ? HordeColors.ok : HordeColors.warn);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: HordeColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HordeColors.border),
      ),
      child: Row(
        children: [
          Icon(ready ? LucideIcons.circleCheck : LucideIcons.circleAlert, color: statusColor, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              ready ? 'Ready' : missing,
              style: HordeType.body.copyWith(
                color: ready ? HordeColors.ok : HordeColors.text,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (ready && missing.isNotEmpty)
            Flexible(
              child: Text(missing, style: HordeType.meta, textAlign: TextAlign.end),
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Browser', style: HordeType.body.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(
            'Joins a horde to watch and command it (Console, Findings). It lends nothing. '
            "Easiest: point the iPhone Camera at a horde phone's invite QR.",
            style: HordeType.bodyMuted,
          ),
        ],
      ),
    );
  }
}
