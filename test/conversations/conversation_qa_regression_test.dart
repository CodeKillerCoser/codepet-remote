import 'dart:async';

import 'package:codepet_remote/application/ports/gateway_client.dart';
import 'package:codepet_remote/application/ports/recent_conversation_gateway.dart';
import 'package:codepet_remote/application/sessions/device_session.dart';
import 'package:codepet_remote/application/sync/gateway_event_window.dart';
import 'package:codepet_remote/core/domain/models.dart';
import 'package:codepet_remote/core/domain/paired_device.dart';
import 'package:codepet_remote/features/common/app_toast.dart';
import 'package:codepet_remote/features/conversations/conversation_detail_screen.dart';
import 'package:codepet_remote/features/conversations/conversation_search_screen.dart';
import 'package:codepet_remote/features/home/remote_home_screen.dart';
import 'package:codepet_remote/gateway/demo_gateway_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'errored conversation snapshot with stale running items and activeTurn shows no loading spinner',
    (tester) async {
      final now = DateTime.now().toUtc();
      final conversation = ConversationSummary(
        id: 'err-conv',
        providerId: 'prov',
        title: '报错会话',
        status: ConversationStatus.error,
        permissionLevel: PermissionLevel.workspaceWrite,
        createdAt: now.subtract(const Duration(minutes: 5)),
        updatedAt: now.subtract(const Duration(minutes: 1)),
        activeTurn: TurnTask(
          id: 'stale-active',
          providerId: 'prov',
          conversationId: 'err-conv',
          status: TurnStatus.running,
          updatedAt: now.subtract(const Duration(minutes: 1)),
        ),
        resource: const RoutedResourceId(
          providerId: 'prov',
          nativeResourceId: 'err-conv',
        ),
      );
      final client = _RegressionGatewayClient(
        conversations: [conversation],
        onGet: (c) async => ConversationSnapshot(
          snapshotCursor: 'c-1',
          detail: ConversationDetail(
            summary: c,
            turns: [
              TurnTask(
                id: 'failed-turn',
                providerId: 'prov',
                conversationId: c.id,
                status: TurnStatus.failed,
                error: const TurnFailure(
                  code: 'rate_limited',
                  message: '请求频率超限',
                  retryable: true,
                ),
                startedAt: now.subtract(const Duration(minutes: 2)),
                updatedAt: now.subtract(const Duration(minutes: 1)),
                completedAt: now.subtract(const Duration(minutes: 1)),
              ),
            ],
            committedMessages: [
              GatewayMessage(
                id: 'u-1',
                turnId: 'failed-turn',
                role: MessageRole.user,
                kind: 'message',
                content: '帮我分析',
                createdAt: now.subtract(const Duration(minutes: 2)),
                isStreaming: false,
                status: 'completed',
              ),
              GatewayMessage(
                id: 'cmd-1',
                turnId: 'failed-turn',
                role: MessageRole.system,
                kind: 'command',
                title: 'flutter test',
                content: 'flutter test',
                createdAt: now.subtract(const Duration(minutes: 2)),
                isStreaming: false,
                status: 'running',
              ),
              GatewayMessage(
                id: 'a-1',
                turnId: 'failed-turn',
                role: MessageRole.assistant,
                kind: 'message',
                content: '正在执行…',
                createdAt: now.subtract(const Duration(minutes: 1)),
                isStreaming: true,
                status: 'running',
              ),
            ],
            lastEventCursor: 'c-1',
          ),
        ),
      );
      final session = _session(client);
      await tester.runAsync(() async {
        await session.connect();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => AppToastHost(child: child!),
          home: ConversationDetailScreen(
            session: session,
            conversation: conversation,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('错误'), findsOneWidget);
      expect(find.text('执行失败'), findsOneWidget);
      expect(find.text('请求频率超限'), findsOneWidget);
      expect(find.byKey(const Key('turn-interrupt')), findsNothing);
      expect(
        tester.widget<TextField>(find.byKey(const Key('turn-input'))).enabled,
        isTrue,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('conversation-detail')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );

      // Expand the collapsed process block and confirm its children do not spin.
      final processToggle = find.byKey(const Key('process-toggle-process-cmd-1'));
      expect(processToggle, findsOneWidget);
      await tester.tap(processToggle);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('conversation-detail')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await client.close();
    },
  );

  testWidgets(
    'ConversationUpsertedEvent with error status clears streaming spinner',
    (tester) async {
      final now = DateTime.now().toUtc();
      final conversation = ConversationSummary(
        id: 'live-err',
        providerId: 'prov',
        title: '实时报错会话',
        status: ConversationStatus.running,
        permissionLevel: PermissionLevel.workspaceWrite,
        createdAt: now,
        updatedAt: now,
        resource: const RoutedResourceId(
          providerId: 'prov',
          nativeResourceId: 'live-err',
        ),
      );
      final client = _RegressionGatewayClient(
        conversations: [conversation],
        onGet: (c) async => ConversationSnapshot(
          snapshotCursor: 'c-1',
          detail: ConversationDetail(summary: c, lastEventCursor: 'c-1'),
        ),
      );
      final session = _session(client);
      await tester.runAsync(() async {
        await session.connect();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => AppToastHost(child: child!),
          home: ConversationDetailScreen(
            session: session,
            conversation: conversation,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      client.emit(
        const TurnOutputDeltaEvent(
          eventCursor: 'c-2',
          providerId: 'prov',
          conversationId: 'live-err',
          turnId: 'turn-1',
          itemId: 'item-1',
          contentId: 'item-1:text',
          kind: 'text',
          delta: '正在处理…',
        ),
      );
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const Key('conversation-detail')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );

      client.emit(
        ConversationUpsertedEvent(
          eventCursor: 'c-3',
          conversation: ConversationSummary(
            id: 'live-err',
            providerId: 'prov',
            title: '实时报错会话',
            status: ConversationStatus.error,
            permissionLevel: PermissionLevel.workspaceWrite,
            createdAt: now,
            updatedAt: now.add(const Duration(seconds: 1)),
            resource: conversation.resource,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const Key('conversation-detail')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await client.close();
    },
  );

  testWidgets(
    'refresh error is visible even when there are no earlier pages, and older page failure stops auto-retry loop',
    (tester) async {
      final now = DateTime.now().toUtc();
      final conversation = ConversationSummary(
        id: 'refresh-err',
        providerId: 'prov',
        title: '刷新测试会话',
        status: ConversationStatus.idle,
        permissionLevel: PermissionLevel.workspaceWrite,
        createdAt: now,
        updatedAt: now,
        resource: const RoutedResourceId(
          providerId: 'prov',
          nativeResourceId: 'refresh-err',
        ),
      );
      var gets = 0;
      final client = _RegressionGatewayClient(
        conversations: [conversation],
        onGet: (c) async {
          gets++;
          if (gets > 1) throw StateError('网络断开');
          return ConversationSnapshot(
            snapshotCursor: 'c-1',
            detail: ConversationDetail(
              summary: c,
              committedMessages: [
                GatewayMessage(
                  id: 'm-1',
                  turnId: 't-1',
                  role: MessageRole.user,
                  kind: 'message',
                  content: '你好',
                  createdAt: now,
                  isStreaming: false,
                  status: 'completed',
                ),
              ],
              lastEventCursor: 'c-1',
            ),
          );
        },
      );
      final session = _session(client);
      await tester.runAsync(() async {
        await session.connect();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => AppToastHost(child: child!),
          home: ConversationDetailScreen(
            session: session,
            conversation: conversation,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('refresh-conversation')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('conversation-refresh-error')), findsOneWidget);
      expect(find.textContaining('更新消息失败'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await client.close();
    },
  );

  test('prependHistory preserves older page turns', () {
    final now = DateTime.now().toUtc();
    final summary = ConversationSummary(
      id: 'c1',
      providerId: 'prov',
      title: 'T',
      status: ConversationStatus.idle,
      permissionLevel: PermissionLevel.readOnly,
      createdAt: now,
      updatedAt: now,
    );
    final recent = ConversationDetail(
      summary: summary,
      committedMessages: [
        GatewayMessage(
          id: 'm2',
          turnId: 't2',
          role: MessageRole.user,
          kind: 'message',
          content: 'recent',
          createdAt: now,
          isStreaming: false,
        ),
      ],
      turns: [
        TurnTask(
          id: 't2',
          providerId: 'prov',
          conversationId: 'c1',
          status: TurnStatus.completed,
          updatedAt: now,
        ),
      ],
    );
    final older = ConversationDetail(
      summary: summary,
      committedMessages: [
        GatewayMessage(
          id: 'm1',
          turnId: 't1',
          role: MessageRole.user,
          kind: 'message',
          content: 'older',
          createdAt: now.subtract(const Duration(minutes: 5)),
          isStreaming: false,
        ),
      ],
      turns: [
        TurnTask(
          id: 't1',
          providerId: 'prov',
          conversationId: 'c1',
          status: TurnStatus.failed,
          error: const TurnFailure(
            code: 'err',
            message: 'older failed',
            retryable: false,
          ),
          updatedAt: now.subtract(const Duration(minutes: 5)),
        ),
      ],
    );
    final merged = recent.prependHistory(older);
    expect(merged.turns.map((t) => t.id), containsAll(['t1', 't2']));
    expect(
      merged.turns.firstWhere((t) => t.id == 't1').status,
      TurnStatus.failed,
    );
  });

  testWidgets(
    'long-pressing conversation in home recent and search supports rename and delete when capable',
    (tester) async {
      final session = DeviceSession(
        device: const PairedDevice(
          deviceId: 'demo',
          displayName: 'Demo Mac',
          connectionKind: DeviceConnectionKind.demo,
        ),
        clientFactory: () => DemoGatewayClient(profileId: 'studio'),
        autoReconnect: false,
      );
      await tester.runAsync(() async {
        await session.connect();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => AppToastHost(child: child!),
          home: RemoteHomeScreen(
            sessions: [session],
            selectedIndex: 0,
            onSelectDevice: (_) {},
            onAddDevice: () {},
            onOpenSettings: () {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      final tile = find.byKey(const Key('conversation-demo-idle'));
      expect(tile, findsOneWidget);

      // Long-press opens action sheet without navigating into conversation
      await tester.longPress(tile);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('conversation-actions-sheet')), findsOneWidget);
      expect(find.byKey(const Key('conversation-detail')), findsNothing);

      // Rename conversation
      await tester.tap(find.byKey(const Key('conversation-action-rename')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
        find.byKey(const Key('rename-conversation-input')),
        '已重命名的会话',
      );
      await tester.tap(find.byKey(const Key('confirm-rename-conversation')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('已重命名的会话'), findsOneWidget);

      // Long-press again and delete conversation
      await tester.longPress(find.byKey(const Key('conversation-demo-idle')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('conversation-action-delete')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('confirm-delete-conversation')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('conversation-demo-idle')), findsNothing);
      expect(find.text('已重命名的会话'), findsNothing);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets(
    'long-pressing conversation shows disabled rename/delete explanation when Host lacks capability',
    (tester) async {
      final now = DateTime.now().toUtc();
      final conversation = ConversationSummary(
        id: 'no-cap-conv',
        providerId: 'prov',
        title: '只读协议会话',
        status: ConversationStatus.idle,
        permissionLevel: PermissionLevel.readOnly,
        createdAt: now,
        updatedAt: now,
        resource: const RoutedResourceId(
          providerId: 'prov',
          nativeResourceId: 'no-cap-conv',
        ),
      );
      final client = _RegressionGatewayClient(conversations: [conversation]);
      final session = _session(client);
      await tester.runAsync(() async {
        await session.connect();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => AppToastHost(child: child!),
          home: ConversationSearchScreen(session: session),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('search-input')), '只读');
      await tester.tap(find.byKey(const Key('search-submit')));
      await tester.pumpAndSettle();

      await tester.longPress(
        find.byKey(const Key('conversation-no-cap-conv')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('conversation-actions-sheet')), findsOneWidget);
      expect(find.text('当前 Host / Provider 暂不支持重命名会话'), findsOneWidget);
      expect(find.text('当前 Host / Provider 暂不支持删除会话'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await client.close();
    },
  );

  testWidgets(
    'project conversations screen shows error with retry when initial load fails',
    (tester) async {
      final now = DateTime.now().toUtc();
      var shouldFail = true;
      final project = GatewayProject(
        resource: const RoutedResourceId(
          providerId: 'prov',
          nativeResourceId: 'proj-1',
        ),
        name: '测试项目',
        roots: const [ProjectRoot(path: '/tmp/test')],
        metadata: const {},
        position: 0,
        createdAt: now,
        updatedAt: now,
      );
      final client = _RegressionGatewayClient(
        projects: [project],
        conversations: [
          ConversationSummary(
            id: 'p-conv-1',
            providerId: 'prov',
            title: '恢复后的项目会话',
            status: ConversationStatus.idle,
            permissionLevel: PermissionLevel.readOnly,
            project: project.resource,
            createdAt: now,
            updatedAt: now,
            resource: const RoutedResourceId(
              providerId: 'prov',
              nativeResourceId: 'p-conv-1',
            ),
          ),
        ],
        onListConversations: (filter) async {
          if (filter is ProjectConversationFilter && shouldFail) {
            throw StateError('项目列表加载失败');
          }
        },
      );
      final session = _session(client);
      await tester.runAsync(() async {
        await session.connect();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => AppToastHost(child: child!),
          home: RemoteHomeScreen(
            sessions: [session],
            selectedIndex: 0,
            onSelectDevice: (_) {},
            onAddDevice: () {},
            onOpenSettings: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('测试项目'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('project-conversations-error')), findsOneWidget);
      expect(find.text('还没有会话'), findsNothing);

      shouldFail = false;
      await tester.tap(find.byKey(const Key('retry-project-conversations')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('project-conversations-error')), findsNothing);
      expect(find.text('恢复后的项目会话'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await client.close();
    },
  );
}

DeviceSession _session(GatewayClient client) => DeviceSession(
  device: const PairedDevice(
    deviceId: 'test-host',
    displayName: 'Test Host',
    connectionKind: DeviceConnectionKind.demo,
  ),
  clientFactory: () => client,
  autoReconnect: false,
);

class _RegressionGatewayClient
    implements
        GatewayClient,
        ProjectGatewayClient,
        RecentConversationGateway,
        ConversationHistoryGatewayClient,
        ConversationControlGatewayClient {
  _RegressionGatewayClient({
    this.projects = const [],
    this.conversations = const [],
    this.onGet,
    this.onListConversations,
  });

  final List<GatewayProject> projects;
  final List<ConversationSummary> conversations;
  final Future<ConversationSnapshot> Function(ConversationSummary)? onGet;
  final Future<void> Function(ConversationProjectFilter)? onListConversations;
  final StreamController<GatewayEvent> _events =
      StreamController<GatewayEvent>.broadcast();
  String _cursor = 'c-1';

  static const _provider = GatewayProvider(
    id: 'prov',
    displayName: 'Test Provider',
    status: ProviderStatus.ready,
    capabilities: GatewayCapabilities(
      revision: 'cap-1',
      methods: [
        'project.list',
        'project.delete',
        'conversation.list',
        'conversation.recent',
        'conversation.search',
        'conversation.get',
        'turn.send',
        'turn.interrupt',
      ],
      turnSend: TurnSendCapabilities(),
    ),
  );

  void emit(GatewayEvent event) {
    _cursor = event.eventCursor;
    _events.add(event);
  }

  @override
  Stream<GatewayEvent> get events => _events.stream;

  @override
  String? get latestEventCursor => _cursor;

  @override
  GatewayEventWindow openEventWindow() =>
      GatewayEventWindow.forStream(_cursor, events);

  @override
  Future<GatewayHandshake> connect() async => GatewayHandshake(
    protocolVersion: 4,
    providers: const [_provider],
    eventCursor: _cursor,
    deviceDescriptor: const DeviceDescriptor(
      deviceName: 'Test Host',
      operatingSystem: 'macOS',
      systemVersion: '15.0',
    ),
  );

  @override
  Future<GatewayProvider> describeProvider(String providerId) async => _provider;

  @override
  Future<ProjectPage> listProjects({
    required String providerId,
    String? cursor,
    int limit = 50,
  }) async => ProjectPage(projects: projects, snapshotCursor: _cursor);

  @override
  Future<GatewayProject> getProject(RoutedResourceId project) async =>
      projects.firstWhere((p) => p.resource == project);

  @override
  Future<GatewayProject> createProject({
    required String providerId,
    required String idempotencyKey,
    required String name,
    required List<ProjectRoot> roots,
    Map<String, String> metadata = const {},
  }) => throw UnimplementedError();

  @override
  Future<GatewayProject> updateProject({
    required RoutedResourceId project,
    String? name,
    List<ProjectRoot>? roots,
    Map<String, String>? metadata,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteProject(RoutedResourceId project) async {}

  @override
  Future<ConversationPage> listConversations({
    required String providerId,
    required ConversationProjectFilter projectFilter,
    String? cursor,
    int limit = 50,
  }) async {
    await onListConversations?.call(projectFilter);
    final items = conversations.where((c) => switch (projectFilter) {
      AllConversationFilter() => true,
      StandaloneConversationFilter() => c.project == null,
      ProjectConversationFilter(:final project) => c.project == project,
    }).toList();
    return ConversationPage(conversations: items, snapshotCursor: _cursor);
  }

  @override
  Future<RecentConversationPage> recentConversations({
    required String providerId,
    String? cursor,
    int limit = 20,
  }) async => RecentConversationPage(
    conversations: conversations,
    revision: 'rev-1',
    snapshotCursor: _cursor,
  );

  @override
  Future<ConversationPage> searchConversations({
    required String providerId,
    required String searchTerm,
    String? cursor,
    int limit = 50,
  }) async => ConversationPage(
    conversations: conversations
        .where((c) => c.title.contains(searchTerm))
        .toList(),
    snapshotCursor: _cursor,
  );

  @override
  Future<ConversationSnapshot> getConversation(
    ConversationSummary conversation,
  ) async =>
      onGet?.call(conversation) ??
      ConversationSnapshot(
        snapshotCursor: _cursor,
        detail: ConversationDetail(
          summary: conversation,
          lastEventCursor: _cursor,
        ),
      );

  @override
  Future<ConversationSnapshot> getConversationPage(
    ConversationSummary conversation, {
    required String cursor,
  }) async => ConversationSnapshot(
    snapshotCursor: _cursor,
    detail: ConversationDetail(summary: conversation, lastEventCursor: _cursor),
  );

  @override
  Future<ConversationInteraction> acquireInteraction(
    ConversationSummary conversation,
  ) async => const ConversationInteraction(selection: TurnSendSelection());

  @override
  Future<ConversationSummary> createConversation({
    required String providerId,
    String? title,
    required String permissionLevel,
    String? model,
    String? reasoningEffort,
    String? workspaceRoot,
    String? workspaceMode,
    RoutedResourceId? project,
  }) => throw UnimplementedError();

  @override
  Future<TurnSendReceipt> sendTurn({
    required String providerId,
    required ConversationSummary conversation,
    required String clientRequestId,
    required String capabilityRevision,
    required String text,
    required TurnSendSelection selection,
  }) => throw UnimplementedError();

  @override
  Future<TurnTask> interruptTurn({
    required ConversationSummary conversation,
    required TurnTask turn,
  }) => throw UnimplementedError();

  @override
  Future<GatewayMessage> resolveApproval({
    required GatewayMessage approval,
    required ApprovalDecision decision,
  }) => throw UnimplementedError();

  @override
  Future<void> close() => _events.close();
}
