// Generic form fields for mission inputs (CLAUDE.md section 9: photo, text,
// number). The Mission launcher renders a mission's `inputs` with these, so a
// new mission needs no new screen.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
      'photo' => const PhotoField(),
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

/// Photo input arrives with the Seek mission (M3); until then it says so.
class PhotoField extends StatelessWidget {
  const PhotoField({super.key});

  @override
  Widget build(BuildContext context) => Container(
        height: 72,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: HordeColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: HordeColors.borderStrong),
        ),
        child: Text('Photo input arrives with Seek', style: HordeType.meta),
      );
}
