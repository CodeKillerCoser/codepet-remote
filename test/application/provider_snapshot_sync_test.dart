import 'dart:async';

import 'package:codepet_remote/application/ports/recent_conversation_gateway.dart';
import 'package:codepet_remote/application/sessions/device_session.dart';
import 'package:codepet_remote/core/domain/models.dart';
import 'package:codepet_remote/core/domain/paired_device.dart';
import 'package:flutter_test/flutter_test.dart';

import 'provider_lazy_loading_test.dart' show LazyGateway, provider;

class DelayedSnapshotGateway extends LazyGateway {
  int sequence = 0;
  String delayedBoundary() {
    final boundary = 'opaque-${++sequence}';
    Timer.run(() {
      cursor = boundary;
      stream.add(
        UnknownGatewayEvent(
          eventCursor: boundary,
          name: 'boundary',
          payload: const {},
        ),
      );
    });
    return boundary;
  }

  @override
  Future<ProjectPage> listProjects({
    required String providerId,
    String? cursor,
    int limit = 50,
  }) async =>
      ProjectPage(projects: const [], snapshotCursor: delayedBoundary());

  @override
  Future<ConversationPage> listConversations({
    required String providerId,
    required ConversationProjectFilter projectFilter,
    String? cursor,
    int limit = 50,
  }) async => ConversationPage(
    conversations: const [],
    snapshotCursor: delayedBoundary(),
  );

  @override
  Future<RecentConversationPage> recentConversations({
    required String providerId,
    String? cursor,
    int limit = 20,
  }) async => RecentConversationPage(
    conversations: const [],
    revision: 'revision',
    snapshotCursor: delayedBoundary(),
  );
}

class RetiredSnapshotGateway extends LazyGateway {
  var first = true;
  @override
  Future<ProjectPage> listProjects({
    required String providerId,
    String? cursor,
    int limit = 50,
  }) async {
    if (first) {
      first = false;
      return ProjectPage(
        projects: [
          GatewayProject(
            resource: const RoutedResourceId(
              providerId: 'a',
              nativeResourceId: 'retired',
            ),
            name: 'Retired',
            roots: const [],
            metadata: const {},
            position: 0,
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ),
        ],
        snapshotCursor: 'late-boundary',
      );
    }
    return ProjectPage(projects: const [], snapshotCursor: this.cursor);
  }
}

void main() {
  test(
    'a provider reinstalled while waiting cannot receive its retired snapshot',
    () async {
      final gateway = RetiredSnapshotGateway();
      final session = DeviceSession(
        device: const PairedDevice(
          deviceId: 'test',
          displayName: 'Test',
          connectionKind: DeviceConnectionKind.demo,
        ),
        clientFactory: () => gateway,
      );
      addTearDown(session.dispose);
      await session.connect();
      await pumpEventQueue();
      expect(
        session.providerData('a', ProviderDataKind.projects).status,
        ProviderDataStatus.loading,
      );
      gateway.snapshots.add([provider('b')]);
      await pumpEventQueue();
      gateway.snapshots.add([provider('a'), provider('b')]);
      await pumpEventQueue();
      session.selectProvider(provider('a'));
      await pumpEventQueue();
      gateway.cursor = 'late-boundary';
      gateway.stream.add(
        const UnknownGatewayEvent(
          eventCursor: 'late-boundary',
          name: 'boundary',
          payload: {},
        ),
      );
      await pumpEventQueue();
      expect(session.projects, isEmpty);
      expect(
        session.providerData('a', ProviderDataKind.projects).status,
        ProviderDataStatus.ready,
      );
      expect(session.connectionState, DeviceConnectionState.online);
    },
  );

  test('projects, ordinary conversations and recent wait for delayed snapshot fences', () async {
    final gateway = DelayedSnapshotGateway();
    final session = DeviceSession(
      device: const PairedDevice(
        deviceId: 'test',
        displayName: 'Test',
        connectionKind: DeviceConnectionKind.demo,
      ),
      clientFactory: () => gateway,
    );
    addTearDown(session.dispose);
    await session.connect();
    await pumpEventQueue();
    expect(session.connectionState, DeviceConnectionState.online);
    expect(
      session.providerData('a', ProviderDataKind.projects).status,
      ProviderDataStatus.ready,
    );
    expect(
      session.providerData('a', ProviderDataKind.conversations).status,
      ProviderDataStatus.ready,
    );
    expect(session.selectedProviderRecent!.loaded, isTrue);
    expect(session.selectedProviderRecent!.error, isNull);
  });
}
