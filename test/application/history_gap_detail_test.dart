import 'dart:async';

import 'package:codepet_remote/application/conversations/conversation_detail_controller.dart';
import 'package:codepet_remote/application/ports/gateway_client.dart';
import 'package:codepet_remote/core/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'provider_failure_isolation_test.dart'
    show IsolationGateway, chat, sessionFor;

class _HistoryGateway extends IsolationGateway {
  _HistoryGateway() {
    providers = [
      const GatewayProvider(
        id: 'a',
        displayName: 'A',
        status: ProviderStatus.ready,
        capabilities: GatewayCapabilities(
          revision: 'r',
          methods: ['conversation.get'],
        ),
      ),
    ];
  }
  int reads = 0;
  final firstRecovery = Completer<ConversationSnapshot>();

  ConversationSnapshot pageAt(
    ConversationSummary row,
    String text,
    String fence,
  ) => ConversationSnapshot(
    snapshotCursor: fence,
    detail: ConversationDetail(
      summary: row,
      committedMessages: [
        GatewayMessage(
          id: 'm',
          itemId: 'm',
          turnId: 't',
          role: MessageRole.assistant,
          kind: 'message',
          content: text,
          createdAt: DateTime.utc(2026),
          isStreaming: false,
        ),
      ],
    ),
  );

  @override
  Future<ConversationSnapshot> getConversation(ConversationSummary row) async {
    ++reads;
    if (reads == 2) return firstRecovery.future;
    return pageAt(row, reads == 1 ? 'partial' : 'complete', cursor);
  }
}

void main() {
  test('a second gap supersedes an active history fetch and replaces partial output', () async {
    final client = _HistoryGateway();
    final session = sessionFor(client);
    addTearDown(session.dispose);
    await session.connect();
    final row = chat('a', 'test');
    final controller = ConversationDetailController(
      session: session,
      conversation: row,
    );
    addTearDown(controller.dispose);
    await controller.reload();
    expect(controller.detail!.committedMessages.single.content, 'partial');
    client.emit(const GatewayHistoryGapEvent(eventCursor: 'gap-1'));
    client.emit(const GatewayHistoryGapEvent(eventCursor: 'gap-2'));
    expect(client.reads, 2);
    client.firstRecovery.complete(client.pageAt(row, 'obsolete', 'gap-1'));
    await pumpEventQueue();
    expect(client.reads, 3);
    expect(controller.detail!.committedMessages.single.content, 'complete');
    expect(client.connects, 1);
  });
}
