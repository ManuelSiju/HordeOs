// Design tokens (docs/DESIGN.md, from the UI/UX prototype v1.1).
// Monochrome zinc base (shadcn/ui dark) + one hue per role. Colour is never the
// only cue: every role also shows its icon and its name.
// Type floor on phones: role name 42, key numbers 32, body 16, metadata 14.

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

class HordeColors {
  // Base (identical to shadcn's zinc dark scheme).
  static const background = Color(0xFF09090B);
  static const surface = Color(0xFF111114);
  static const elevated = Color(0xFF18181B);
  static const border = Color(0xFF27272A);
  static const borderStrong = Color(0xFF3F3F46);
  static const text = Color(0xFFFAFAFA);
  static const muted = Color(0xFFA1A1AA);
  static const subtle = Color(0xFF71717A);
  static const dead = Color(0xFF52525B);

  // Roles.
  static const leader = Color(0xFFFACC15);
  static const brain = Color(0xFFA78BFA);
  static const eyes = Color(0xFF22D3EE);
  static const ears = Color(0xFFF472B6);
  static const gateway = Color(0xFF34D399);
  static const relay = Color(0xFF94A3B8);
  static const sentinel = Color(0xFF60A5FA);
  static const commander = Color(0xFFFAFAFA);
  static const beacon = Color(0xFFFB923C);

  // Status. Alert red is reserved for alerts / findings / destructive actions.
  static const alert = Color(0xFFEF4444);
  static const ok = Color(0xFF34D399);
  static const warn = Color(0xFFF59E0B);

  static Color role(String role) => HordeRole.of(role).color;

  static Color status(String status) => switch (status) {
        'alive' => ok,
        'suspect' => warn,
        _ => dead,
      };
}

/// Name + colour + icon for every role. "standby" = in a horde, no mission yet.
class HordeRole {
  const HordeRole(this.key, this.name, this.color, this.icon, this.desc);
  final String key;
  final String name;
  final Color color;
  final IconData icon;
  final String desc;

  static const all = <String, HordeRole>{
    'leader': HordeRole('leader', 'Leader', HordeColors.leader, LucideIcons.crown, 'Coordinates the horde: hands out work and moves it when a phone fails'),
    'brain': HordeRole('brain', 'Brain', HordeColors.brain, LucideIcons.cpu, 'Runs the AI: looks at camera frames for people or faces'),
    'eyes': HordeRole('eyes', 'Eyes', HordeColors.eyes, LucideIcons.eye, 'Lends its camera: sends frames to the Brain, keeps none'),
    'ears': HordeRole('ears', 'Ears', HordeColors.ears, LucideIcons.mic, 'Listens for calls for help; audio never leaves this phone'),
    'gateway': HordeRole('gateway', 'Gateway', HordeColors.gateway, LucideIcons.globe, 'Gets messages out of the horde by SMS or internet'),
    'relay': HordeRole('relay', 'Relay', HordeColors.relay, LucideIcons.repeat2, 'Low battery: stays in the horde but does no heavy work'),
    'sentinel': HordeRole('sentinel', 'Sentinel', HordeColors.sentinel, LucideIcons.shield, 'A fixed device watching one place'),
    'commander': HordeRole('commander', 'Commander', HordeColors.commander, LucideIcons.terminal, 'The person in charge: sees findings and acts on them'),
    'beacon': HordeRole('beacon', 'Beacon', HordeColors.beacon, LucideIcons.radio, 'Sending an SOS: a Bluetooth signal rescuers can find'),
    'standby': HordeRole('standby', 'Standby', HordeColors.muted, LucideIcons.circleDot, 'In the horde, waiting for a mission'),
  };

  static HordeRole of(String key) => all[key] ?? all['standby']!;

  /// Meanings of mission role labels (missions/*.yaml `label`).
  static const _labelDesc = {'Finder': 'Listens for SOS beacons and guides you to the person'};

  /// A mission may rename a role on the RoleCard (label) and colour it like
  /// another role (hue), e.g. Beacon rescuers = "Finder" in Beacon orange.
  static HordeRole display(String key, {String? label, String? hue}) {
    if (label == null) return of(key);
    final look = of(hue ?? key);
    final desc = _labelDesc[label] ?? of(key).desc;
    return HordeRole(key, label, look.color, look.icon, desc);
  }
}

/// Text styles. Geist / Geist Mono ship inside shadcn_ui (offline, no font download).
class HordeType {
  static const _sans = 'Geist';
  static const _mono = 'GeistMono';
  static const _pkg = 'shadcn_ui';

  static const roleName = TextStyle(
      fontFamily: _sans, package: _pkg, fontSize: 42, fontWeight: FontWeight.w800, height: 1.0, letterSpacing: -0.8);
  static const keyNumber = TextStyle(
      fontFamily: _mono,
      package: _pkg,
      fontSize: 32,
      fontWeight: FontWeight.w700,
      height: 1.0,
      color: HordeColors.text,
      fontFeatures: [FontFeature.tabularFigures()]);
  static const title = TextStyle(
      fontFamily: _sans, package: _pkg, fontSize: 28, fontWeight: FontWeight.w700, height: 1.15, letterSpacing: -0.5);
  static const heading = TextStyle(
      fontFamily: _sans, package: _pkg, fontSize: 18, fontWeight: FontWeight.w700, color: HordeColors.text);
  static const body = TextStyle(fontFamily: _sans, package: _pkg, fontSize: 16, color: HordeColors.text, height: 1.35);
  static const bodyMuted = TextStyle(fontFamily: _sans, package: _pkg, fontSize: 16, color: HordeColors.muted, height: 1.35);
  static const meta = TextStyle(fontFamily: _mono, package: _pkg, fontSize: 14, color: HordeColors.muted, height: 1.3);
  static const label = TextStyle(
      fontFamily: _mono, package: _pkg, fontSize: 14, color: HordeColors.muted, letterSpacing: 0.8, height: 1.2);
}

ShadThemeData hordeShadTheme() => ShadThemeData(
      brightness: Brightness.dark,
      colorScheme: const ShadZincColorScheme.dark(
        card: HordeColors.surface,
        popover: HordeColors.elevated,
        destructive: HordeColors.alert,
      ),
      radius: const BorderRadius.all(Radius.circular(12)),
    );

/// Material theme for the few Material widgets left (Scaffold, SnackBar fallback).
ThemeData hordeTheme() => ThemeData(
      brightness: Brightness.dark,
      fontFamily: 'packages/shadcn_ui/Geist',
      scaffoldBackgroundColor: HordeColors.background,
      colorScheme: const ColorScheme.dark(
        primary: HordeColors.text,
        onPrimary: HordeColors.background,
        surface: HordeColors.surface,
        error: HordeColors.alert,
      ),
    );
