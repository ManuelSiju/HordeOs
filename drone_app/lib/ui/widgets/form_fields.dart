// Generic form fields for mission inputs (CLAUDE.md section 9: photo, text,
// number). The Mission launcher renders a mission's `inputs` with these, so a
// new mission needs no new screen.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/missions.dart';
import '../theme.dart';

class MissionInputField extends StatelessWidget {
  const MissionInputField({super.key, required this.input, required this.value, required this.onChanged});

  final MissionInput input;
  final Object? value;
  final ValueChanged<Object?> onChanged;

  @override
  Widget build(BuildContext context) {
    final label = Text('${input.label}${input.required ? ' *' : ''}', style: HordeType.meta);
    final Widget field = switch (input.type) {
      'number' => NumberField(input: input, onChanged: onChanged),
      'photo' => PhotoField(onChanged: onChanged),
      _ => TextInputField(input: input, onChanged: onChanged),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [label, const SizedBox(height: 4), field]);
  }
}

class TextInputField extends StatelessWidget {
  const TextInputField({super.key, required this.input, required this.onChanged});
  final MissionInput input;
  final ValueChanged<Object?> onChanged;

  @override
  Widget build(BuildContext context) => ShadInput(
        initialValue: input.defaultValue?.toString(),
        onChanged: (v) => onChanged(v.trim().isEmpty ? null : v.trim()),
      );
}

/// Integers only (signed JSON carries no floats, CLAUDE.md D2); clamped to min/max.
class NumberField extends StatelessWidget {
  const NumberField({super.key, required this.input, required this.onChanged});
  final MissionInput input;
  final ValueChanged<Object?> onChanged;

  @override
  Widget build(BuildContext context) => ShadInput(
        initialValue: input.defaultValue?.toString(),
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        placeholder: Text([
          if (input.min != null) 'min ${input.min}',
          if (input.max != null) 'max ${input.max}',
        ].join(' · ')),
        onChanged: (v) {
          var n = int.tryParse(v);
          if (n != null && input.min != null && n < input.min!) n = input.min!.toInt();
          if (n != null && input.max != null && n > input.max!) n = input.max!.toInt();
          onChanged(n);
        },
      );
}

/// Photo input (Seek): take or choose a photo, scaled down on the device to
/// <= 400 px JPEG so it fits one signed message (JSON <= 64 KB). The value is
/// base64; the leader keeps it out of `state` (core/secrets.dart).
class PhotoField extends StatefulWidget {
  const PhotoField({super.key, required this.onChanged});
  final ValueChanged<Object?> onChanged;

  @override
  State<PhotoField> createState() => _PhotoFieldState();
}

class _PhotoFieldState extends State<PhotoField> {
  Uint8List? _jpeg;
  String _note = '';

  static const int maxB64 = 48000; // leaves room for the envelope under the 64 KB limit

  Future<void> _pick(ImageSource src) async {
    try {
      final x = await ImagePicker().pickImage(source: src, maxWidth: 400, maxHeight: 400, imageQuality: 65);
      if (x == null) return;
      final bytes = await x.readAsBytes();
      final b64 = base64.encode(bytes);
      if (b64.length > maxB64) {
        setState(() => _note = 'Photo too large (${bytes.length ~/ 1024} KB): pick a smaller one');
        widget.onChanged(null);
        return;
      }
      setState(() {
        _jpeg = bytes;
        _note = '${bytes.length ~/ 1024} KB · stays on this device after the Brain makes the face code';
      });
      widget.onChanged(b64);
    } catch (e) {
      setState(() => _note = 'Could not open the photo: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Container(
          width: 72,
          height: 72,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: HordeColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HordeColors.borderStrong),
          ),
          child: _jpeg == null
              ? const Icon(LucideIcons.user, color: HordeColors.muted)
              : Image.memory(_jpeg!, fit: BoxFit.cover),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ShadButton.outline(
              onPressed: () => _pick(ImageSource.camera),
              leading: const Icon(LucideIcons.camera, size: 16),
              child: const Text('Take photo'),
            ),
            ShadButton.outline(
              onPressed: () => _pick(ImageSource.gallery),
              leading: const Icon(LucideIcons.image, size: 16),
              child: const Text('Choose photo'),
            ),
          ]),
        ),
      ]),
      if (_note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_note, style: HordeType.meta)),
    ]);
  }
}
