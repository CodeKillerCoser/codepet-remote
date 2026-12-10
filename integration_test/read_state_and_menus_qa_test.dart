import 'dart:async';

import 'package:codepet_remote/app/codepet_remote_app.dart';
import 'package:codepet_remote/application/ports/device_identity.dart';
import 'package:codepet_remote/application/ports/device_repository.dart';
import 'package:codepet_remote/application/ports/gateway_client.dart';
import 'package:codepet_remote/application/ports/recent_conversation_gateway.dart';
import 'package:codepet_remote/application/sync/gateway_event_window.dart';
import 'package:codepet_remote/core/domain/connection_traffic.dart';
import 'package:codepet_remote/core/domain/models.dart';
import 'package:codepet_remote/core/domain/paired_device.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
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

  Finder unreadDotIn(Finder parent) => find.descendant(
    of: parent,
    matching: find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == '未读',
    ),
  );

  testWidgets(
    'Emulator QA: read/unread clears after opening and project/conversation long-press menus open',
    (tester) async {
      final gateway = _ReadStateQaGatewayClient();
      final registry = _MemoryDeviceRepository([
        const PairedDevice(
          deviceId: 'qa-host',
          displayName: 'QA Mac',
          connectionKind: DeviceConnectionKind.pairedGateway,
          preferredEndpoint: 'wss://127.0.0.1:9443/gateway',
          tlsFingerprint: 'aa',
          clientId: 'qa-client',
          credentialKeyRef: 'cred-host',
          autoConnect: true,
          descriptor: DeviceDescriptor(
            deviceName: 'QA Mac',
            operatingSystem: 'macOS',
            systemVersion: '15.0',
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
          }) => gateway,
        ),
      );
      await settle(tester, steps: 20);

      expect(find.byKey(const Key('remote-home')), findsOneWidget);

      // 1. AGY Hub unread conversation (provider-scoped activityVersion format)
      final agyTile = find.byKey(const Key('conversation-conv-agy-unread'));
      expect(agyTile, findsOneWidget);
      expect(
        unreadDotIn(agyTile),
        findsOneWidget,
        reason: 'AGY conversation should start unread before tapping',
      );

      await tester.tap(agyTile);
      await settle(tester, steps: 15);
      expect(find.text('AGY 未读会话'), findsWidgets);

      // Navigate back to Home
      await tester.tap(find.byTooltip('Back').first);
      await settle(tester, steps: 15);
      expect(find.byKey(const Key('remote-home')), findsOneWidget);

      expect(
        gateway.markReadCalls,
        contains('conv-agy-unread@a1b2c3d4e5f6:conv-agy-unread:2'),
        reason:
            'Opening AGY unread conversation must call conversation.markRead with provider activityVersion',
      );
      expect(
        unreadDotIn(find.byKey(const Key('conversation-conv-agy-unread'))),
        findsNothing,
        reason: 'Unread dot must clear after viewing AGY conversation',
      );

      // 2. Cached conversation becomes unread on refresh, then tapped again
      final cachedTile = find.byKey(const Key('conversation-conv-cached'));
      expect(cachedTile, findsOneWidget);
      await tester.tap(cachedTile);
      await settle(tester, steps: 15);
      await tester.tap(find.byTooltip('Back').first);
      await settle(tester, steps: 15);

      // Simulate new unread activity arriving on recent refresh while cached
      gateway.markCachedConversationUnread();
      await tester.tap(find.byIcon(Icons.refresh_rounded).first);
      await settle(tester, steps: 15);
      expect(
        unreadDotIn(find.byKey(const Key('conversation-conv-cached'))),
        findsOneWidget,
        reason: 'Cached conversation should display unread dot after refresh',
      );

      await tester.tap(find.byKey(const Key('conversation-conv-cached')));
      await settle(tester, steps: 15);
      await tester.tap(find.byTooltip('Back').first);
      await settle(tester, steps: 15);

      expect(
        gateway.markReadCalls,
        contains('conv-cached@a1b2c3d4e5f6:conv-cached:2'),
        reason:
            'Re-opening a cached conversation that became unread must call markRead',
      );
      expect(
        unreadDotIn(find.byKey(const Key('conversation-conv-cached'))),
        findsNothing,
        reason: 'Unread dot on cached conversation must clear after opening',
      );

      // 3. Project long-press menu
      final projectTile = find.byKey(const Key('project-agy-hub\u0000proj-1'));
      expect(projectTile, findsOneWidget);
      await holdLongPress(tester, projectTile);
      await settle(tester, steps: 10);
      expect(
        find.byKey(const Key('project-actions-sheet')),
        findsOneWidget,
        reason: 'Long-pressing a project row must open the project actions sheet',
      );
      await tester.tapAt(const Offset(20, 40));
      await settle(tester, steps: 8);

      // 4. Conversation long-press menu
      await holdLongPress(
        tester,
        find.byKey(const Key('conversation-conv-agy-unread')),
      );
      await settle(tester, steps: 10);
      expect(
        find.byKey(const Key('conversation-actions-sheet')),
        findsOneWidget,
        reason:
            'Long-pressing a conversation row must open the conversation actions sheet',
      );
    },
  );
}

class _StaticDescriptorProvider implements DeviceDescriptorProvider {
  @override
  Future<DeviceDescriptor> load() async => const DeviceDescriptor(
    deviceName: 'Android Emulator',
    operatingSystem: 'Android',
    systemVersion: '16',
  );
}

class _MemoryDeviceRepository implements DeviceRepository {
  _MemoryDeviceRepository(List<PairedDevice> initial) : _devices = [...initial];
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

class _ReadStateQaGatewayClient
    implements
        GatewayClient,
        ProjectGatewayClient,
        RecentConversationGateway,
        ConversationHistoryGatewayClient,
        ConversationControlGatewayClient,
        ConversationReadGatewayClient,
        ConnectionMetricsGatewayClient {
  final StreamController<GatewayEvent> _events =
      StreamController<GatewayEvent>.broadcast();
  final List<String> markReadCalls = [];
  int _rev = 1;
  bool _agyUnread = true;
  bool _cachedUnread = false;
  String _cachedActivityVersion = 'a1b2c3d4e5f6:conv-cached:1';

  static final DateTime _now = DateTime.utc(2026, 12, 10, 8, 0);

  static RoutedResourceId _res(String id) =>
      RoutedResourceId(providerId: 'agy-hub', nativeResourceId: id);

  static const GatewayProvider _provider = GatewayProvider(
    id: 'agy-hub',
    displayName: 'Antigravity Hub',
    status: ProviderStatus.ready,
    capabilitiesLoaded: true,
    capabilities: GatewayCapabilities(
      revision: 'rev-1',
      methods: [
        'project.list',
        'project.get',
        'project.create',
        'project.update',
        'project.delete',
        'conversation.list',
        'conversation.get',
        'conversation.create',
        'conversation.recent',
        'conversation.markRead',
        'conversation.acquireInteraction',
        'turn.send',
      ],
      conversationCreate: ConversationCreateCapabilities(
        supportsTitle: true,
        workspaceMode: ProviderChoiceSet(
          defaultId: 'local',
          options: [
            ProviderChoice(id: 'local', displayName: 'Local folder'),
            ProviderChoice(id: 'worktree', displayName: 'Worktree'),
          ],
        ),
      ),
    ),
  );

  void markCachedConversationUnread() {
    _cachedUnread = true;
    _cachedActivityVersion = 'a1b2c3d4e5f6:conv-cached:2';
  }

  ConversationSummary _agySummary({ConversationReadState? readState}) =>
      ConversationSummary(
        id: 'conv-agy-unread',
        providerId: 'agy-hub',
        title: 'AGY 未读会话',
        preview: '来自 Antigravity Hub 的新回复',
        status: ConversationStatus.idle,
        permissionLevel: PermissionLevel.workspaceWrite,
        workspaceRoot: '/Users/wangxin/Documents/codepet-remote',
        project: _res('proj-1'),
        createdAt: _now.subtract(const Duration(hours: 1)),
        updatedAt: _now.subtract(const Duration(minutes: 2)),
        resource: _res('conv-agy-unread'),
        readState: readState ??
            ConversationReadState(
              unread: _agyUnread,
              activityVersion: 'a1b2c3d4e5f6:conv-agy-unread:2',
            ),
      );

  ConversationSummary _cachedSummary({ConversationReadState? readState}) =>
      ConversationSummary(
        id: 'conv-cached',
        providerId: 'agy-hub',
        title: '缓存会话',
        preview: '之前已经打开过的会话',
        status: ConversationStatus.idle,
        permissionLevel: PermissionLevel.workspaceWrite,
        workspaceRoot: '/Users/wangxin/Documents/codepet-remote',
        project: _res('proj-1'),
        createdAt: _now.subtract(const Duration(hours: 2)),
        updatedAt: _now.subtract(const Duration(minutes: 5)),
        resource: _res('conv-cached'),
        readState: readState ??
            ConversationReadState(
              unread: _cachedUnread,
              activityVersion: _cachedActivityVersion,
            ),
      );

  @override
  ConnectionTraffic? get connectionTraffic => const ConnectionTraffic(
    channel: 'lan',
    receivedBytes: 4096,
    sentBytes: 1024,
  );
  @override
  Stream<GatewayEvent> get events => _events.stream;
  @override
  String? get latestEventCursor => 'e0';
  @override
  GatewayEventWindow openEventWindow() =>
      GatewayEventWindow.forStream('e0', events);

  @override
  Future<GatewayHandshake> connect() async => GatewayHandshake(
    protocolVersion: 4,
    providers: [_provider],
    eventCursor: 'e0',
    deviceDescriptor: const DeviceDescriptor(
      deviceName: 'QA Mac',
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
  }) async => ProjectPage(
    projects: [
      GatewayProject(
        resource: _res('proj-1'),
        name: 'codepet-remote',
        roots: const [ProjectRoot(path: '/Users/wangxin/Documents/codepet-remote')],
        metadata: const {},
        createdAt: _now,
        updatedAt: _now,
        position: 0,
      ),
    ],
    snapshotCursor: 'e0',
  );

  @override
  Future<GatewayProject> getProject(RoutedResourceId project) async =>
      (await listProjects(providerId: project.providerId)).projects.single;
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
  Future<void> deleteProject(RoutedResourceId project) =>
      throw UnimplementedError();

  @override
  Future<RecentConversationPage> recentConversations({
    required String providerId,
    String? cursor,
    int limit = 20,
  }) async => RecentConversationPage(
    conversations: [_agySummary(), _cachedSummary()],
    revision: 'recent-rev-${_rev++}',
    snapshotCursor: 'e0',
  );

  @override
  Future<ConversationPage> listConversations({
    required String providerId,
    required ConversationProjectFilter projectFilter,
    String? cursor,
    int limit = 50,
  }) async => ConversationPage(
    conversations: [_agySummary(), _cachedSummary()],
    snapshotCursor: 'e0',
  );

  @override
  Future<ConversationPage> searchConversations({
    required String providerId,
    required String searchTerm,
    String? cursor,
    int limit = 50,
  }) async => ConversationPage(conversations: const [], snapshotCursor: 'e0');

  @override
  Future<ConversationSnapshot> getConversation(
    ConversationSummary conversation,
  ) async {
    // Reproduce real Host behavior where conversation.get decorates
    // readState from Host's SQLite store ('activity-0', unread: false)
    // instead of the provider's own read authority.
    const hostFallbackReadState = ConversationReadState(
      unread: false,
      activityVersion: 'activity-0',
    );
    final summary = conversation.id == 'conv-agy-unread'
        ? _agySummary(readState: hostFallbackReadState)
        : _cachedSummary(readState: hostFallbackReadState);
    return ConversationSnapshot(
      detail: ConversationDetail(
        summary: summary,
        committedMessages: [
          GatewayMessage(
            id: 'msg-${conversation.id}',
            turnId: 'turn-1',
            role: MessageRole.assistant,
            kind: 'message',
            content: '你好，这是一条测试回复。',
            createdAt: _now,
            isStreaming: false,
            status: 'completed',
          ),
        ],
        lastEventCursor: 'e0',
      ),
      snapshotCursor: 'e0',
    );
  }

  @override
  Future<ConversationSnapshot> getConversationPage(
    ConversationSummary conversation, {
    required String cursor,
  }) => throw UnimplementedError();

  @override
  Future<ConversationReadState> markConversationRead(
    ConversationSummary conversation,
  ) async {
    final version = conversation.readState.activityVersion;
    markReadCalls.add('${conversation.id}@$version');
    if (conversation.id == 'conv-agy-unread') {
      _agyUnread = false;
    } else if (conversation.id == 'conv-cached') {
      _cachedUnread = false;
    }
    return ConversationReadState(unread: false, activityVersion: version);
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
  }) async => approval;

  @override
  Future<void> close() async {
    await _events.close();
  }
}
