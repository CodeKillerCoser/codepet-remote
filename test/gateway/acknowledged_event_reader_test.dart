import 'dart:async';
import 'dart:collection';

import 'package:codepet_remote/core/domain/models.dart';
import 'package:codepet_remote/gateway/gateway_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'snapshot_event_window_test.dart' show SnapshotTransport;

class _PageTransport extends SnapshotTransport {
  final pending = Queue<Completer<JsonMap>>();
  final cursors = <String>[];
  bool subscribed = false;

  @override
  Future<Object?> request(Map<String, Object?> request) async {
    final method = request['method'];
    if (method == 'protocol.handshake') {
      final response = await super.request(request) as Map;
      expect((request['params'] as Map)['eventRead'], isTrue);
      return {
        ...response,
        'result': {
          ...response['result'] as Map,
          'eventRead': true,
          'inventoryEpoch': 'test-host',
          'inventoryRevision': 1,
        },
      };
    }
    if (method == 'provider.list') {
      return {
        'jsonrpc': '2.0',
        'id': request['id'],
        'result': {
          'providers': [],
          'inventoryRevision': 2,
          'inventoryEpoch': 'test-host',
        },
      };
    }
    if (method == 'event.subscribe') subscribed = true;
    expect(method, 'event.read');
    final params = request['params'] as Map;
    expect(params['inventoryEpoch'], 'test-host');
    expect(params['untilCursor'], cursors.length == 1 ? 'B' : null);
    cursors.add(params['afterCursor'] as String);
    final result = Completer<JsonMap>();
    pending.add(result);
    return {
      'jsonrpc': '2.0',
      'id': request['id'],
      'result': await result.future,
    };
  }
}

void main() {
  test('one pending read acknowledges accepted pages and registers expired history before advancing', () async {
    final transport = _PageTransport();
    final client = ProtocolGatewayClient(
      transport: transport,
      clientId: 'test',
      clientDevice: const DeviceDescriptor(
        deviceName: 'phone',
        operatingSystem: 'test',
        systemVersion: '1',
      ),
      expectedDeviceId: 'device-test',
      expectedIdentityFingerprint: 'test',
    );
    final received = <GatewayEvent>[];
    final sub = client.events.listen(received.add);
    await client.connect();
    await pumpEventQueue();
    expect(transport.cursors, ['event-40']);
    transport.pending.removeFirst().complete({
      'throughCursor': 'A',
      'untilCursor': 'B',
      'hasMore': true,
      'refreshRequired': false,
      'events': [
        {
          'jsonrpc': '2.0',
          'method': 'project.changed',
          'params': {
            'eventCursor': 'A',
            'payload': {
              'project': {
                'providerId': 'codex-work',
                'nativeResourceId': 'project',
              },
              'changeType': 'updated',
            },
          },
        },
      ],
    });
    await pumpEventQueue();
    expect(received.single, isA<ProjectChangedEvent>());
    expect(transport.cursors, ['event-40', 'A']);
    final atGap = client.events.firstWhere((e) => e is GatewayHistoryGapEvent);
    transport.pending.removeFirst().complete({
      'throughCursor': 'Z',
      'untilCursor': 'Z',
      'hasMore': true,
      'refreshRequired': true,
      'events': [],
    });
    expect((await atGap).eventCursor, 'Z');
    expect(client.latestEventCursor, 'Z');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(transport.cursors, ['event-40', 'A', 'Z']);
    expect(transport.subscribed, isFalse);
    await client.close();
    transport.pending.removeFirst().complete({
      'throughCursor': 'Z',
      'untilCursor': 'Z',
      'hasMore': false,
      'refreshRequired': false,
      'events': [],
    });
    await sub.cancel();
  });
}
