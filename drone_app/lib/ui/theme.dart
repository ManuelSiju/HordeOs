// Dark mission-control theme. One accent per role (CLAUDE.md section 9).
// Sizes: role name >= 32, numbers >= 24, nothing under 16 on phones.

import 'package:flutter/material.dart';

class HordeColors {
  static const background = Color(0xFF0B0E14);
  static const surface = Color(0xFF151A23);
  static const surfaceHigh = Color(0xFF1E2531);
  static const text = Color(0xFFE6EAF2);
  static const muted = Color(0xFF9AA4B5);

  static const brain = Color(0xFF9B6BFF);
  static const eyes = Color(0xFF22D3EE);
  static const ears = Color(0xFFF5A524);
  static const gateway = Color(0xFF34D399);
  static const relay = Color(0xFF8B95A5);
  static const sentinel = Color(0xFF14B8A6);
  static const commander = Color(0xFFFFFFFF);
  static const beacon = Color(0xFFFF6B1A); // SOS phone; distinct from Ears amber
  static const leader = Color(0xFFFFC53D); // gold crown
  static const drone = Color(0xFF6E8BFF); // M1: no task role yet

  static const ok = Color(0xFF34D399);
  static const warn = Color(0xFFF5A524);
  static const alert = Color(0xFFFF5C5C);

  static Color role(String role) => switch (role) {
        'leader' => leader,
        'brain' => brain,
        'eyes' => eyes,
        'ears' => ears,
        'gateway' => gateway,
        'relay' => relay,
        'sentinel' => sentinel,
        'commander' => commander,
        'beacon' => beacon,
        _ => drone,
      };

  static Color status(String status) => switch (status) {
        'alive' => ok,
        'suspect' => warn,
        _ => relay,
      };
}

ThemeData hordeTheme() {
  const base = TextStyle(color: HordeColors.text, fontSize: 16);
  return ThemeData(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: HordeColors.background,
    colorScheme: const ColorScheme.dark(
      primary: HordeColors.drone,
      secondary: HordeColors.leader,
      surface: HordeColors.surface,
      error: HordeColors.alert,
    ),
    cardTheme: const CardThemeData(color: HordeColors.surface, margin: EdgeInsets.symmetric(vertical: 6)),
    textTheme: TextTheme(
      displaySmall: base.copyWith(fontSize: 36, fontWeight: FontWeight.w800, letterSpacing: 1.5),
      headlineSmall: base.copyWith(fontSize: 24, fontWeight: FontWeight.w700),
      titleMedium: base.copyWith(fontSize: 18, fontWeight: FontWeight.w600),
      bodyLarge: base,
      bodyMedium: base,
      bodySmall: base.copyWith(color: HordeColors.muted),
      labelLarge: base.copyWith(fontWeight: FontWeight.w600),
      labelMedium: base.copyWith(color: HordeColors.muted),
      labelSmall: base.copyWith(color: HordeColors.muted),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: HordeColors.surfaceHigh,
      border: OutlineInputBorder(borderSide: BorderSide.none, borderRadius: BorderRadius.all(Radius.circular(12))),
      labelStyle: TextStyle(fontSize: 16, color: HordeColors.muted),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(56),
        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
  );
}
