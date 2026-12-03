// Self profile: the capability manifest this drone publishes.
// Platform code (lib/platform/) subclasses this and fills in live values.

import 'envelope.dart' show protocolVersion;

class Profile {
  Profile(this.name, {this.platform = 'android', this.leaderEligible = true});

  String name;
  String platform; // android | linux | web | python | esp32
  bool leaderEligible;
  List<String> tools = []; // M2 adds real tools
  Map<String, Object?> hw = {'ram_gb': 0, 'cores': 0, 'camera': false, 'mic': false, 'gps': false};
  // Consent defaults OFF for a new device (privacy rule).
  Map<String, bool> consent = {
    for (final k in ['camera', 'mic', 'location', 'compute', 'internet', 'share_frames', 'bluetooth', 'sms']) k: false,
  };
  Map<String, Object?> live = {
    'battery': 100,
    'charging': true,
    'thermal': 'none',
    'load_pct': 0,
    'infer_ms': 1000,
    'link': 50,
    'bench': 'none',
  };

  /// Re-read live values (battery, signal...). Called every few seconds.
  Future<void> refresh() async {}

  Map<String, Object?> manifest(String droneId) => {
        'id': droneId,
        'name': name,
        'platform': platform,
        'v': protocolVersion,
        'tools': List<String>.from(tools),
        'hw': Map<String, Object?>.from(hw),
        'live': Map<String, Object?>.from(live),
        'consent': Map<String, Object?>.from(consent),
        'leader_eligible': leaderEligible,
      };
}
