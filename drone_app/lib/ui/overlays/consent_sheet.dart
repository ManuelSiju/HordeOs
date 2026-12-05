// Consent sheet (DEVELOPMENT_NOTES.md section 9 overlay 1): what this phone lends.
// Every toggle starts OFF on a new device. Turning one off stops the tools that
// use it at once and hands their tasks back to the leader (Drone.setConsent).
// Copy from prototype v1.2. Bluetooth and SMS are for the Beacon mission (rescuers,
// Gateway); the SMS number is set here, on the phone whose SIM sends it.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../app_state.dart';
import '../theme.dart';
import '../widgets/ok_prompt.dart' show FallCheckRow;

const consentRows = [
  ('camera', 'Camera', 'Spot people for the horde'),
  (
    'mic',
    'Microphone',
    'Hears "help", whistles, knocks · audio stays here',
  ),
  ('compute', 'Processing', 'Run AI for other phones'),
  ('location', 'Location', 'Radar + where findings happened'),
  (
    'internet',
    'Internet sharing',
    'Send messages out when online',
  ),
  (
    'share_frames',
    'Send camera frames',
    'Let a faster phone process frames',
  ),
  ('bluetooth', 'Bluetooth', 'Find SOS phones nearby'),
  ('sms', 'Send SMS', 'Text SOS out from this SIM'),
];

Future<void> showConsentSheet(
  BuildContext context,
  AppState app,
) => showShadSheet<void>(
  context: context,
  side: ShadSheetSide.bottom,
  builder: (ctx) => ListenableBuilder(
    listenable: app,
    builder: (ctx, _) {
      final consent = app.drone?.profile.consent ?? const <String, bool>{};
      final on = consentRows.where((r) => consent[r.$1] == true).length;
      return ShadSheet(
        title: Text('What this phone lends', style: HordeType.heading),
        description: Text(
          'All off until you turn it on.',
          style: HordeType.bodyMuted,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.62,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (key, label, desc) in consentRows)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                      decoration: BoxDecoration(
                        color: HordeColors.background,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: HordeColors.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  label,
                                  style: HordeType.body.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  desc,
                                  style: HordeType.bodyMuted.copyWith(
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          ShadSwitch(
                            value: consent[key] == true,
                            onChanged: (v) => app.setConsent(key, v),
                          ),
                        ],
                      ),
                    ),
                  if (consent['location'] == true) _PlaceLabel(app: app),
                  if (consent['sms'] == true) _SmsNumber(app: app),
                  const SizedBox(height: 4),
                  Text(
                    on == 0
                        ? 'Lending nothing'
                        : 'Lending $on of ${consentRows.length}',
                    style: HordeType.meta.copyWith(
                      color: on == 0 ? HordeColors.muted : HordeColors.ok,
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Not lent to anyone: a safety net for this phone's owner.
                  Text('FOR YOU', style: HordeType.label),
                  const SizedBox(height: 6),
                  FallCheckRow(app: app),
                  const SizedBox(height: 10),
                  const _PrivacyPolicy(),
                ],
              ),
            ),
          ),
        ),
      );
    },
  ),
);

/// Where the Gateway sends SOS by SMS. Kept on this phone only.
class _SmsNumber extends StatefulWidget {
  const _SmsNumber({required this.app});
  final AppState app;

  @override
  State<_SmsNumber> createState() => _SmsNumberState();
}

class _SmsNumberState extends State<_SmsNumber> {
  late final TextEditingController _c = TextEditingController(
    text: widget.app.smsNumber,
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ShadInput(
        controller: _c,
        keyboardType: TextInputType.phone,
        placeholder: const Text('Send SOS by SMS to (phone number)'),
        onChanged: widget.app.setSmsNumber,
      ),
    );
  }
}

/// Owner's name for where this phone stands ("North gate"): shown with what its
/// camera sees (sighting location, item 12).
class _PlaceLabel extends StatefulWidget {
  const _PlaceLabel({required this.app});
  final AppState app;

  @override
  State<_PlaceLabel> createState() => _PlaceLabelState();
}

class _PlaceLabelState extends State<_PlaceLabel> {
  late final TextEditingController _c = TextEditingController(text: widget.app.placeLabel);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ShadInput(
        controller: _c,
        maxLength: 24,
        placeholder: const Text('Where is this phone? e.g. North gate'),
        onChanged: widget.app.setPlaceLabel,
      ),
    );
  }
}

/// "Privacy policy" link that unfolds the bundled policy as plain text
/// (markdown headings in bold, table rows as "a: b"; separator rows dropped).
class _PrivacyPolicy extends StatefulWidget {
  const _PrivacyPolicy();

  @override
  State<_PrivacyPolicy> createState() => _PrivacyPolicyState();
}

class _PrivacyPolicyState extends State<_PrivacyPolicy> {
  Future<String>? _text;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ShadButton.link(
          padding: EdgeInsets.zero,
          onPressed: () => setState(() => _text = _text == null ? rootBundle.loadString(privacyAsset) : null),
          child: Text(_text == null ? 'Privacy policy' : 'Hide privacy policy'),
        ),
        if (_text != null)
          FutureBuilder<String>(
            future: _text,
            builder: (ctx, snap) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [for (final line in policyLines(snap.data ?? '')) line],
            ),
          ),
      ],
    );
  }
}

/// Markdown -> simple text widgets (no markdown package needed).
List<Widget> policyLines(String md) {
  final out = <Widget>[];
  for (var line in md.split('\n')) {
    line = line.trim();
    if (line.isEmpty || RegExp(r'^\|[-| ]+\|$').hasMatch(line)) continue;
    line = line.replaceAll('**', '').replaceAll('`', '');
    if (line.startsWith('#')) {
      out.add(Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 2),
        child: Text(line.replaceFirst(RegExp(r'^#+\s*'), ''), style: HordeType.body.copyWith(fontWeight: FontWeight.w600)),
      ));
    } else {
      if (line.startsWith('|')) {
        final cells = line.split('|').map((c) => c.trim()).where((c) => c.isNotEmpty).toList();
        line = cells.length > 1 ? '${cells.first}: ${cells.skip(1).join(' ')}' : cells.join();
      }
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(line, style: HordeType.bodyMuted.copyWith(fontSize: 14)),
      ));
    }
  }
  return out;
}
