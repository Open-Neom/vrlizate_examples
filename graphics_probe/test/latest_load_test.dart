import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphics_probe/latest_load.dart';

void main() {
  test(
    'stale completion is disposed and cannot replace newer applied labels',
    () async {
      final disposed = <String>[], retired = <String>[];
      final load = LatestLoad<String>(
        disposeValue: disposed.add,
        retireValue: retired.add,
        changed: () {},
      );
      final first = Completer<String>(), second = Completer<String>();
      final a = load.reload(() => first.future);
      final b = load.reload(() => second.future);
      second.complete('new-case');
      expect(await b, isTrue);
      first.complete('stale-case');
      expect(await a, isFalse);
      expect(load.value, 'new-case');
      expect(disposed, ['stale-case']);
      expect(retired, isEmpty);
      load.close();
      expect(disposed, ['stale-case', 'new-case']);
    },
  );
  test('failed reload preserves applied data and label together', () async {
    final load = LatestLoad<String>(
      disposeValue: (_) {},
      retireValue: (_) {},
      changed: () {},
    );
    await load.reload(() async => 'verified-case');
    expect(
      await load.reload(
        () async => throw const FormatException('SHA mismatch'),
      ),
      isFalse,
    );
    expect(load.value, 'verified-case');
    expect(load.error, isFormatException);
    expect(load.busy, isFalse);
    load.close();
  });
  test('close during import disposes late scenes exactly once', () async {
    final disposed = <String>[];
    final load = LatestLoad<String>(
      disposeValue: disposed.add,
      retireValue: (_) {},
      changed: () {},
    );
    final pending = Completer<String>();
    final operation = load.reload(() => pending.future);
    load.close();
    load.close();
    pending.complete('late');
    expect(await operation, isFalse);
    expect(disposed, ['late']);
    expect(load.value, isNull);
  });
  test(
    'old scene retirement happens after applied-value notification',
    () async {
      final events = <String>[];
      late LatestLoad<String> load;
      load = LatestLoad<String>(
        disposeValue: (_) {},
        retireValue: (old) => events.add('retire:$old/current:${load.value}'),
        changed: () => events.add('change:${load.value}'),
      );
      await load.reload(() async => 'a');
      events.clear();
      await load.reload(() async => 'b');
      expect(events, ['change:a', 'change:b', 'retire:a/current:b']);
      load.close();
    },
  );
}
