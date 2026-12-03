// What the Gateway's outbox shows on this phone (filled by sms_tool.dart), and
// the owner's SMS number (set in the Consent sheet). Pure Flutter, every platform.

import 'package:flutter/foundation.dart';

/// One line in the Gateway outbox: what, to where, and its state.
typedef OutboxRow = ({String what, String to, String state});

class SmsView {
  static final ValueNotifier<List<OutboxRow>> outbox = ValueNotifier(const []);

  /// Where this phone's Gateway sends SOS (the owner's choice, kept on this phone).
  static final ValueNotifier<String> number = ValueNotifier('');
}

/// "+91 98xxxxx210" -> "…210": the event log and dashboard never show the full number.
String maskNumber(String n) {
  final d = n.replaceAll(RegExp(r'[^0-9]'), '');
  return d.length <= 3 ? '…' : '…${d.substring(d.length - 3)}';
}
