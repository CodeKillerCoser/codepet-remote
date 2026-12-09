import 'dart:async';

import 'package:codepet_remote/app/codepet_remote_app.dart';
import 'package:codepet_remote/application/ports/conversation_input_queue_gateway.dart';
import 'package:codepet_remote/application/ports/device_identity.dart';
import 'package:codepet_remote/application/ports/device_repository.dart';
import 'package:codepet_remote/application/ports/gateway_client.dart';
import 'package:codepet_remote/application/ports/recent_conversation_gateway.dart';
import 'package:codepet_remote/application/sync/gateway_event_window.dart';
import 'package:codepet_remote/core/domain/connection_traffic.dart';
import 'package:codepet_remote/core/domain/conversation_input_queue.dart';
import 'package:codepet_remote/core/domain/models.dart';
import 'package:codepet_remote/core/domain/paired_device.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Ensure Navigator.push -> GestureBinding.cancelPointer propagates under
  // LiveTestWidgetsFlutterBinding just like on a real device.
  binding.shouldPropagateDevicePointerEvents = true;

  Future<void> settle(WidgetTester tester, {int steps = 10}) async {
    for (var i = 0; i < steps; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> holdLongPress(WidgetTester tester, Finder finder) async {
    final gesture = await tester.startGesture(tester.getCenter(finder));
    await Future<void>.delayed(const Duration(milliseconds: 700));
    await tester.pump();
    await gesture.up();
    await tester.pump();
  }

  testWidgets('Full App Emulator QA - verify every feature end-to-end', (
    tester,
  ) async {
    final studioGateway = _QaGatewayClient(deviceLabel: 'Studio Mac');
    final laptopGateway = _QaGatewayClient(deviceLabel: 'Laptop');
    final registry = _MemoryDeviceRepository([
      const PairedDevice(
        deviceId: 'qa-studio',
        displayName: 'QA Studio Mac',
        connectionKind: DeviceConnectionKind.pairedGateway,
        preferredEndpoint: 'wss://127.0.0.1:9443/gateway',
        tlsFingerprint: 'aa',
        clientId: 'qa-client',
        credentialKeyRef: 'cred-studio',
        autoConnect: true,
        descriptor: DeviceDescriptor(
          deviceName: 'QA Studio Mac',
          operatingSystem: 'macOS',
          systemVersion: '15.0',
        ),
      ),
      const PairedDevice(
        deviceId: 'qa-laptop',
        displayName: 'QA Laptop',
        connectionKind: DeviceConnectionKind.pairedGateway,
        preferredEndpoint: 'wss://127.0.0.1:9444/gateway',
        tlsFingerprint: 'bb',
        clientId: 'qa-client',
        credentialKeyRef: 'cred-laptop',
        autoConnect: true,
        descriptor: DeviceDescriptor(
          deviceName: 'QA Laptop',
          operatingSystem: 'Linux',
          systemVersion: '6.8',
        ),
      ),
    ]);

    await tester.pumpWidget(
      CodePetRemoteApp(
        registry: registry,
        descriptorProvider: _StaticDescriptorProvider(),
        gatewayClientBuilder: ({
          required device,
          required credential,
          required clientDevice,
          required debugAndroidEmulatorGatewayUri,
        }) => device.deviceId == 'qa-studio' ? studioGateway : laptopGateway,
      ),
    );
    await settle(tester, steps: 20);

    // 1. Home renders providers, traffic, projects, recent conversations
    expect(find.byKey(const Key('remote-home')), findsOneWidget);
    expect(find.byKey(const Key('provider-qa-codex')), findsOneWidget);
    expect(find.byKey(const Key('home-connection-traffic')), findsOneWidget);
    expect(find.byKey(const Key('chat-project-card')), findsOneWidget);
    expect(find.text('主项目'), findsOneWidget);
    expect(find.text('分页长会话'), findsWidgets);

    // 2. Device picker dialog switch
    await tester.tap(find.byKey(const Key('home-device-menu')));
    await settle(tester);
    expect(find.byKey(const Key('device-selection-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('device-option-qa-laptop')));
    await settle(tester);
    expect(find.text('Laptop'), findsOneWidget);
    await tester.tap(find.byKey(const Key('home-device-menu')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('device-option-qa-studio')));
    await settle(tester);

    // 3. Recent feed auto-pagination on scroll down
    final initialRecentCalls = studioGateway.recentCalls;
    final homeScroll = find.byKey(const Key('home-content-scroll'));
    await tester.drag(homeScroll, const Offset(0, -1800));
    await settle(tester, steps: 12);
    expect(studioGateway.recentCalls, greaterThan(initialRecentCalls));

    final homeScrollable = tester.state<ScrollableState>(
      find.descendant(of: homeScroll, matching: find.byType(Scrollable)).first,
    );
    homeScrollable.position.jumpTo(0);
    await settle(tester);

    // 4. Long-press action menu on conversation list item: Rename & Delete
    final renameTarget = find.byKey(const Key('conversation-conv-recent-0'));
    await tester.scrollUntilVisible(
      renameTarget,
      300,
      scrollable: find.descendant(of: homeScroll, matching: find.byType(Scrollable)).first,
    );
    await holdLongPress(tester, renameTarget.first);
    await settle(tester);
    expect(find.byKey(const Key('conversation-actions-sheet')), findsOneWidget);
    expect(find.byKey(const Key('conversation-detail')), findsNothing);
    await tester.tap(find.byKey(const Key('conversation-action-rename')));
    await settle(tester);
    await tester.enterText(
      find.byKey(const Key('rename-conversation-input')),
      '改名后的对话',
    );
    await settle(tester, steps: 8);
    await tester.tap(find.byKey(const Key('confirm-rename-conversation')));
    await settle(tester, steps: 15);
    expect(find.byKey(const Key('rename-conversation-input')), findsNothing);
    expect(find.text('改名后的对话'), findsOneWidget);

    await Scrollable.ensureVisible(
      tester.element(find.byKey(const Key('conversation-conv-recent-0')).first),
      alignment: 0.5,
    );
    await settle(tester, steps: 10);
    await holdLongPress(
      tester,
      find.byKey(const Key('conversation-conv-recent-0')).first,
    );
    await settle(tester, steps: 12);
    expect(find.byKey(const Key('conversation-actions-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const Key('conversation-action-delete')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('confirm-delete-conversation')));
    await settle(tester);
    expect(find.byKey(const Key('conversation-conv-recent-0')), findsNothing);
    expect(find.text('改名后的对话'), findsNothing);

    homeScrollable.position.jumpTo(0);
    await settle(tester);

    // 5. Chat detail upward scroll auto-pagination
    final paginatedTile = find.byKey(const Key('conversation-conv-paginated'));
    await tester.scrollUntilVisible(
      paginatedTile,
      300,
      scrollable: find.descendant(of: homeScroll, matching: find.byType(Scrollable)).first,
    );
    await tester.tap(paginatedTile.first);
    await settle(tester, steps: 12);
    expect(find.byKey(const Key('conversation-detail')), findsOneWidget);
    expect(studioGateway.pageCalls, isEmpty);

    for (var i = 0; i < 12; i++) {
      await tester.drag(
        find.byKey(const Key('conversation-detail')),
        const Offset(0, 600),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
    await settle(tester, steps: 12);
    expect(studioGateway.pageCalls, ['page-older-1']);
    expect(find.textContaining('更早历史消息', findRichText: true), findsWidgets);

    await tester.pageBack();
    await settle(tester);

    // 6. Errored conversation snapshot: ZERO loading spinners, NO stop button, composer enabled
    homeScrollable.position.jumpTo(0);
    await settle(tester);
    final erroredTile = find.byKey(const Key('conversation-conv-errored'));
    await tester.scrollUntilVisible(
      erroredTile,
      300,
      scrollable: find.descendant(of: homeScroll, matching: find.byType(Scrollable)).first,
    );
    await tester.tap(erroredTile.first);
    await settle(tester, steps: 15);
    expect(find.text('错误'), findsOneWidget);
    expect(find.text('执行失败'), findsOneWidget);
    expect(find.byKey(const Key('turn-interrupt')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('conversation-detail')),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );

    // 7. Live streaming -> TurnStatus.failed -> ZERO loading spinners (collapsed & expanded)
    final input = find.byKey(const Key('turn-input'));
    expect(tester.widget<TextField>(input).enabled, isTrue);
    studioGateway.failNextSentTurn = true;
    await tester.enterText(input, '触发报错任务');
    await settle(tester, steps: 6);
    await tester.tap(find.byKey(const Key('turn-send')));
    await settle(tester, steps: 16);
    expect(find.text('上游模型连接中断'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('conversation-detail')),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );

    final processToggle = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('process-toggle-'),
    );
    expect(processToggle, findsWidgets);
    await tester.tap(processToggle.last);
    await settle(tester, steps: 8);
    expect(
      find.descendant(
        of: find.byKey(const Key('conversation-detail')),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );

    // 8. Refresh conversation error is visible even when hasEarlier == false
    studioGateway.failNextRefresh = true;
    await tester.tap(find.byKey(const Key('refresh-conversation')));
    await settle(tester, steps: 10);
    expect(find.byKey(const Key('conversation-refresh-error')), findsOneWidget);
    expect(find.textContaining('更新消息失败'), findsOneWidget);

    // 9. Title metadata toggle & Terminal sheet
    await tester.tap(find.byKey(const Key('conversation-title-metadata-toggle')));
    await settle(tester, steps: 8);
    expect(find.byKey(const Key('conversation-title-metadata')), findsOneWidget);
    await tester.tap(find.byKey(const Key('conversation-title-metadata-toggle')));
    await settle(tester, steps: 8);

    await tester.tap(find.byKey(const Key('open-conversation-terminal')));
    await settle(tester, steps: 8);
    expect(find.byKey(const Key('snap-bottom-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const Key('close-snap-sheet')));
    await settle(tester, steps: 8);

    await tester.pageBack();
    await settle(tester, steps: 10);

    // 10. Project conversations screen error state + retry recovery
    homeScrollable.position.jumpTo(0);
    await settle(tester);
    await tester.tap(find.text('失败项目'));
    await settle(tester, steps: 12);
    expect(find.byKey(const Key('project-conversations-error')), findsOneWidget);
    expect(find.text('还没有会话'), findsNothing);
    studioGateway.failProjectListConversations = false;
    await tester.tap(find.byKey(const Key('retry-project-conversations')));
    await settle(tester, steps: 10);
    expect(find.byKey(const Key('project-conversations-error')), findsNothing);
    await tester.pageBack();
    await settle(tester, steps: 10);

    // 11. Project delete failure handled gracefully with toast (no crash)
    studioGateway.failNextProjectDelete = true;
    await tester.tap(find.byKey(const Key('project-menu-qa-codex\u0000proj-fail')));
    await settle(tester);
    await tester.tap(find.text('删除项目'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('confirm-project-delete')));
    await settle(tester, steps: 10);
    expect(find.textContaining('删除项目失败'), findsOneWidget);
    expect(find.text('失败项目'), findsOneWidget);

    // 12. Search screen + long-press menu
    await tester.tap(find.byKey(const Key('home-search')));
    await settle(tester, steps: 8);
    await tester.enterText(find.byKey(const Key('search-input')), '分页');
    await settle(tester, steps: 6);
    await tester.tap(find.byKey(const Key('search-submit')));
    await settle(tester, steps: 10);
    expect(find.byKey(const Key('search-results')), findsOneWidget);
    await holdLongPress(
      tester,
      find.byKey(const Key('conversation-conv-paginated')).first,
    );
    await settle(tester);
    expect(find.byKey(const Key('conversation-actions-sheet')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);
    await tester.pageBack();
    await settle(tester, steps: 8);

    // 13. Drawer -> Settings -> Theme dark & light -> About -> Pair Device -> Device Detail
    await tester.tap(find.byKey(const Key('home-navigation-menu')));
    await settle(tester, steps: 8);
    await tester.tap(find.byKey(const Key('drawer-settings')));
    await settle(tester, steps: 8);
    expect(find.byKey(const Key('settings-list')), findsOneWidget);
    await tester.tap(find.byKey(const Key('theme-mode-selector')));
    await settle(tester, steps: 8);
    await tester.tap(find.byKey(const Key('theme-option-dark')));
    await settle(tester, steps: 8);
    await tester.tap(find.byKey(const Key('theme-mode-selector')));
    await settle(tester, steps: 8);
    await tester.tap(find.byKey(const Key('theme-option-system')));
    await settle(tester, steps: 8);
    await tester.tap(find.byKey(const Key('about-entry')));
    await settle(tester, steps: 8);
    expect(find.byKey(const Key('about-screen')), findsOneWidget);
    await tester.pageBack();
    await settle(tester, steps: 8);
    await tester.pageBack();
    await settle(tester, steps: 8);

    // Drawer remains open -> open Device Management -> Device Detail
    await tester.tap(find.byKey(const Key('drawer-manage-devices')));
    await settle(tester, steps: 8);
    expect(find.byKey(const Key('connected-devices-title')), findsOneWidget);
    await tester.tap(find.byKey(const Key('connected-device-qa-studio')));
    await settle(tester, steps: 8);
    expect(find.byKey(const Key('device-detail')), findsOneWidget);
    await tester.pageBack();
    await settle(tester, steps: 8);
    await tester.pageBack();
    await settle(tester, steps: 8);

    expect(tester.takeException(), isNull);
    debugPrint('FULL_APP_EMULATOR_QA_ALL_PASSED');
  });
}

class _StaticDescriptorProvider implements DeviceDescriptorProvider {
  @override
  Future<DeviceDescriptor> load() async => const DeviceDescriptor(
    deviceName: 'Android Emulator QA',
    operatingSystem: 'Android',
    systemVersion: '16',
  );
}

class _MemoryDeviceRepository implements DeviceRepository {
  _MemoryDeviceRepository(List<PairedDevice> initial)
    : _devices = List.of(initial);
  final List<PairedDevice> _devices;

  @override
  Future<String> loadOrCreateClientId() async => 'qa-client';

  @override
  Future<List<PairedDevice>> load() async => List.unmodifiable(_devices);

  @override
  Future<String?> readCredential(PairedDevice device) async => 'qa-token';

  @override
  Future<void> register(PairedDevice device, String credential) async {
    _devices.removeWhere((d) => d.deviceId == device.deviceId);
    _devices.add(device);
  }

  @override
  Future<void> forget(PairedDevice device) async {
    _devices.removeWhere((d) => d.deviceId == device.deviceId);
  }

  @override
  Future<void> updateHostDescriptor({
    required String deviceId,
    required String clientId,
    required String tlsFingerprint,
    required DeviceDescriptor descriptor,
  }) async {}

  @override
  Future<void> updatePreferredEndpoint({
    required String deviceId,
    required String clientId,
    required String tlsFingerprint,
    required String endpoint,
  }) async {}
}

class _QaGatewayClient
    implements
        GatewayClient,
        ProjectGatewayClient,
        RecentConversationGateway,
        ConversationHistoryGatewayClient,
        ConversationControlGatewayClient,
        ConversationInputQueueGatewayClient,
        ConversationManagementGatewayClient,
        ConnectionMetricsGatewayClient {
  _QaGatewayClient({required this.deviceLabel}) : _now = DateTime.now().toUtc();

  final String deviceLabel;
  final DateTime _now;
  final StreamController<GatewayEvent> _events =
      StreamController<GatewayEvent>.broadcast();
  int _seq = 1;
  int recentCalls = 0;
  final List<String> pageCalls = [];
  bool failNextSentTurn = false;
  bool failNextRefresh = false;
  bool failProjectListConversations = true;
  bool failNextProjectDelete = false;

  String get _cursor => 'qa-$_seq';
  static const _providerId = 'qa-codex';

  RoutedResourceId _res(String id) =>
      RoutedResourceId(providerId: _providerId, nativeResourceId: id);

  late final GatewayProvider _provider = const GatewayProvider(
    id: _providerId,
    displayName: 'QA Codex',
    defaultWorkspaceRoot: '/qa/workspace',
    status: ProviderStatus.ready,
    runtimeVersion: '2.0.0',
    executablePath: '/usr/local/bin/codex',
    authenticationStatus: 'signed-in',
    authenticationDisplayText: 'QA 已登录',
    usageDisplayText: '正常',
    capabilities: GatewayCapabilities(
      revision: 'qa-cap-1',
      methods: [
        'project.list',
        'project.get',
        'project.create',
        'project.update',
        'project.delete',
        'conversation.list',
        'conversation.recent',
        'conversation.search',
        'conversation.get',
        'conversation.create',
        'conversation.rename',
        'conversation.delete',
        'turn.send',
        'turn.interrupt',
        'approval.resolve',
      ],
      turnSend: TurnSendCapabilities(
        accessMode: ProviderChoiceSet(
          options: [
            ProviderChoice(id: 'read-only', displayName: '只读'),
            ProviderChoice(id: 'workspace-write', displayName: '工作区写入'),
          ],
          defaultId: 'workspace-write',
        ),
        reasoningEffort: ProviderChoiceSet(
          options: [
            ProviderChoice(id: 'medium', displayName: '中等'),
            ProviderChoice(id: 'high', displayName: '高'),
          ],
          defaultId: 'medium',
        ),
        modelCatalog: FlatModelCatalog(
          models: [
            ProviderChoice(id: 'qa-fast', displayName: 'QA Fast'),
            ProviderChoice(id: 'qa-pro', displayName: 'QA Pro'),
          ],
          defaultSelection: FlatModelSelection(modelId: 'qa-fast'),
        ),
      ),
    ),
  );

  late final List<GatewayProject> _projects = [
    GatewayProject(
      resource: _res('proj-main'),
      name: '主项目',
      roots: const [ProjectRoot(path: '/qa/main')],
      metadata: const {},
      position: 0,
      createdAt: _now.subtract(const Duration(days: 10)),
      updatedAt: _now.subtract(const Duration(minutes: 5)),
    ),
    GatewayProject(
      resource: _res('proj-fail'),
      name: '失败项目',
      roots: const [ProjectRoot(path: '/qa/fail')],
      metadata: const {},
      position: 1,
      createdAt: _now.subtract(const Duration(days: 9)),
      updatedAt: _now.subtract(const Duration(minutes: 10)),
    ),
  ];

  late final List<ConversationSummary> _conversations = [
    ConversationSummary(
      id: 'conv-paginated',
      providerId: _providerId,
      title: '分页长会话',
      preview: '用于测试向上滑动自动翻页加载历史消息',
      status: ConversationStatus.idle,
      permissionLevel: PermissionLevel.workspaceWrite,
      workspaceRoot: '/qa/main',
      project: _projects.first.resource,
      createdAt: _now.subtract(const Duration(hours: 5)),
      updatedAt: _now.subtract(const Duration(minutes: 1)),
      resource: _res('conv-paginated'),
    ),
    ConversationSummary(
      id: 'conv-errored',
      providerId: _providerId,
      title: '报错状态会话',
      preview: '用于测试对话报错后不残留 loading',
      status: ConversationStatus.error,
      permissionLevel: PermissionLevel.workspaceWrite,
      workspaceRoot: '/qa/main',
      project: _projects.first.resource,
      createdAt: _now.subtract(const Duration(hours: 4)),
      updatedAt: _now.subtract(const Duration(minutes: 2)),
      activeTurn: TurnTask(
        id: 'turn-stale-error',
        providerId: _providerId,
        conversationId: 'conv-errored',
        status: TurnStatus.running,
        updatedAt: _now.subtract(const Duration(minutes: 2)),
      ),
      resource: _res('conv-errored'),
    ),
    for (var i = 0; i < 24; i++)
      ConversationSummary(
        id: 'conv-recent-$i',
        providerId: _providerId,
        title: '历史对话 #$i',
        preview: '摘要内容 $i',
        status: ConversationStatus.idle,
        permissionLevel: PermissionLevel.readOnly,
        createdAt: _now.subtract(Duration(hours: 10 + i)),
        updatedAt: _now.subtract(Duration(minutes: 10 + i)),
        resource: _res('conv-recent-$i'),
      ),
  ];

  @override
  ConnectionTraffic? get connectionTraffic => const ConnectionTraffic(
    channel: 'lan',
    receivedBytes: 4096,
    sentBytes: 1024,
  );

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
    providers: [_provider],
    eventCursor: _cursor,
    deviceDescriptor: DeviceDescriptor(
      deviceName: deviceLabel,
      operatingSystem: 'macOS',
      systemVersion: '15.0',
    ),
  );

  @override
  Future<GatewayProvider> describeProvider(String providerId) async =>
      _provider;

  @override
  Future<ProjectPage> listProjects({
    required String providerId,
    String? cursor,
    int limit = 50,
  }) async => ProjectPage(projects: _projects, snapshotCursor: _cursor);

  @override
  Future<GatewayProject> getProject(RoutedResourceId project) async =>
      _projects.firstWhere((p) => p.resource == project);

  @override
  Future<GatewayProject> createProject({
    required String providerId,
    required String idempotencyKey,
    required String name,
    required List<ProjectRoot> roots,
    Map<String, String> metadata = const {},
  }) async {
    final project = GatewayProject(
      resource: _res('proj-${++_seq}'),
      name: name,
      roots: roots,
      metadata: metadata,
      position: _projects.length,
      createdAt: _now,
      updatedAt: _now,
    );
    _projects.add(project);
    return project;
  }

  @override
  Future<GatewayProject> updateProject({
    required RoutedResourceId project,
    String? name,
    List<ProjectRoot>? roots,
    Map<String, String>? metadata,
  }) async {
    final index = _projects.indexWhere((p) => p.resource == project);
    final current = _projects[index];
    final updated = GatewayProject(
      resource: current.resource,
      name: name ?? current.name,
      roots: roots ?? current.roots,
      metadata: metadata ?? current.metadata,
      position: current.position,
      createdAt: current.createdAt,
      updatedAt: DateTime.now().toUtc(),
    );
    _projects[index] = updated;
    return updated;
  }

  @override
  Future<void> deleteProject(RoutedResourceId project) async {
    if (failNextProjectDelete) {
      failNextProjectDelete = false;
      throw StateError('模拟删除失败');
    }
    _projects.removeWhere((p) => p.resource == project);
  }

  @override
  Future<ConversationSummary> renameConversation({
    required ConversationSummary conversation,
    required String title,
  }) async {
    final index = _conversations.indexWhere((c) => c.id == conversation.id);
    final current = _conversations[index];
    final updated = ConversationSummary(
      id: current.id,
      providerId: current.providerId,
      title: title,
      preview: current.preview,
      status: current.status,
      permissionLevel: current.permissionLevel,
      model: current.model,
      reasoningEffort: current.reasoningEffort,
      workspaceRoot: current.workspaceRoot,
      project: current.project,
      createdAt: current.createdAt,
      updatedAt: DateTime.now().toUtc(),
      activeTurn: current.activeTurn,
      turnSendSelection: current.turnSendSelection,
      resource: current.resource,
      readState: current.readState,
    );
    _conversations[index] = updated;
    return updated;
  }

  @override
  Future<void> deleteConversation(ConversationSummary conversation) async {
    _conversations.removeWhere((c) => c.id == conversation.id);
  }

  @override
  Future<ConversationPage> listConversations({
    required String providerId,
    required ConversationProjectFilter projectFilter,
    String? cursor,
    int limit = 50,
  }) async {
    if (failProjectListConversations &&
        projectFilter is ProjectConversationFilter &&
        projectFilter.project.nativeResourceId == 'proj-fail') {
      throw StateError('项目会话加载超时');
    }
    final items = _conversations.where((c) => switch (projectFilter) {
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
  }) async {
    recentCalls++;
    final offset = cursor == null ? 0 : int.parse(cursor);
    final end = (offset + limit).clamp(0, _conversations.length);
    return RecentConversationPage(
      conversations: _conversations.sublist(offset, end),
      revision: 'rev-1',
      snapshotCursor: _cursor,
      nextCursor: end < _conversations.length ? '$end' : null,
    );
  }

  @override
  Future<ConversationPage> searchConversations({
    required String providerId,
    required String searchTerm,
    String? cursor,
    int limit = 50,
  }) async => ConversationPage(
    conversations: _conversations
        .where((c) => c.title.contains(searchTerm))
        .toList(),
    snapshotCursor: _cursor,
  );

  @override
  Future<ConversationSnapshot> getConversation(
    ConversationSummary conversation,
  ) async {
    if (failNextRefresh) {
      failNextRefresh = false;
      throw StateError('刷新历史失败测试');
    }
    if (conversation.id == 'conv-paginated') {
      return ConversationSnapshot(
        snapshotCursor: _cursor,
        nextCursor: 'page-older-1',
        detail: ConversationDetail(
          summary: conversation,
          committedMessages: [
            for (var i = 0; i < 16; i++)
              GatewayMessage(
                id: 'recent-$i',
                turnId: 'turn-recent-$i',
                role: i.isEven ? MessageRole.user : MessageRole.assistant,
                kind: 'message',
                content: '最新页消息 #$i — 这是较长一段文本确保列表超过一屏高度以便测试滚动翻页。',
                createdAt: _now.subtract(Duration(minutes: 20 - i)),
                isStreaming: false,
                status: 'completed',
              ),
          ],
          lastEventCursor: _cursor,
        ),
      );
    }
    if (conversation.id == 'conv-errored') {
      return ConversationSnapshot(
        snapshotCursor: _cursor,
        detail: ConversationDetail(
          summary: conversation,
          turns: [
            TurnTask(
              id: 'turn-failed-snapshot',
              providerId: _providerId,
              conversationId: conversation.id,
              status: TurnStatus.failed,
              error: const TurnFailure(
                code: 'rate_limited',
                message: 'API 请求频率超限，请稍后重试',
                retryable: true,
              ),
              startedAt: _now.subtract(const Duration(minutes: 3)),
              updatedAt: _now.subtract(const Duration(minutes: 2)),
              completedAt: _now.subtract(const Duration(minutes: 2)),
            ),
          ],
          committedMessages: [
            GatewayMessage(
              id: 'err-user',
              turnId: 'turn-failed-snapshot',
              role: MessageRole.user,
              kind: 'message',
              content: '帮我分析一下构建错误',
              createdAt: _now.subtract(const Duration(minutes: 3)),
              isStreaming: false,
              status: 'completed',
            ),
            GatewayMessage(
              id: 'err-cmd',
              turnId: 'turn-failed-snapshot',
              role: MessageRole.system,
              kind: 'command',
              title: 'flutter build',
              content: 'flutter build apk',
              createdAt: _now.subtract(const Duration(minutes: 3)),
              isStreaming: false,
              status: 'running',
            ),
            GatewayMessage(
              id: 'err-assistant',
              turnId: 'turn-failed-snapshot',
              role: MessageRole.assistant,
              kind: 'message',
              content: '正在检查构建配置…',
              createdAt: _now.subtract(const Duration(minutes: 2)),
              isStreaming: false,
              status: 'running',
            ),
          ],
          lastEventCursor: _cursor,
        ),
      );
    }
    return ConversationSnapshot(
      snapshotCursor: _cursor,
      detail: ConversationDetail(
        summary: conversation,
        committedMessages: [
          GatewayMessage(
            id: 'msg-1',
            turnId: 'turn-1',
            role: MessageRole.user,
            kind: 'message',
            content: '你好',
            createdAt: _now.subtract(const Duration(minutes: 5)),
            isStreaming: false,
            status: 'completed',
          ),
        ],
        lastEventCursor: _cursor,
      ),
    );
  }

  @override
  Future<ConversationSnapshot> getConversationPage(
    ConversationSummary conversation, {
    required String cursor,
  }) async {
    pageCalls.add(cursor);
    return ConversationSnapshot(
      snapshotCursor: _cursor,
      nextCursor: null,
      detail: ConversationDetail(
        summary: conversation,
        committedMessages: [
          for (var i = 0; i < 10; i++)
            GatewayMessage(
              id: 'older-$i',
              turnId: 'turn-older-$i',
              role: i.isEven ? MessageRole.user : MessageRole.assistant,
              kind: 'message',
              content: '更早历史消息 #$i',
              createdAt: _now.subtract(Duration(hours: 2, minutes: 20 - i)),
              isStreaming: false,
              status: 'completed',
            ),
        ],
        lastEventCursor: _cursor,
      ),
    );
  }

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
  }) async {
    final id = 'conv-new-${++_seq}';
    final summary = ConversationSummary(
      id: id,
      providerId: providerId,
      title: title ?? '新对话',
      status: ConversationStatus.idle,
      permissionLevel: permissionLevel,
      workspaceRoot: workspaceRoot,
      project: project,
      createdAt: DateTime.now().toUtc(),
      updatedAt: DateTime.now().toUtc(),
      resource: _res(id),
    );
    _conversations.insert(0, summary);
    return summary;
  }

  @override
  Future<TurnSendReceipt> sendTurn({
    required String providerId,
    required ConversationSummary conversation,
    required String clientRequestId,
    required String capabilityRevision,
    required String text,
    required TurnSendSelection selection,
  }) async {
    final now = DateTime.now().toUtc();
    final turnId = 'turn-live-${++_seq}';
    final turn = TurnTask(
      id: turnId,
      providerId: providerId,
      conversationId: conversation.id,
      status: TurnStatus.running,
      startedAt: now,
      updatedAt: now,
      clientRequestId: clientRequestId,
    );
    final inputItem = GatewayMessage(
      id: 'input-$turnId',
      turnId: turnId,
      role: MessageRole.user,
      kind: 'message',
      content: text,
      createdAt: now,
      isStreaming: false,
      status: 'completed',
    );
    if (failNextSentTurn) {
      failNextSentTurn = false;
      Timer(const Duration(milliseconds: 100), () {
        if (_events.isClosed) return;
        _events.add(
          ConversationItemUpsertedEvent(
            eventCursor: 'qa-${++_seq}',
            conversationId: conversation.id,
            item: GatewayMessage(
              id: 'cmd-$turnId',
              turnId: turnId,
              role: MessageRole.system,
              kind: 'command',
              title: '运行检查',
              content: 'dart analyze',
              createdAt: DateTime.now().toUtc(),
              isStreaming: false,
              status: 'running',
            ),
          ),
        );
        _events.add(
          TurnOutputDeltaEvent(
            eventCursor: 'qa-${++_seq}',
            providerId: providerId,
            conversationId: conversation.id,
            turnId: turnId,
            itemId: 'assistant-$turnId',
            contentId: 'assistant-$turnId:text',
            kind: 'text',
            delta: '开始执行任务…',
          ),
        );
      });
      Timer(const Duration(milliseconds: 280), () {
        if (_events.isClosed) return;
        final failedAt = DateTime.now().toUtc();
        _events.add(
          TurnUpsertedEvent(
            eventCursor: 'qa-${++_seq}',
            turn: TurnTask(
              id: turnId,
              providerId: providerId,
              conversationId: conversation.id,
              status: TurnStatus.failed,
              error: const TurnFailure(
                code: 'provider_error',
                message: '上游模型连接中断',
                retryable: true,
              ),
              startedAt: now,
              updatedAt: failedAt,
              completedAt: failedAt,
              clientRequestId: clientRequestId,
            ),
          ),
        );
      });
    }
    return TurnSendReceipt(
      clientRequestId: clientRequestId,
      turn: turn,
      inputItem: inputItem,
      effectiveSelection: selection,
    );
  }

  @override
  Future<TurnTask> interruptTurn({
    required ConversationSummary conversation,
    required TurnTask turn,
  }) async => TurnTask(
    id: turn.id,
    providerId: turn.providerId,
    conversationId: turn.conversationId,
    status: TurnStatus.interrupted,
    updatedAt: DateTime.now().toUtc(),
    completedAt: DateTime.now().toUtc(),
  );

  @override
  Future<GatewayMessage> resolveApproval({
    required GatewayMessage approval,
    required ApprovalDecision decision,
  }) async => approval;

  @override
  Future<ConversationInputQueue> getInputQueue(
    ConversationSummary conversation,
  ) async => ConversationInputQueue(
    conversation: conversation.resource!,
    revision: 1,
    snapshotCursor: _cursor,
    paused: false,
    items: const [],
    recoverableEdits: const [],
  );

  @override
  Future<ConversationQueuedInput> enqueueInput(
    ConversationSummary conversation,
    PendingQueueSubmission submission,
  ) async => throw UnimplementedError();

  @override
  Future<ConversationQueuedInput> withdrawInput(
    ConversationSummary conversation, {
    required String itemId,
    required String requestId,
    required int expectedRevision,
    required bool edit,
  }) async => throw UnimplementedError();

  @override
  Future<ConversationInputQueue> acknowledgeInputEdit(
    ConversationSummary conversation, {
    required String itemId,
  }) async => throw UnimplementedError();

  @override
  Future<ConversationQueuedInput> steerInput(
    ConversationSummary conversation, {
    required String itemId,
    required String requestId,
    required int expectedRevision,
    required TurnTask turn,
    required String capabilityRevision,
  }) async => throw UnimplementedError();

  @override
  Future<ConversationInputQueue> resumeInputQueue(
    ConversationSummary conversation, {
    required int expectedRevision,
  }) async => throw UnimplementedError();

  @override
  Future<void> close() async {
    await _events.close();
  }
}
