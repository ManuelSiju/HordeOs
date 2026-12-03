// Join-by-QR (part of the Join screen): full-screen camera that reads the QR
// from another phone's Invite sheet. Returns the hordeos://join string as soon
// as one parses (right mesh id for its key); anything else is ignored with a
// hint. Android only: mobile_scanner's web build loads a JS decoder from a CDN,
// which an offline horde can't reach, so the web build keeps "paste code".

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/crypto.dart';
import '../theme.dart';

Future<String?> scanJoinQr(BuildContext context) =>
    Navigator.of(context).push<String>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _QrScanner()));

class _QrScanner extends StatefulWidget {
  const _QrScanner();

  @override
  State<_QrScanner> createState() => _QrScannerState();
}

class _QrScannerState extends State<_QrScanner> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  String _hint = 'Point at the QR on a horde phone (its Invite sheet).';
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw == null) continue;
      try {
        parseJoinString(raw); // validates key + mesh id
        _done = true;
        Navigator.of(context).pop(raw);
        return;
      } on FormatException {
        setState(() => _hint = "That QR isn't a HordeOS join code.");
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        MobileScanner(
          controller: _controller,
          onDetect: _onDetect,
          errorBuilder: (ctx, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Camera unavailable (${error.errorCode.name}). Paste the join code instead.',
                  textAlign: TextAlign.center, style: HordeType.body.copyWith(color: HordeColors.warn)),
            ),
          ),
        ),
        // Square guide in the middle of the camera view.
        Center(
          child: Container(
            width: 260,
            height: 260,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white, width: 3),
              borderRadius: BorderRadius.circular(20),
            ),
          ),
        ),
        SafeArea(
          child: Column(children: [
            Row(children: [
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(LucideIcons.x, color: Colors.white, size: 28),
              ),
              Text('Scan join QR', style: HordeType.heading.copyWith(color: Colors.white)),
            ]),
            const Spacer(),
            Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(12)),
              child: Text(_hint, textAlign: TextAlign.center, style: HordeType.body.copyWith(color: Colors.white)),
            ),
          ]),
        ),
      ]),
    );
  }
}
