import 'dart:async';

import 'package:codepet_remote/application/ports/gateway_client.dart';
import 'package:codepet_remote/application/sessions/device_session.dart';
import 'package:codepet_remote/application/sync/gateway_event_window.dart';
import 'package:codepet_remote/core/domain/models.dart';
import 'package:codepet_remote/core/domain/paired_device.dart';
import 'package:codepet_remote/features/common/app_toast.dart';
import 'package:codepet_remote/features/home/remote_home_screen.dart';
import 'package:codepet_remote/gateway/demo_gateway_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'long-pressing a conversation in Recent opens rename and delete menu and mutates state',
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
      await tester.runAsync(() => session.connect());

      Future<void> pumpFrames([int count = 8]) async {
        for (var i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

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
      await pumpFrames();

      final targetTile = find.byKey(const Key('conversation-demo-idle'));
      expect(targetTile, findsOneWidget);
      await tester.ensureVisible(targetTile);
      await pumpFrames();

      // Long-press opens the action sheet with Rename and Delete.
      await tester.longPress(targetTile);
      await pumpFrames();
      expect(find.byKey(const Key('conversation-actions-sheet')), findsOneWidget);
      expect(find.byKey(const Key('conversation-action-rename')), findsOneWidget);
      expect(find.byKey(const Key('conversation-action-delete')), findsOneWidget);

      // Rename flow
      await tester.tap(find.byKey(const Key('conversation-action-rename')));
      await pumpFrames();
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.enterText(
        find.byKey(const Key('rename-conversation-input')),
        '改名后的会话',
      );
      await tester.tap(find.byKey(const Key('confirm-rename-conversation')));
      await pumpFrames();
      expect(find.text('改名后的会话'), findsOneWidget);

      // Delete flow (immediately while toast is visible!)
      await tester.longPress(targetTile);
      await pumpFrames();
      expect(find.byKey(const Key('conversation-actions-sheet')), findsOneWidget);
      await tester.tap(find.byKey(const Key('conversation-action-delete')));
      await pumpFrames();
      await tester.tap(find.byKey(const Key('confirm-delete-conversation')));
      await pumpFrames();
      expect(targetTile, findsNothing);
      expect(find.text('改名后的会话'), findsNothing);

      // Flush 2s toast auto-dismiss timer cleanly.
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await tester.pump();
    },
  );

  testWidgets(
    'long-pressing when Host/Provider lacks rename/delete capabilities shows disabled explanations',
    (tester) async {
      final client = _UnsupportedManagementClient();
      final session = DeviceSession(
        device: const PairedDevice(
          deviceId: 'host-v4',
          displayName: 'Host v4',
          connectionKind: DeviceConnectionKind.demo,
        ),
        clientFactory: () => client,
        autoReconnect: false,
      );
      await session.connect();

      Future<void> pumpFrames([int count = 8]) async {
        for (var i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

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
      await pumpFrames();

      // Open standalone chat screen ("聊天")
      await tester.tap(find.byKey(const Key('chat-project-card')));
      await pumpFrames();

      final tile = find.byKey(const Key('conversation-v4-conv'));
      expect(tile, findsOneWidget);
      await tester.longPress(tile);
      await pumpFrames();

      expect(find.byKey(const Key('conversation-actions-sheet')), findsOneWidget);
      expect(find.text('重命名'), findsOneWidget);
      expect(find.text('删除会话'), findsOneWidget);
      expect(find.text('当前 Host / Provider 暂不支持重命名会话'), findsOneWidget);
      expect(find.text('当前 Host / Provider 暂不支持删除会话'), findsOneWidget);

      // Long press must NOT accidentally navigate into ConversationDetailScreen.
      expect(find.byKey(const Key('conversation-detail')), findsNothing);

      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await client.close();
      await tester.pump();
    },
  );

  testWidgets(
    'long-pressing a project row opens the project actions sheet with edit and delete options',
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
      await tester.runAsync(() => session.connect());

      Future<void> pumpFrames([int count = 8]) async {
        for (var i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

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
      await pumpFrames();

      final project = session.selectedProviderProjects.first;
      final projectTile = find.byKey(Key('project-${project.key}'));
      expect(projectTile, findsOneWidget);

      await tester.longPress(projectTile);
      await pumpFrames();

      expect(find.byKey(const Key('project-actions-sheet')), findsOneWidget);
      expect(find.byKey(const Key('project-action-create')), findsOneWidget);
      expect(find.byKey(const Key('project-action-edit')), findsOneWidget);
      expect(find.byKey(const Key('project-action-delete')), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await tester.pump();
    },
  );
}

class _UnsupportedManagementClient implements GatewayClient {
  final StreamController<GatewayEvent> _events =
      StreamController<GatewayEvent>.broadcast();

  static const _provider = GatewayProvider(
    id: 'codex',
    displayName: 'Codex',
    status: ProviderStatus.ready,
    capabilities: GatewayCapabilities(
      revision: 'r1',
      methods: ['conversation.list', 'conversation.get'],
    ),
  );

  @override
  Stream<GatewayEvent> get events => _events.stream;

  @override
  String? get latestEventCursor => 'c1';

  @override
  GatewayEventWindow openEventWindow() =>
      GatewayEventWindow.forStream('c1', events);

  @override
  Future<GatewayHandshake> connect() async => const GatewayHandshake(
    protocolVersion: 4,
    providers: [_provider],
    eventCursor: 'c1',
    deviceDescriptor: DeviceDescriptor(
      deviceName: 'V4 Host',
      operatingSystem: 'macOS',
      systemVersion: '15.0',
    ),
  );

  @override
  Future<GatewayProvider> describeProvider(String providerId) async =>
      _provider;

  @override
  Future<ConversationPage> listConversations({
    required String providerId,
    required ConversationProjectFilter projectFilter,
    String? cursor,
    int limit = 50,
  }) async => ConversationPage(
    conversations: [
      ConversationSummary(
        id: 'v4-conv',
        providerId: 'codex',
        title: '旧协议会话',
        status: ConversationStatus.idle,
        permissionLevel: PermissionLevel.readOnly,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 2),
        resource: const RoutedResourceId(
          providerId: 'codex',
          nativeResourceId: 'v4-conv',
        ),
      ),
    ],
    snapshotCursor: 'c1',
  );

  @override
  Future<ConversationPage> searchConversations({
    required String providerId,
    required String searchTerm,
    String? cursor,
    int limit = 50,
  }) async => const ConversationPage(conversations: [], snapshotCursor: 'c1');

  @override
  Future<ConversationSnapshot> getConversation(
    ConversationSummary conversation,
  ) async => ConversationSnapshot(
    detail: ConversationDetail(summary: conversation),
    snapshotCursor: 'c1',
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
  }) async => throw UnimplementedError();

  @override
  Future<TurnSendReceipt> sendTurn({
    required String providerId,
    required ConversationSummary conversation,
    required String clientRequestId,
    required String capabilityRevision,
    required String text,
    required TurnSendSelection selection,
  }) async => throw UnimplementedError();

  @override
  Future<void> close() async {
    await _events.close();
  }
}
