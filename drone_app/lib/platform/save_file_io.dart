import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Writes [text] to `<app external files>/reports/<name>` and returns the path, or null.
Future<String?> saveTextFile(String name, String text) async {
  try {
    final base = Platform.isAndroid ? await getExternalStorageDirectory() : await getApplicationDocumentsDirectory();
    if (base == null) return null;
    final dir = Directory('${base.path}/reports');
    await dir.create(recursive: true);
    final f = File('${dir.path}/$name');
    await f.writeAsString(text);
    return f.path;
  } catch (_) {
    return null;
  }
}
