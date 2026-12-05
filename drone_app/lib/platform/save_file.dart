// Save a text file the owner can find later (mission report export, item 15).
// Android: the app's folder on shared storage (Android/data/dev.hordeos.hordeos/files/reports).
// Browser: not possible here; the Console shows the /report.txt link instead.
export 'save_file_stub.dart' if (dart.library.io) 'save_file_io.dart';
