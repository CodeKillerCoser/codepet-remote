import 'dart:async';
import 'dart:collection';

import '../../core/domain/models.dart';
import '../errors/application_failures.dart';

/// Buffers subscribed events while an application snapshot is loading, then
/// installs an exact cursor fence before delivering live updates.
class GatewayEventWindow {
  GatewayEventWindow._(this.startCursor, Stream<GatewayEvent> events) {
    _subscription = events.listen(
      (event) {
        if (_onEvent == null) {
          if (event is GatewayHistoryGapEvent && startCursor != null) {
            const gap = GatewayCursorGapException('Event history expired during snapshot loading');
            _buffer.clear();
            _errors.add((gap, StackTrace.current));
            _completeWait(gap);
            return;
          }
          if (_errors.isNotEmpty) return;
          _buffer.add(event);
          if (event.eventCursor == _waitingCursor) _completeWait();
        } else {
          _deliver(event);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (_onEvent == null) {
          _errors.add((error, stack));
          _completeWait(error, stack);
        } else {
          _onError?.call(error, stack);
        }
      },
      onDone: () {
        _closed = true;
        _completeWait(
          const GatewayCursorGapException(
            'Event stream closed before snapshot synchronization',
          ),
        );
      },
    );
  }

  factory GatewayEventWindow.forStream(
    String? startCursor,
    Stream<GatewayEvent> events,
  ) => GatewayEventWindow._(startCursor, events);

  final String? startCursor;
  final List<GatewayEvent> _buffer = [];
  final List<(Object, StackTrace)> _errors = [];
  final _BoundedCursorSet _delivered = _BoundedCursorSet();
  late final StreamSubscription<GatewayEvent> _subscription;
  void Function(GatewayEvent)? _onEvent;
  void Function(Object, StackTrace)? _onError;
  bool _closed = false;
  String? _waitingCursor;
  Completer<void>? _waiter;

  /// A response and its preceding events can be queued by different Host tasks.
  /// Wait for the exact opaque boundary; never infer order from cursor text.
  Future<void> waitForSnapshot({
    required String baselineCursor,
    required String snapshotCursor,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (_closed) {
      throw const GatewayCursorGapException('Event window is closed');
    }
    if (_errors.isNotEmpty) {
      Error.throwWithStackTrace(_errors.first.$1, _errors.first.$2);
    }
    if (_onEvent != null || _waiter != null) {
      throw StateError('Gateway event window already has a snapshot');
    }
    if (snapshotCursor == baselineCursor ||
        _buffer.any((event) => event.eventCursor == snapshotCursor)) {
      return;
    }
    final waiter = Completer<void>();
    _waitingCursor = snapshotCursor;
    _waiter = waiter;
    try {
      await waiter.future.timeout(
        timeout,
        onTimeout: () {
          throw const GatewayCursorGapException(
            'Timed out waiting for the snapshot cursor in the subscribed event window',
          );
        },
      );
    } finally {
      _waitingCursor = null;
      _waiter = null;
    }
  }

  void _completeWait([Object? error, StackTrace? stack]) {
    final waiter = _waiter;
    if (waiter == null || waiter.isCompleted) return;
    if (error == null) {
      waiter.complete();
    } else {
      waiter.completeError(error, stack);
    }
  }

  void install({
    required String baselineCursor,
    required String snapshotCursor,
    required void Function(GatewayEvent) onEvent,
    void Function(Object, StackTrace)? onError,
  }) {
    if (_closed) {
      throw const GatewayCursorGapException('Event window is closed');
    }
    if (_onEvent != null) {
      throw StateError('Gateway event window is already installed');
    }
    if (_waiter != null) {
      throw StateError('Gateway event window synchronization is still pending');
    }
    if (_errors.isNotEmpty) {
      Error.throwWithStackTrace(_errors.first.$1, _errors.first.$2);
    }
    var boundary = -1;
    for (var index = 0; index < _buffer.length; index++) {
      if (_buffer[index].eventCursor == snapshotCursor) boundary = index;
    }
    if (snapshotCursor != baselineCursor && boundary == -1) {
      throw const GatewayCursorGapException(
        'Snapshot cursor was not found in the subscribed event window',
      );
    }
    _onEvent = onEvent;
    _onError = onError;
    _delivered.add(snapshotCursor);
    final suffix = _buffer.skip(boundary + 1).toList(growable: false);
    _buffer.clear();
    for (final event in suffix) {
      _deliver(event);
    }
  }

  void _deliver(GatewayEvent event) {
    if (event is GatewayHistoryGapEvent || _delivered.add(event.eventCursor)) _onEvent?.call(event);
  }

  Future<void> close() {
    _closed = true;
    _completeWait(
      const GatewayCursorGapException(
        'Event window closed before snapshot synchronization',
      ),
    );
    return _subscription.cancel();
  }
}

class _BoundedCursorSet {
  static const capacity = 512;
  final Set<String> _values = {};
  final Queue<String> _arrivalOrder = Queue<String>();

  bool add(String cursor) {
    if (!_values.add(cursor)) return false;
    _arrivalOrder.addLast(cursor);
    while (_arrivalOrder.length > capacity) {
      _values.remove(_arrivalOrder.removeFirst());
    }
    return true;
  }
}
