import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Captured bridge messages, formatted as plain-text log lines.
///
/// A [ChangeNotifier] so the log panel can rebuild on new entries.
class LogStore extends ChangeNotifier {
  final List<String> _lines = [];

  List<String> get lines => List.unmodifiable(_lines);

  String get all => _lines.join('\n');

  /// Pretty-prints a JSON bridge message and appends it to the log.
  void addBridgeMessage(String raw) {
    _lines.add(_format(raw));
    notifyListeners();
  }

  void add(String line) {
    _lines.add(line);
    notifyListeners();
  }

  void clear() {
    _lines.clear();
    notifyListeners();
  }

  /// Copies the full log to the clipboard. Returns the text copied.
  Future<String> copyAll() async {
    final text = all;
    await Clipboard.setData(ClipboardData(text: text));
    return text;
  }

  String _format(String raw) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    return '$ts  $raw';
  }
}
