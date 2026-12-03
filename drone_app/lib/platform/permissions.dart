// Android allows one runtime-permission request at a time ("A request for
// permissions is already running"). Every request in the app goes through this
// queue: the Consent sheet, the Bluetooth scan and the Gateway's SMS.

import 'package:permission_handler/permission_handler.dart';

Future<void> _queue = Future.value();

Future<Map<Permission, PermissionStatus>> requestQueued(List<Permission> wanted) {
  final f = _queue.then((_) => wanted.request());
  _queue = f.then((_) {}, onError: (_) {});
  return f;
}
