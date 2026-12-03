import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'app_state.dart';
import 'platform/device_profile.dart' show moveToBack;
import 'ui/screens/console_screen.dart';
import 'ui/screens/drone_screen.dart';
import 'ui/screens/drone_sos.dart';
import 'ui/screens/join_screen.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
        builder: (context, child) => ShadAppBuilder(child: child!),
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
            child: app.sosOn
                ? SosDroneView(app: app)
                : !app.inHorde
                ? JoinScreen(app: app)
                : app.console
                ? ConsoleScreen(app: app)
                : DroneScreen(app: app),
          ),
        ),
      ),
    );
  }
}
