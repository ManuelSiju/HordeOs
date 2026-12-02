// Welcome: create a horde or join one with a join code.

import 'package:flutter/material.dart';

import '../../app_state.dart';
import '../theme.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key, required this.app});
  final AppState app;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  late final TextEditingController _name = TextEditingController(text: widget.app.deviceName);
  final TextEditingController _join = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _join.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 24),
            Text('HordeOS', style: t.displaySmall),
            const SizedBox(height: 4),
            Text('Many devices. One mind.', style: t.titleMedium?.copyWith(color: HordeColors.muted)),
            const SizedBox(height: 32),
            TextField(controller: _name, decoration: const InputDecoration(labelText: 'This device\'s name')),
            const SizedBox(height: 24),
            if (app.canCreate) ...[
              FilledButton.icon(
                onPressed: app.starting ? null : () => app.create(_name.text),
                icon: const Icon(Icons.hub),
                label: const Text('Create a new horde'),
              ),
              const SizedBox(height: 32),
              Text('or join one', style: t.labelMedium, textAlign: TextAlign.center),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _join,
              minLines: 2,
              maxLines: 4,
              style: const TextStyle(fontSize: 16, fontFamily: 'monospace'),
              decoration: const InputDecoration(labelText: 'Join code (hordeos://join?...)'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: app.starting ? null : () => app.join(_join.text, _name.text),
              icon: const Icon(Icons.login),
              label: const Text('Join horde'),
            ),
            if (app.error.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(app.error, style: t.bodyLarge?.copyWith(color: HordeColors.alert)),
            ],
            if (app.starting) ...[
              const SizedBox(height: 24),
              const Center(child: CircularProgressIndicator()),
            ],
            const SizedBox(height: 32),
            Text(
              'Nothing is lent until you allow it: camera, mic, location and compute all start OFF. '
              'Works on local Wi-Fi with no internet.',
              style: t.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
