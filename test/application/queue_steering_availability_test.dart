import 'package:codepet_remote/application/conversations/conversation_detail_controller.dart';
import 'package:codepet_remote/application/ports/conversation_input_queue_gateway.dart';
import 'package:codepet_remote/application/ports/gateway_client.dart';
import 'package:codepet_remote/application/sessions/device_session.dart';
import 'package:codepet_remote/core/domain/conversation_input_queue.dart';
import 'package:codepet_remote/core/domain/models.dart';
import 'package:codepet_remote/core/domain/paired_device.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/recent_gateway.dart';

const route = RoutedResourceId(providerId: 'test', nativeResourceId: 'thread');
final turn = TurnTask(id: 'active', providerId: 'test', conversationId: 'thread',
  status: TurnStatus.running, updatedAt: DateTime.utc(2026),
  resource: const RoutedResourceId(providerId: 'test', nativeResourceId: 'active'), conversationResource: route);
ConversationSummary conversation({bool running = true}) => ConversationSummary(
  id: 'thread', providerId: 'test', resource: route, title: 'Test',
  status: running ? ConversationStatus.running : ConversationStatus.idle,
  permissionLevel: 'default', createdAt: DateTime.utc(2026), updatedAt: DateTime.utc(2026),
  activeTurn: running ? turn : null);
final item = ConversationQueuedInput(id: 'queued', sequence: 1, text: 'Steer this input',
  selection: const TurnSendSelection(), capabilityRevision: 'test-1', state: 'queued', createdAt: DateTime.utc(2026));

class SteeringGateway extends RecentGatewayFake implements ConversationInputQueueGatewayClient {
  SteeringGateway({this.supported = true, this.running = true});
  final bool supported, running;
  TurnTask? steered;
  @override
  Future<GatewayHandshake> connect() async => GatewayHandshake(protocolVersion: 4,
    eventCursor: cursor, providers: [GatewayProvider(id: 'test', displayName: 'Test', status: ProviderStatus.ready,
      capabilities: GatewayCapabilities(revision: 'test-1', methods: ['conversation.get', 'turn.send',
        'conversation.inputQueue.enqueue', 'conversation.inputQueue.get',
        if (supported) 'conversation.inputQueue.steer'], turnSend: const TurnSendCapabilities()))],
    deviceDescriptor: const DeviceDescriptor(deviceName: 'Test', operatingSystem: 'Test', systemVersion: '1'));
  @override
  Future<ConversationInteraction> acquireInteraction(ConversationSummary conversation) async =>
    throw StateError('Already running; idle session acquisition unavailable');
  @override
  Future<ConversationSnapshot> getConversation(ConversationSummary _) async =>
    ConversationSnapshot(detail: ConversationDetail(summary: conversation(running: running)), snapshotCursor: cursor);
  @override
  Future<ConversationInputQueue> getInputQueue(ConversationSummary _) async => ConversationInputQueue(
    conversation: route, revision: 1, paused: false, items: [item], recoverableEdits: const [], snapshotCursor: cursor);
  @override
  Future<ConversationQueuedInput> steerInput(ConversationSummary _, {required String itemId,
      required String requestId, required int expectedRevision, required TurnTask turn, required String capabilityRevision}) async {
    expect(expectedRevision, 1); expect(capabilityRevision, 'test-1'); expect(itemId, item.id);
    steered = turn;
    return ConversationQueuedInput(id: item.id, sequence: 1, text: item.text,
      selection: item.selection, capabilityRevision: item.capabilityRevision, state: 'accepted', createdAt: item.createdAt);
  }
}

void main() {
  for (final supported in [true, false]) {
    test('running queue steering capability=$supported survives idle acquire failure', () async {
      final gateway = SteeringGateway(supported: supported);
      final session = DeviceSession(device: const PairedDevice(deviceId: 'test', displayName: 'Test',
        connectionKind: DeviceConnectionKind.demo), clientFactory: () => gateway);
      await session.connect();
      final controller = ConversationDetailController(session: session, conversation: conversation());
      addTearDown(() { controller.dispose(); session.dispose(); });
      await controller.reload(); await pumpEventQueue();
      expect(controller.interactionAcquired, isFalse);
      expect(controller.queueReady, isTrue);
      expect(controller.canSteerQueuedInput, supported);
      if (supported) {
        await controller.steerQueuedInput(item);
        expect(gateway.steered?.resource, turn.resource);
      } else {
        expect(controller.queueSteerDisabledReason, '当前 Provider 不支持引导');
        expect(controller.composerHint, '输入消息加入队列');
      }
    });
  }
  test('one live summary controls status, queue label and steer target', () async {
    final gateway = SteeringGateway();
    final session = DeviceSession(device: const PairedDevice(deviceId: 'test', displayName: 'Test',
        connectionKind: DeviceConnectionKind.demo), clientFactory: () => gateway);
    await session.connect();
    final controller = ConversationDetailController(session: session, conversation: conversation());
    addTearDown(() { controller.dispose(); session.dispose(); });
    await controller.reload();
    await pumpEventQueue();

    // Keep an earlier running turn in history when the terminal event is lost.
    gateway.stream.add(TurnUpsertedEvent(eventCursor: 'e1', turn: turn));
    gateway.stream.add(ConversationUpsertedEvent(eventCursor: 'e2', conversation: conversation(running: false)));
    await pumpEventQueue();
    expect(controller.detail!.turns, isNotEmpty);
    expect(controller.detail!.effectiveStatus, ConversationStatus.idle);
    expect(controller.conversationBlocksSend, isFalse);
    expect(controller.canSteerQueuedInput, isFalse);
    expect(controller.composerHint, isNot(contains('队列')));

    final external = ConversationSummary(id: 'thread', providerId: 'test', resource: route,
        title: 'Test', status: ConversationStatus.running, permissionLevel: 'default',
        createdAt: DateTime.utc(2026), updatedAt: DateTime.utc(2026));
    gateway.stream.add(ConversationUpsertedEvent(eventCursor: 'e3', conversation: external));
    await pumpEventQueue();
    expect(controller.detail!.effectiveStatus, ConversationStatus.running);
    expect(controller.conversationBlocksSend, isTrue);
    expect(controller.canSteerQueuedInput, isFalse);
    expect(controller.composerHint, '输入消息加入队列');
    expect(controller.canSend('next input'), isTrue);

    gateway.stream.add(ConversationUpsertedEvent(eventCursor: 'e4', conversation: conversation()));
    await pumpEventQueue();
    expect(controller.detail!.effectiveStatus, ConversationStatus.running);
    expect(controller.conversationBlocksSend, isTrue);
    expect(controller.canSteerQueuedInput, isTrue);
    expect(controller.composerHint, contains('引导'));
    for (final status in [ConversationStatus.waitingApproval, ConversationStatus.waitingUserInput,
                          ConversationStatus.archived, ConversationStatus.unknown]) {
      final summary = ConversationSummary(id: 'thread', providerId: 'test', resource: route,
          title: 'Test', status: status, permissionLevel: 'default', activeTurn: turn,
          createdAt: DateTime.utc(2026), updatedAt: DateTime.utc(2026));
      gateway.stream.add(ConversationUpsertedEvent(eventCursor: 'state-${status.name}', conversation: summary));
      await pumpEventQueue();
      final waiting = status == ConversationStatus.waitingApproval || status == ConversationStatus.waitingUserInput;
      expect(controller.detail!.effectiveStatus, status);
      expect(controller.willQueueInput, waiting);
      expect(controller.canSend('next'), waiting);
      expect(controller.canSteerQueuedInput, isFalse);
    }
  });

  test('an idle conversation never fabricates a steering target', () async {
    final gateway = SteeringGateway(running: false);
    final session = DeviceSession(device: const PairedDevice(deviceId: 'test', displayName: 'Test',
      connectionKind: DeviceConnectionKind.demo), clientFactory: () => gateway);
    await session.connect();
    final controller = ConversationDetailController(session: session, conversation: conversation(running: false));
    addTearDown(() { controller.dispose(); session.dispose(); });
    await controller.reload(); await pumpEventQueue();
    expect(controller.canSteerQueuedInput, isFalse);
    expect(controller.queueSteerDisabledReason, '没有可引导的活动任务');
  });
}
