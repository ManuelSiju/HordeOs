// Persistent settings (shared_preferences: Android prefs, Linux file, browser localStorage).
// The mesh key is stored here; it never leaves the device except in the join code.

import 'package:shared_preferences/shared_preferences.dart';

import '../core/drone.dart' show newUuid;
import 'device_profile.dart';

class SavedHorde {
  SavedHorde(this.key, this.seeds);
  final List<int> key;
  final List<String> seeds;
}

class Storage {
  Storage(this._prefs);
  final SharedPreferences _prefs;

  static Future<Storage> open() async => Storage(await SharedPreferences.getInstance());

  /// Returns (drone id, boot count) and bumps the boot count (seq = boot * 2^32 + n).
  (String, int) identity() {
    var id = _prefs.getString('drone_id');
    if (id == null || id.isEmpty) {
      id = newUuid();
      _prefs.setString('drone_id', id);
    }
    final boot = (_prefs.getInt('boot_count') ?? 0) + 1;
    _prefs.setInt('boot_count', boot);
    return (id, boot);
  }

  void saveId(String id) => _prefs.setString('drone_id', id);

  /// Gateway: where SOS messages go by SMS (set on the SIM phone's Consent sheet).
  String get smsNumber => _prefs.getString('sms_number') ?? '';
  set smsNumber(String v) => _prefs.setString('sms_number', v.trim());

  /// "Fall check": ask "Are you OK?" after a fall / long stillness, then auto-SOS. Default off.
  bool get fallCheck => _prefs.getBool('fall_check') ?? false;
  set fallCheck(bool v) => _prefs.setBool('fall_check', v);

  String? get name => _prefs.getString('name');
  set name(String? v) => v == null ? _prefs.remove('name') : _prefs.setString('name', v);

  SavedHorde? get horde {
    final key = _prefs.getString('mesh_key');
    if (key == null) return null;
    return SavedHorde(unb64(key), _prefs.getStringList('seeds') ?? const []);
  }

  void saveHorde(List<int> key, List<String> seeds) {
    _prefs.setString('mesh_key', b64(key));
    _prefs.setStringList('seeds', seeds);
  }

  /// What the owner lends (DEVELOPMENT_NOTES.md privacy: every key OFF until turned on).
  Map<String, bool> get consent {
    final raw = _prefs.getStringList('consent_on') ?? const [];
    return {for (final k in raw) k: true};
  }

  set consent(Map<String, bool> c) =>
      _prefs.setStringList('consent_on', [for (final e in c.entries) if (e.value) e.key]);

  /// Filming profile from `make demo-reset` (D20): no voluntary leader moves, and
  /// (on one phone) the leader pinned here. Kept across restarts so kill tests
  /// come back the same; dropped when the phone leaves the horde.
  /// Owner's name for where this phone is ("North gate"), shown on its sightings.
  String get placeLabel => _prefs.getString('place_label') ?? '';
  set placeLabel(String v) => _prefs.setString('place_label', v);

  /// This phone hosts the horde's own Wi-Fi (LocalOnlyHotspot, item 10).
  bool get hostWifi => _prefs.getBool('host_wifi') ?? false;
  set hostWifi(bool v) => _prefs.setBool('host_wifi', v);

  /// Goal chat: let the optional on-device model read goals (off by default).
  bool get llmIntent => _prefs.getBool('llm_intent') ?? false;
  set llmIntent(bool v) => _prefs.setBool('llm_intent', v);

  bool get demoProfile => _prefs.getBool('demo_profile') ?? false;
  set demoProfile(bool v) => _prefs.setBool('demo_profile', v);
  bool get pinLeader => _prefs.getBool('pin_leader') ?? false;
  set pinLeader(bool v) => _prefs.setBool('pin_leader', v);

  void forgetHorde() {
    _prefs.remove('mesh_key');
    _prefs.remove('seeds');
    _prefs.remove('demo_profile');
    _prefs.remove('pin_leader');
    _prefs.remove('host_wifi');
  }
}
