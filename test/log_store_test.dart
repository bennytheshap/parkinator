import 'package:flutter_test/flutter_test.dart';
import 'package:parkinator/inspector/log_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LogStore', () {
    test('add appends the raw line verbatim and lines reflects it', () {
      final store = LogStore();
      expect(store.lines, isEmpty);
      store.add('hello world');
      expect(store.lines, ['hello world']);
      store.add('second');
      expect(store.lines, ['hello world', 'second']);
    });

    test('addBridgeMessage appends exactly one line containing the raw message',
        () {
      final store = LogStore();
      const raw = '{"event":"test"}';
      store.addBridgeMessage(raw);
      expect(store.lines.length, 1);
      expect(store.lines.single, contains(raw));
      // Verify a timestamp was prepended (HH:MM:SS pattern).
      expect(RegExp(r'^\d{2}:\d{2}:\d{2}  ').hasMatch(store.lines.single),
          isTrue);
    });

    test('clear empties the list', () {
      final store = LogStore();
      store.add('a');
      store.add('b');
      expect(store.lines.length, 2);
      store.clear();
      expect(store.lines, isEmpty);
      expect(store.all, isEmpty);
    });

    test('all returns the lines joined by newline', () {
      final store = LogStore();
      store.add('first');
      store.add('second');
      store.add('third');
      expect(store.all, 'first\nsecond\nthird');
    });

    test('copyAll returns the same text as all and does not throw',
        () async {
      final store = LogStore();
      store.add('alpha');
      store.add('beta');
      final copied = await store.copyAll();
      expect(copied, store.all);
      expect(copied, 'alpha\nbeta');
    });

    test('notifyListeners fires on add', () {
      final store = LogStore();
      var count = 0;
      store.addListener(() => count++);
      expect(count, 0);
      store.add('boom');
      expect(count, 1);
      store.add('again');
      expect(count, 2);
    });
  });
}
