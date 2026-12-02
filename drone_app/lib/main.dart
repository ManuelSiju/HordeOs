import 'package:flutter/material.dart';

import 'app_state.dart';
import 'ui/screens/drone_screen.dart';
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
    return MaterialApp(
      title: 'HordeOS',
      debugShowCheckedModeBanner: false,
      theme: hordeTheme(),
      home: ListenableBuilder(
        listenable: app,
        builder: (context, _) => app.inHorde ? DroneScreen(app: app) : JoinScreen(app: app),
      ),
    );
  }
}
