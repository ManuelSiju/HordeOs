import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'app_state.dart';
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
          builder: (context, _) => app.sosOn
              ? SosDroneView(app: app)
              : !app.inHorde
              ? JoinScreen(app: app)
              : app.console
                  ? ConsoleScreen(app: app)
                  : DroneScreen(app: app),
        ),
      ),
    );
  }
}
