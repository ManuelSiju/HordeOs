// Consent sheet (CLAUDE.md section 9 overlay 1): what this phone lends.
// Every toggle starts OFF on a new device. Turning one off stops the tools that
// use it at once and hands their tasks back to the leader (Drone.setConsent).
// Copy from prototype v1.2. Bluetooth and SMS are for the Beacon mission (rescuers,
// Gateway); the SMS number is set here, on the phone whose SIM sends it.

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../app_state.dart';
import '../theme.dart';
import '../widgets/ok_prompt.dart' show FallCheckRow;

const consentRows = [
  ('camera', 'Camera', 'Lets the horde use this camera'),
  (
    'mic',
    'Microphone',
    'Listens for "help", whistles and knocking; audio never leaves the phone',
  ),
  ('compute', 'Processing', 'Runs AI work for other phones'),
  ('location', 'Location', 'Shows this phone on the horde radar and adds its location to findings'),
  (
    'internet',
    'Internet sharing',
    'Sends messages out if this phone has signal',
  ),
  (
    'share_frames',
    'Send camera frames',
    'If this phone is too slow, a stronger phone may process its frames',
  ),
  ('bluetooth', 'Bluetooth', 'Finds SOS phones nearby (Beacon mission)'),
  ('sms', 'Send SMS', 'Sends SOS messages out from this SIM (Gateway)'),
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
          'Nothing is shared until you turn it on. Turn anything off at any time to stop lending it.',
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
