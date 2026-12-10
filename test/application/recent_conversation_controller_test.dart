import 'package:codepet_remote/application/conversations/recent_conversation_controller.dart';
import 'package:codepet_remote/application/errors/application_failures.dart';
import 'package:codepet_remote/application/ports/recent_conversation_gateway.dart';
import 'package:codepet_remote/core/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/recent_gateway.dart';

void main() {
  late RecentGatewayFake client;
  late RecentConversationController controller;
  setUp(() {
    client = RecentGatewayFake();
    controller = RecentConversationController(providerId: 'test');
  });
  tearDown(() async { controller.dispose(); await client.close(); });

  test('a passive event burst updates only loaded rows without any extra queries', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['a', 'b'], nextCursor: 'old-tail'));
    await pumpEventQueue();
    for (var i = 0; i < 100; i++) { client.change('r$i'); }
    final running = recentItem('a').withTurn(TurnTask(id: 'turn', providerId: 'test',
      conversationId: 'a', status: TurnStatus.running, updatedAt: DateTime(2026)));
    client.cursor = 'e101';
    client.stream.add(ConversationUpsertedEvent(eventCursor: client.cursor, conversation: running));
    client.cursor = 'e102';
    client.stream.add(ConversationUpsertedEvent(eventCursor: client.cursor, conversation: recentItem('unknown')));
    controller.setActive(false);
    controller.setActive(true);
    await pumpEventQueue();
    expect(client.requests, hasLength(1));
    expect(controller.conversations.map((row) => row.id), ['a', 'b']);
    expect(controller.conversations.first.status, ConversationStatus.running);
    expect(controller.canAutoLoadMore, isFalse);
    final manual = controller.refresh();
    await controller.refresh();
    expect(client.requests, hasLength(2));
    client.requests.last.$2.complete(recentPage(['b', 'a', 'unknown'],
      revision: 'r100', snapshotCursor: client.cursor));
    await manual;
    expect(controller.conversations.map((row) => row.id), ['b', 'a', 'unknown']);
  });

  test('a live status received during a manual snapshot survives its older row', () async {
    controller.attach(client, recentProvider);
    client.cursor = 'e1';
    final running = recentItem('a').withTurn(TurnTask(id: 'turn', providerId: 'test',
      conversationId: 'a', status: TurnStatus.running, updatedAt: DateTime(2026)));
    client.stream.add(ConversationUpsertedEvent(eventCursor: client.cursor, conversation: running));
    client.requests.single.$2.complete(recentPage(['a']));
    await pumpEventQueue();
    expect(client.requests, hasLength(1));
    expect(controller.conversations.single.status, ConversationStatus.running);
  });

  test('inactive refresh preserves cached depth and defers further pages', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['a', 'b']));
    await pumpEventQueue();
    client.change('r2');
    expect(client.requests, hasLength(1));
    controller.refresh();
    controller.setActive(false);
    client.requests.last.$2.complete(recentPage(['new-a'], revision: 'r2',
      snapshotCursor: 'e1', nextCursor: 'next'));
    await pumpEventQueue();
    expect(client.requests, hasLength(2));
    expect(controller.conversations.map((item) => item.id), ['a', 'b']);
    await controller.loadMore();
    expect(client.requests, hasLength(2));
    controller.setActive(true);
    client.requests.last.$2.complete(recentPage(['new-a'], revision: 'r2',
      snapshotCursor: 'e1', nextCursor: 'next'));
    await pumpEventQueue();
    expect(client.requests.last.$1, 'next');
    client.requests.last.$2.complete(recentPage(['new-b'], revision: 'r2', snapshotCursor: 'e1'));
    await pumpEventQueue();
    expect(controller.conversations.map((item) => item.id), ['new-a', 'new-b']);
  });

  test('uses only Host membership/order and deduplicates full routed identity', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['z', 'a'], nextCursor: 'next'));
    await pumpEventQueue();
    final tail = controller.loadMore();
    client.requests.last.$2.complete(RecentConversationPage(
      conversations: [recentItem('a'), recentItem('b'), ConversationSummary(
        id: 'a', providerId: 'test', title: 'other route', status: ConversationStatus.idle,
        permissionLevel: PermissionLevel.readOnly, createdAt: DateTime.utc(2020),
        updatedAt: DateTime.utc(2020),
        resource: const RoutedResourceId(providerId: 'other', nativeResourceId: 'a'),
      )], revision: 'r1', snapshotCursor: 'e0',
    ));
    await tail;
    expect(controller.conversations.map((item) => item.title), ['z', 'a', 'b', 'other route']);
    expect(client.listFilters, isEmpty);
    expect(controller.canLoadMore, isFalse);
  });

  test('passive invalidation rejects an old tail without starting another query', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['old'], nextCursor: 'old-next'));
    await pumpEventQueue();
    final oldTail = controller.loadMore();
    await controller.loadMore();
    expect(client.requests.length, 2);
    client.change('r2');
    expect(client.requests, hasLength(2));
    client.requests[1].$2.complete(recentPage(['stale']));
    await oldTail;
    expect(controller.conversations.single.id, 'old');
    expect(controller.canAutoLoadMore, isFalse);
    final refresh = controller.refresh();
    client.requests.last.$2.complete(recentPage(['new'], revision: 'r2', snapshotCursor: 'e1'));
    await refresh;
    expect(controller.conversations.single.id, 'new');
    expect(controller.revision, 'r2');
  });

  test('invalidation during an initial request keeps the display without automatic queries', () async {
    controller.attach(client, recentProvider);
    client.change('r2');
    client.requests.first.$2.complete(recentPage(['stale']));
    await pumpEventQueue();
    expect(controller.conversations.single.id, 'stale');
    expect(client.requests, hasLength(1));
    final refresh = controller.refresh();
    client.requests.last.$2.complete(recentPage(['new'], revision: 'r2', snapshotCursor: 'e1'));
    await refresh;
    expect(controller.conversations.single.id, 'new');
  });

  test('a passive invalidation cannot trigger automatic recovery of a failing tail', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['old'], nextCursor: 'tail'));
    await pumpEventQueue();
    final tail = controller.loadMore();
    client.change('r2');
    client.requests.last.$2.completeError(const GatewayProtocolException(
      code: 'recent_cursor_expired', message: 'invalidated', retryable: false,
    ));
    await tail;
    await pumpEventQueue();
    expect(client.requests, hasLength(2));
    expect(controller.conversations.single.id, 'old');
    expect(controller.canAutoLoadMore, isFalse);
  });

  test('refresh atomically restores depth and follows an anchor into later pages', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['a', 'anchor']));
    await pumpEventQueue();
    controller.anchorCandidates = ['test\u0000anchor'];
    client.change('r2');
    controller.refresh();
    client.requests.last.$2.complete(recentPage(['x', 'y'], revision: 'r2', nextCursor: 'new-next', snapshotCursor: 'e1'));
    await pumpEventQueue();
    expect(controller.conversations.map((item) => item.id), ['a', 'anchor']);
    expect(client.requests.last.$1, 'new-next');
    client.requests.last.$2.complete(recentPage(['anchor'], revision: 'r2', snapshotCursor: 'e1'));
    await pumpEventQueue();
    expect(controller.conversations.map((item) => item.id), ['x', 'y', 'anchor']);
  });

  test('reconnect discards cursor and rejects former runtime pages', () async {
    controller.attach(client, recentProvider);
    final old = client.requests.single.$2;
    controller.detach();
    controller.attach(client, recentProvider);
    old.complete(recentPage(['stale'], nextCursor: 'stale-next'));
    client.requests.last.$2.complete(recentPage(['fresh']));
    await pumpEventQueue();
    expect(client.requests.map((request) => request.$1), [null, null]);
    expect(controller.conversations.single.id, 'fresh');
  });

  test('deleted anchor uses a surviving neighbor without reading the remaining feed', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['deleted', 'neighbor']));
    await pumpEventQueue();
    controller.anchorCandidates = ['test\u0000deleted', 'test\u0000neighbor'];
    client.change('r2');
    controller.refresh();
    client.requests.last.$2.complete(recentPage(['new', 'neighbor'],
      revision: 'r2', snapshotCursor: 'e1', nextCursor: 'large-unread-tail'));
    await pumpEventQueue();
    expect(client.requests, hasLength(2));
    expect(controller.refreshing, isFalse);
    expect(controller.conversations.map((item) => item.id), ['new', 'neighbor']);
    expect(controller.canLoadMore, isTrue);
  });

  test('all missing anchor candidates bound lookahead and retain the remaining cursor', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['deleted', 'also-deleted']));
    await pumpEventQueue();
    controller.anchorCandidates = ['test\u0000deleted', 'test\u0000also-deleted'];
    client.change('r2');
    controller.refresh();
    client.requests.last.$2.complete(recentPage(['new-0', 'new-1'],
      revision: 'r2', snapshotCursor: 'e1', nextCursor: 'lookahead-1'));
    await pumpEventQueue();
    for (var page = 1; page <= 5; page++) {
      expect(client.requests.last.$1, 'lookahead-$page');
      client.requests.last.$2.complete(recentPage(['replacement-$page'],
        revision: 'r2', snapshotCursor: 'e1', nextCursor: 'lookahead-${page + 1}'));
      await pumpEventQueue();
    }
    expect(client.requests, hasLength(7));
    expect(controller.loaded, isTrue);
    expect(controller.refreshing, isFalse);
    expect(controller.canLoadMore, isTrue);
    expect(controller.conversations.any((item) => item.id.contains('deleted')), isFalse);
  });

  test('a successful first page does not reset consecutive expired-tail recovery', () async {
    const expired = GatewayProtocolException(
      code: 'recent_cursor_expired', message: 'expired', retryable: false,
    );
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['a'], nextCursor: 'old'));
    await pumpEventQueue();
    final firstTail = controller.loadMore();
    client.requests.last.$2.completeError(expired);
    await pumpEventQueue();
    client.requests.last.$2.complete(recentPage(['a'], revision: 'r2', nextCursor: 'new'));
    await firstTail;
    final secondTail = controller.loadMore();
    client.requests.last.$2.completeError(expired);
    await secondTail;
    expect(client.requests, hasLength(4));
    expect(controller.error, same(expired));
    expect(controller.canAutoLoadMore, isFalse);
    await controller.loadMore();
    expect(client.requests, hasLength(4));
    final retry = controller.retry();
    expect(client.requests.last.$1, isNull);
    client.requests.last.$2.complete(recentPage(['recovered']));
    await retry;
    expect(controller.error, isNull);
  });

  test('successful tail advancement renews automatic expiry recovery', () async {
    const expired = GatewayProtocolException(
      code: 'recent_cursor_expired', message: 'expired', retryable: false,
    );
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['a'], nextCursor: 'old'));
    await pumpEventQueue();
    final firstTail = controller.loadMore();
    client.requests.last.$2.completeError(expired);
    await pumpEventQueue();
    client.requests.last.$2.complete(recentPage(['a'], revision: 'r2', nextCursor: 'new'));
    await firstTail;
    final progress = controller.loadMore();
    client.requests.last.$2.complete(recentPage(['b'], revision: 'r2', nextCursor: 'following'));
    await progress;
    final following = controller.loadMore();
    client.requests.last.$2.completeError(expired);
    await pumpEventQueue();
    expect(client.requests, hasLength(6));
    expect(client.requests.last.$1, isNull);
    client.requests.last.$2.complete(recentPage(['a', 'b'], revision: 'r3'));
    await following;
    expect(controller.error, isNull);
  });

  test('cursor expiry restarts first page once; refresh errors require retry', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['old'], nextCursor: 'expired'));
    await pumpEventQueue();
    final tail = controller.loadMore();
    client.requests.last.$2.completeError(const GatewayProtocolException(
      code: 'recent_cursor_expired', message: 'expired', retryable: false,
    ));
    await pumpEventQueue();
    expect(client.requests.last.$1, isNull);
    client.requests.last.$2.completeError(StateError('index unavailable'));
    await tail;
    expect(controller.canAutoLoadMore, isFalse);
    expect(controller.error, isNotNull);
    expect(client.requests, hasLength(3));
  });

  test('tail failure is retained without automatic retry and is explicitly retryable', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['a'], nextCursor: 'next'));
    await pumpEventQueue();
    final tail = controller.loadMore();
    client.requests.last.$2.completeError(StateError('network'));
    await tail;
    expect(controller.canAutoLoadMore, isFalse);
    final retry = controller.retry();
    expect(client.requests.last.$1, 'next');
    client.requests.last.$2.complete(recentPage(['b']));
    await retry;
    expect(controller.error, isNull);
    expect(controller.conversations.map((item) => item.id), ['a', 'b']);
  });

  test('missing capability never queries ordinary caches as recent', () {
    controller.attach(client, const GatewayProvider(
      id: 'test', displayName: 'Old', status: ProviderStatus.ready,
      capabilities: GatewayCapabilities(revision: 'old', methods: ['conversation.list']),
    ));
    expect(controller.supported, isFalse);
    expect(controller.loaded, isFalse);
    expect(client.requests, isEmpty);
    expect(client.listFilters, isEmpty);
  });

  test('a Provider generation change rejects an old tail while retaining display until replacement', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['old'], nextCursor: 'tail'));
    await pumpEventQueue();
    final tail = controller.loadMore();
    controller.attach(client, const GatewayProvider(
      id: 'test', displayName: 'Test', status: ProviderStatus.ready, generation: 2,
      capabilities: GatewayCapabilities(revision: 'capability-2', methods: ['conversation.recent']),
    ));
    client.requests[1].$2.complete(recentPage(['stale']));
    await tail;
    expect(controller.conversations.single.id, 'old');
    client.requests.last.$2.complete(recentPage(['new'], revision: 'generation-2'));
    await pumpEventQueue();
    expect(controller.conversations.single.id, 'new');
  });

  test('a repeated invalid cursor error is visible without automatic retries', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(['first'], nextCursor: 'bad'));
    await pumpEventQueue();
    final tail = controller.loadMore();
    client.requests.last.$2.completeError(const GatewayProtocolException(
      code: 'invalid_cursor', message: 'bad cursor', retryable: false,
    ));
    await tail;
    await pumpEventQueue();
    expect(client.requests, hasLength(2));
    expect(controller.canAutoLoadMore, isFalse);
    expect(controller.conversations.single.id, 'first');
  });

  test('100 plus ordered attention rows remain paged without client truncation', () async {
    controller.attach(client, recentProvider);
    client.requests.single.$2.complete(recentPage(
      List.generate(20, (i) => 'active-$i'), nextCursor: '20',
    ));
    await pumpEventQueue();
    for (var offset = 20; offset < 120; offset += 20) {
      final tail = controller.loadMore();
      client.requests.last.$2.complete(recentPage(
        List.generate(20, (i) => 'active-${offset + i}'),
        nextCursor: offset == 100 ? null : '${offset + 20}',
      ));
      await tail;
    }
    expect(controller.conversations.length, 120);
    expect(controller.conversations.last.id, 'active-119');
  });

  test('applyReadState clears unread and preserves read state across same-version refresh', () async {
    controller.attach(client, recentProvider);
    final unread = recentItem('a').withReadState(
      const ConversationReadState(unread: true, activityVersion: 'activity-3'),
    );
    client.requests.single.$2.complete(RecentConversationPage(
      conversations: [unread],
      revision: 'rev-1',
      snapshotCursor: 'e0',
    ));
    await pumpEventQueue();
    expect(controller.conversations.single.readState.unread, isTrue);

    controller.applyReadState(
      unread,
      const ConversationReadState(unread: false, activityVersion: 'activity-3'),
    );
    expect(controller.conversations.single.readState.unread, isFalse);

    // A stale refresh with the same activityVersion must not resurrect unread.
    final manual = controller.refresh();
    client.requests.last.$2.complete(RecentConversationPage(
      conversations: [unread],
      revision: 'rev-2',
      snapshotCursor: 'e0',
    ));
    await manual;
    expect(controller.conversations.single.readState.unread, isFalse);

    // Newer activity marks the conversation unread again.
    controller.applyActivity('a', 'activity-4');
    expect(controller.conversations.single.readState.unread, isTrue);
    expect(controller.conversations.single.readState.activityVersion, 'activity-4');
  });

  test('ConversationReadState.merge preserves provider activityVersion against Host fallback and orders monotonically', () {
    const providerUnread = ConversationReadState(
      unread: true,
      activityVersion: 'a1b2c3d4e5f6:conv-1:2',
    );
    const hostFallbackZero = ConversationReadState(
      unread: false,
      activityVersion: 'activity-0',
    );
    const hostFallbackOne = ConversationReadState(
      unread: false,
      activityVersion: 'activity-1',
    );
    expect(providerUnread.merge(hostFallbackZero).unread, isTrue);
    expect(
      providerUnread.merge(hostFallbackZero).activityVersion,
      'a1b2c3d4e5f6:conv-1:2',
    );
    expect(providerUnread.merge(hostFallbackOne).unread, isTrue);
    expect(
      providerUnread.merge(hostFallbackOne).activityVersion,
      'a1b2c3d4e5f6:conv-1:2',
    );
    expect(
      hostFallbackOne.merge(providerUnread).activityVersion,
      'a1b2c3d4e5f6:conv-1:2',
    );

    const providerRead = ConversationReadState(
      unread: false,
      activityVersion: 'a1b2c3d4e5f6:conv-1:2',
    );
    const olderProviderUnread = ConversationReadState(
      unread: true,
      activityVersion: 'a1b2c3d4e5f6:conv-1:1',
    );
    const newerProviderUnread = ConversationReadState(
      unread: true,
      activityVersion: 'a1b2c3d4e5f6:conv-1:3',
    );
    expect(providerRead.merge(olderProviderUnread).unread, isFalse);
    expect(providerRead.merge(providerUnread).unread, isFalse);
    expect(providerRead.merge(newerProviderUnread).unread, isTrue);
    expect(
      providerRead.merge(newerProviderUnread).activityVersion,
      'a1b2c3d4e5f6:conv-1:3',
    );
  });
}
