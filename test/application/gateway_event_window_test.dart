import 'dart:async';

import 'package:codepet_remote/application/errors/application_failures.dart';
import 'package:codepet_remote/application/sync/gateway_event_window.dart';
import 'package:codepet_remote/core/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

GatewayEvent event(String cursor) =>
    UnknownGatewayEvent(eventCursor: cursor, name: 'test', payload: const {});

void main() {
  late StreamController<GatewayEvent> events;
  late GatewayEventWindow window;
  setUp(() {
    events = StreamController<GatewayEvent>.broadcast(sync: true);
    window = GatewayEventWindow.forStream('opaque-start', events.stream);
  });
  tearDown(() async {
    await window.close();
    await events.close();
  });

  test('response can arrive before its exact event boundary', () async {
    var synchronized = false;
    final ready = window
        .waitForSnapshot(
          baselineCursor: 'opaque-start',
          snapshotCursor: 'opaque-boundary',
        )
        .then((_) => synchronized = true);
    events.add(event('opaque-prefix'));
    await Future<void>.value();
    expect(synchronized, isFalse);
    events.add(event('opaque-boundary'));
    events.add(event('opaque-after'));
    events.add(event('opaque-after'));
    await ready;
    final applied = <String>[];
    window.install(
      baselineCursor: 'opaque-start',
      snapshotCursor: 'opaque-boundary',
      onEvent: (event) => applied.add(event.eventCursor),
    );
    expect(applied, ['opaque-after']);
    events.add(event('opaque-live'));
    expect(applied, ['opaque-after', 'opaque-live']);
    events.add(event('opaque-boundary'));
    expect(applied, ['opaque-after', 'opaque-live']);
  });

  test('an already buffered boundary does not need a delay', () async {
    events.add(event('buffered'));
    await window.waitForSnapshot(
      baselineCursor: 'opaque-start',
      snapshotCursor: 'buffered',
      timeout: Duration.zero,
    );
    await window.waitForSnapshot(
      baselineCursor: 'opaque-start',
      snapshotCursor: 'opaque-start',
      timeout: Duration.zero,
    );
  });

  test(
    'a genuinely missing cursor times out instead of applying an unsafe suffix',
    () async {
      events.add(event('unrelated'));
      await expectLater(
        window.waitForSnapshot(
          baselineCursor: 'opaque-start',
          snapshotCursor: 'missing',
          timeout: Duration.zero,
        ),
        throwsA(isA<GatewayCursorGapException>()),
      );
      expect(
        () => window.install(
          baselineCursor: 'opaque-start',
          snapshotCursor: 'missing',
          onEvent: (_) {},
        ),
        throwsA(isA<GatewayCursorGapException>()),
      );
    },
  );

  test('closing a window cancels its pending synchronization', () async {
    final failed = expectLater(
      window.waitForSnapshot(
        baselineCursor: 'opaque-start',
        snapshotCursor: 'missing',
      ),
      throwsA(isA<GatewayCursorGapException>()),
    );
    await window.close();
    await failed;
  });

  test(
    'stream errors interrupt synchronization with the original error',
    () async {
      final error = StateError('connection lost');
      final failed = expectLater(
        window.waitForSnapshot(
          baselineCursor: 'opaque-start',
          snapshotCursor: 'missing',
        ),
        throwsA(same(error)),
      );
      events.addError(error);
      await failed;
    },
  );

  test('stream completion interrupts synchronization', () async {
    final failed = expectLater(
      window.waitForSnapshot(
        baselineCursor: 'opaque-start',
        snapshotCursor: 'missing',
      ),
      throwsA(isA<GatewayCursorGapException>()),
    );
    await events.close();
    await failed;
  });
}
