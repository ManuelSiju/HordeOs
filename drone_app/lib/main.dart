import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'app_state.dart';
import 'platform/device_profile.dart' show moveToBack, reportCrash;
import 'ui/overlays/note_sheet.dart';
import 'ui/screens/console_screen.dart';
import 'ui/screens/drone_screen.dart';
import 'ui/screens/drone_sos.dart';
import 'ui/screens/join_screen.dart';
import 'ui/theme.dart';
import 'ui/widgets/ok_prompt.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Every uncaught error goes to the per-device crash.log (make soak reads it).
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    reportCrash('flutter error', details.exception, details.stack);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    reportCrash('uncaught dart error', error, stack);
    return true; // handled: keep the drone running
  };
  final app = AppState();
  runApp(HordeApp(app: app));
  app.init();
}

class HordeApp extends StatelessWidget {
  const HordeApp({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    // shadcn_ui theme + Material for Scaffold/SelectableText; ShadAppBuilder adds the toaster.
    return ShadApp.custom(
      themeMode: ThemeMode.dark,
      darkTheme: hordeShadTheme(),
      appBuilder: (context) => MaterialApp(
        title: 'HordeOS',
        debugShowCheckedModeBanner: false,
        theme: hordeTheme(),
        // Every touch counts as "a person is using this phone" (leader score, D16).
        builder: (context, child) => Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => app.touched(),
          child: ShadAppBuilder(child: child!),
        ),
        home: ListenableBuilder(
          listenable: app,
          // System Back: Console -> Drone screen; on a root screen the app is
          // hidden, never closed (closing would stop the drone or the SOS UI).
          builder: (context, _) => PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              if (app.console && !app.sosOn) {
                app.showConsole(false);
              } else {
                moveToBack();
              }
            },
            child: Stack(children: [
              Positioned.fill(
                child: app.sosOn
                    ? SosDroneView(app: app)
                    : !app.inHorde
                    ? JoinScreen(app: app)
                    : app.console
                    ? ConsoleScreen(app: app)
                    : DroneScreen(app: app),
              ),
              // Fall check: "Are you OK?" covers whatever screen is showing.
              if (app.okReason.isNotEmpty) Positioned.fill(child: OkPrompt(app: app)),
              // Horde message: a pop-up over any screen until OK.
              ValueListenableBuilder<(String, String)?>(
                valueListenable: app.note,
                builder: (context, n, _) => n == null
                    ? const SizedBox.shrink()
                    : Positioned.fill(child: NoteBanner(from: n.$1, text: n.$2, onClose: () => app.note.value = null)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
