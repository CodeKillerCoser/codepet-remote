import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codepet_remote/core/domain/models.dart';
import 'package:codepet_remote/gateway/gateway_client.dart';
import 'package:codepet_remote/gateway/transport.dart';
import 'package:flutter_test/flutter_test.dart';

class SnapshotTransport implements GatewayTransport {
  final controller = StreamController<JsonMap>.broadcast(sync: true);
  @override
  Stream<JsonMap> get events => controller.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> close() => controller.close();
  @override
  Future<Object?> request(Map<String, Object?> request) async {
    final method = request['method'];
    final handshake = jsonDecode(
      File('test/fixtures/gateway_v2/handshake-response.json')
          .readAsStringSync(),
    ) as JsonMap;
    return {
      'jsonrpc': '2.0',
      'id': request['id'],
      'result': method == 'protocol.handshake'
          ? handshake['result']
          : method == 'event.subscribe'
          ? {'subscribedAfterCursor': 'event-40'}
          : throw StateError('Unexpected request: $method'),
    };
  }

  void emit(String method, String cursor, JsonMap payload) => controller.add({
    'jsonrpc': '2.0',
    'method': method,
    'params': {'eventCursor': cursor, 'payload': payload},
  });
}

void main() {
  test('unknown and unsupported payloads retain cursor fences without business events', () async {
    final transport = SnapshotTransport();
    final client = ProtocolGatewayClient(
      transport: transport,
      clientId: 'fence-test',
      clientDevice: const DeviceDescriptor(
        deviceName: 'Test',
        operatingSystem: 'Test',
        systemVersion: '1',
      ),
      expectedDeviceId: 'device-test',
      expectedIdentityFingerprint: 'test',
    );
    await client.connect();
    final business = <GatewayEvent>[];
    final sub = client.events.listen(business.add);
    for (final (method, cursor, payload) in [
      ('future.event', 'unknown-name', <String, dynamic>{'vendor': 1}),
      (
        'conversation.itemUpserted',
        'unknown-kind',
        <String, dynamic>{
          'item': {'kind': 'future-kind'},
        },
      ),
      (
        'project.changed',
        'unknown-change',
        <String, dynamic>{
          'project': {
            'providerId': 'codex-work',
            'nativeResourceId': 'project',
          },
          'changeType': 'future-change',
        },
      ),
    ]) {
      final window = client.openEventWindow();
      final baseline = window.startCursor!;
      final ready = window.waitForSnapshot(
        baselineCursor: baseline,
        snapshotCursor: cursor,
      );
      transport.emit(method, cursor, payload);
      await ready;
      final suffix = <GatewayEvent>[];
      window.install(
        baselineCursor: baseline,
        snapshotCursor: cursor,
        onEvent: suffix.add,
      );
      expect(client.latestEventCursor, cursor);
      expect(suffix, isEmpty);
      expect(business, isEmpty);
      transport.emit('project.changed', 'after-$cursor', {
        'project': {'providerId': 'codex-work', 'nativeResourceId': 'project'},
        'changeType': 'updated',
      });
      expect(suffix.single, isA<ProjectChangedEvent>());
      business.clear();
      await window.close();
    }
    await sub.cancel();
    await client.close();
  });
}
