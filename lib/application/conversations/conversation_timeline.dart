import '../../core/domain/models.dart';

sealed class ConversationTimelineBlock {
  const ConversationTimelineBlock({
    required this.id,
    required this.turnId,
    required this.sourceItemIds,
    required this.isStreaming,
    this.status,
  });

  final String id;
  final String turnId;
  final List<String> sourceItemIds;
  final bool isStreaming;
  final String? status;

  bool get isRunning {
    if (status != null && _terminalItemStatuses.contains(status)) return false;
    return isStreaming || status == 'running' || status == 'pending';
  }
}

const Set<String> _terminalItemStatuses = {
  'completed',
  'failed',
  'interrupted',
  'declined',
  'denied',
  'approved',
  'expired',
};

final class UserMessageBlock extends ConversationTimelineBlock {
  const UserMessageBlock({
    required super.id,
    required super.turnId,
    required super.sourceItemIds,
    required super.isStreaming,
    required this.text,
    this.attachments = const [],
    super.status,
  });

  final String text;
  final List<GatewayMessageContent> attachments;
}

final class AssistantMessageBlock extends ConversationTimelineBlock {
  const AssistantMessageBlock({
    required super.id,
    required super.turnId,
    required super.sourceItemIds,
    required super.isStreaming,
    required this.text,
    this.attachments = const [],
    super.status,
  });

  final String text;
  final List<GatewayMessageContent> attachments;

  AssistantMessageBlock append(AssistantMessageBlock other) =>
      AssistantMessageBlock(
        id: id,
        turnId: turnId,
        sourceItemIds: [...sourceItemIds, ...other.sourceItemIds],
        isStreaming: isStreaming || other.isStreaming,
        attachments: [...attachments, ...other.attachments],
        text: [text, other.text].where((part) => part.isNotEmpty).join('\n\n'),
        status: other.status ?? status,
      );
}

final class ReasoningBlock extends ConversationTimelineBlock {
  const ReasoningBlock({
    required super.id,
    required super.turnId,
    required super.sourceItemIds,
    required super.isStreaming,
    required this.summary,
    super.status,
  });

  final String summary;
}

final class TimelineApproval {
  const TimelineApproval({
    required this.id,
    required this.title,
    required this.status,
    this.description,
  });

  final String id;
  final String title;
  final String? description;
  final String? status;
}

final class CommandBlock extends ConversationTimelineBlock {
  const CommandBlock({
    required super.id,
    required super.turnId,
    required super.sourceItemIds,
    required super.isStreaming,
    required this.title,
    required this.command,
    required this.output,
    this.tool,
    this.approval,
    super.status,
  });

  final String title;
  final String command;
  final String output;
  final GatewayToolInvocation? tool;
  final TimelineApproval? approval;
}

final class ToolBlock extends ConversationTimelineBlock {
  const ToolBlock({
    required super.id,
    required super.turnId,
    required super.sourceItemIds,
    required super.isStreaming,
    required this.title,
    required this.summary,
    required this.detail,
    this.tool,
    this.approval,
    super.status,
  });

  final String title;
  final String summary;
  final String detail;
  final GatewayToolInvocation? tool;
  final TimelineApproval? approval;
}

final class FileChangesBlock extends ConversationTimelineBlock {
  const FileChangesBlock({
    required super.id,
    required super.turnId,
    required super.sourceItemIds,
    required super.isStreaming,
    required this.title,
    required this.summary,
    super.status,
  });

  final String title;
  final String summary;
}

final class ApprovalBlock extends ConversationTimelineBlock {
  const ApprovalBlock({
    required super.id,
    required super.turnId,
    required super.sourceItemIds,
    required super.isStreaming,
    required this.title,
    required this.description,
    super.status,
  });

  final String title;
  final String description;
}

final class UnknownActivityBlock extends ConversationTimelineBlock {
  const UnknownActivityBlock({
    required super.id,
    required super.turnId,
    required super.sourceItemIds,
    required super.isStreaming,
    required this.title,
    required this.detail,
    super.status,
  });

  final String title;
  final String detail;
}

final class TurnFailureBlock extends ConversationTimelineBlock {
  const TurnFailureBlock({required super.id, required super.turnId,
    required this.message, required this.retryable, this.errorCode, this.completedAt})
      : super(sourceItemIds: const [], isStreaming: false, status: 'failed');
  final String message;
  final bool retryable;
  final String? errorCode;
  final DateTime? completedAt;
}

final class TurnProcessBlock extends ConversationTimelineBlock {
  const TurnProcessBlock({required super.id, required super.turnId,
    required this.children, this.duration, required this.completed})
      : super(sourceItemIds: const [], isStreaming: !completed);
  final List<ConversationTimelineBlock> children;
  final Duration? duration;
  final bool completed;
}

class FileChangeSummary {
  const FileChangeSummary({required this.count, required this.details});
  final int count;
  final List<String> details;
}

final class ConversationTimelineProjector {
  const ConversationTimelineProjector();

  List<ConversationTimelineBlock> project(ConversationDetail detail, {bool mergeAssistantMessages = true}) {
    final items = _mergeItems(detail.messages);
    final attachedApprovals = <String, TimelineApproval>{};
    final attachableIds = <String>{
      for (final item in items)
        if (item.kind == 'command' || item.kind == 'tool') ...[
          item.id,
          if (item.itemId != null) item.itemId!,
        ],
    };
    for (final item in items) {
      if (item.kind != 'approval' ||
          item.relatedItemId == null ||
          !attachableIds.contains(item.relatedItemId)) {
        continue;
      }
      attachedApprovals[item.relatedItemId!] = _approval(item);
    }

    final blocks = <ConversationTimelineBlock>[];
    for (final item in items.expand(_splitTextContents)) {
      if (item.kind == 'approval' &&
          item.relatedItemId != null &&
          attachedApprovals.containsKey(item.relatedItemId)) {
        continue;
      }
      final approval = attachedApprovals[item.id] ??
          (item.itemId == null ? null : attachedApprovals[item.itemId!]);
      final block = _blockFor(item, approval);
      if (mergeAssistantMessages && block is AssistantMessageBlock &&
          blocks.isNotEmpty &&
          blocks.last is AssistantMessageBlock) {
        final previous = blocks.last as AssistantMessageBlock;
        if (previous.turnId == block.turnId) {
          blocks[blocks.length - 1] = previous.append(block);
          continue;
        }
      }
      blocks.add(block);
    }
    return List.unmodifiable(blocks);
  }

  /// Display grouping is separate from the lossless semantic projection.
  List<ConversationTimelineBlock> projectForDisplay(ConversationDetail detail) {
    final blocks = project(detail, mergeAssistantMessages: false).where((block) => block is! FileChangesBlock &&
      !(block is ReasoningBlock && (block.summary.trim().isEmpty ||
        const {'completed', 'running', 'pending'}.contains(block.summary.trim().toLowerCase())))).toList();
    final turns = {for (final turn in detail.turns) turn.id: turn};
    final active = detail.summary.activeTurn;
    if (active != null && !turns.containsKey(active.id)) turns[active.id] = active;
    final result = <ConversationTimelineBlock>[];
    var start = 0;
    while (start < blocks.length) {
      var end = start + 1;
      while (end < blocks.length && blocks[end].turnId == blocks[start].turnId &&
          blocks[end] is! UserMessageBlock) { end++; }
      final rawGroup = blocks.sublist(start, end);
      final turn = turns[rawGroup.first.turnId];
      final turnTerminal = turn?.status.isTerminal == true;
      final conversationErroredOrArchived =
          detail.activeTurn?.id != rawGroup.first.turnId &&
          (detail.effectiveStatus == ConversationStatus.error ||
              detail.effectiveStatus == ConversationStatus.archived);
      final settledStatus = turn?.status == TurnStatus.failed ||
              (!turnTerminal && detail.effectiveStatus == ConversationStatus.error)
          ? 'failed'
          : turn?.status == TurnStatus.interrupted
              ? 'interrupted'
              : 'completed';
      final group = (turnTerminal || conversationErroredOrArchived)
          ? [for (final block in rawGroup) _retireBlock(block, settledStatus)]
          : rawGroup;
      final completed = turnTerminal ||
          conversationErroredOrArchived ||
          (!group.any((block) => block.isRunning) &&
              detail.activeTurn?.id != group.first.turnId &&
              detail.effectiveStatus != ConversationStatus.running);
      final duration = turn?.startedAt != null && turn?.completedAt != null
        ? turn!.completedAt!.difference(turn.startedAt!) : null;
      final process = <ConversationTimelineBlock>[];
      void flushProcess() {
        if (process.isEmpty) return;
        result.add(TurnProcessBlock(id: 'process-${process.first.id}',
          turnId: group.first.turnId, children: List.unmodifiable(process),
          duration: duration != null && !duration.isNegative ? duration : null,
          completed: completed));
        process.clear();
      }
      // Text remains visible even when reasoning/tools/status events follow it.
      // Fold only activity blocks, preserving their order relative to replies.
      for (final block in group) {
        if (block is UserMessageBlock || block is AssistantMessageBlock ||
            block is ApprovalBlock) {
          flushProcess();
          result.add(block);
        } else {
          process.add(block);
        }
      }
      flushProcess();
      start = end;
    }
    // Failures are separate from assistant/process output, including attempts
    // with no native history item. Merge by turn identity, never by message text.
    for (final turn in turns.values.where((turn) => turn.status == TurnStatus.failed)) {
      final message = turn.error?.message ?? turn.displaySummary;
      final failure = TurnFailureBlock(id: 'failure-${turn.id}', turnId: turn.id,
        message: message == null || message.trim().isEmpty
          ? '执行失败，Provider 未提供具体原因。' : message,
        retryable: turn.error?.retryable ?? false, errorCode: turn.error?.code,
        completedAt: turn.completedAt);
      final index = result.lastIndexWhere((block) => block.turnId == turn.id);
      result.insert(index < 0 ? result.length : index + 1, failure);
    }
    return result;
  }

  ConversationTimelineBlock _retireBlock(
    ConversationTimelineBlock block,
    String settledStatus,
  ) {
    if (!block.isRunning) return block;
    final nextStatus = block.status == 'running' || block.status == 'pending'
        ? settledStatus
        : block.status;
    return switch (block) {
      UserMessageBlock value => UserMessageBlock(
        id: value.id,
        turnId: value.turnId,
        sourceItemIds: value.sourceItemIds,
        isStreaming: false,
        text: value.text,
        attachments: value.attachments,
        status: nextStatus,
      ),
      AssistantMessageBlock value => AssistantMessageBlock(
        id: value.id,
        turnId: value.turnId,
        sourceItemIds: value.sourceItemIds,
        isStreaming: false,
        text: value.text,
        attachments: value.attachments,
        status: nextStatus,
      ),
      ReasoningBlock value => ReasoningBlock(
        id: value.id,
        turnId: value.turnId,
        sourceItemIds: value.sourceItemIds,
        isStreaming: false,
        summary: value.summary,
        status: nextStatus,
      ),
      CommandBlock value => CommandBlock(
        id: value.id,
        turnId: value.turnId,
        sourceItemIds: value.sourceItemIds,
        isStreaming: false,
        title: value.title,
        command: value.command,
        output: value.output,
        tool: value.tool,
        approval: value.approval,
        status: nextStatus,
      ),
      ToolBlock value => ToolBlock(
        id: value.id,
        turnId: value.turnId,
        sourceItemIds: value.sourceItemIds,
        isStreaming: false,
        title: value.title,
        summary: value.summary,
        detail: value.detail,
        tool: value.tool,
        approval: value.approval,
        status: nextStatus,
      ),
      FileChangesBlock value => FileChangesBlock(
        id: value.id,
        turnId: value.turnId,
        sourceItemIds: value.sourceItemIds,
        isStreaming: false,
        title: value.title,
        summary: value.summary,
        status: nextStatus,
      ),
      ApprovalBlock value => ApprovalBlock(
        id: value.id,
        turnId: value.turnId,
        sourceItemIds: value.sourceItemIds,
        isStreaming: false,
        title: value.title,
        description: value.description,
        status: nextStatus,
      ),
      UnknownActivityBlock value => UnknownActivityBlock(
        id: value.id,
        turnId: value.turnId,
        sourceItemIds: value.sourceItemIds,
        isStreaming: false,
        title: value.title,
        detail: value.detail,
        status: nextStatus,
      ),
      TurnFailureBlock value => value,
      TurnProcessBlock value => TurnProcessBlock(
        id: value.id,
        turnId: value.turnId,
        children: [for (final child in value.children) _retireBlock(child, settledStatus)],
        duration: value.duration,
        completed: true,
      ),
    };
  }

  FileChangeSummary fileChanges(ConversationDetail detail) {
    var count = 0;
    final details = <String>{};
    for (final item in _mergeItems(detail.messages).where((item) => item.kind == 'file-change')) {
      final text = _contentsOf(item).map((content) => content.displayText)
        .where((text) => text.trim().isNotEmpty).join('\n');
      final match = RegExp(r'^\s*(\d+) file change\(s\)\s*$', caseSensitive: false).firstMatch(text);
      count += match == null ? 1 : int.parse(match.group(1)!);
      if (text.trim().isNotEmpty && match == null &&
          !const {'completed', 'running', 'pending'}.contains(text.trim().toLowerCase())) {
        details.add(text);
      }
    }
    return FileChangeSummary(count: count, details: details.toList());
  }

  // A stream item can carry several content kinds. Item kind is inferred from
  // its first delta; it must not turn a later text block into hidden reasoning.
  Iterable<GatewayMessage> _splitTextContents(GatewayMessage item) sync* {
    if (item.role == MessageRole.user ||
        !const {'message', 'reasoning'}.contains(item.kind) ||
        !item.contents.any((c) => c.kind == 'reasoning-summary') ||
        !item.contents.any((c) => c.kind == 'text')) {
      yield item;
      return;
    }
    for (final content in item.contents) {
      yield GatewayMessage(
        id: '${item.id}:content:${content.id}', itemId: item.itemId ?? item.id,
        turnId: item.turnId, role: MessageRole.assistant,
        kind: switch (content.kind) {
          'text' => 'message', 'reasoning-summary' => 'reasoning', _ => item.kind,
        },
        content: content.displayText, contents: [content], contentIds: [content.id],
        createdAt: item.createdAt, isStreaming: item.isStreaming,
        isLiveOutput: item.isLiveOutput, status: item.status,
      );
    }
  }

  List<GatewayMessage> _mergeItems(List<GatewayMessage> messages) {
    final order = <String>[];
    final byKey = <String, GatewayMessage>{};
    for (final message in messages) {
      final key = '${message.turnId}\u0000${message.itemId ?? message.id}';
      final current = byKey[key];
      if (current == null) {
        order.add(key);
        byKey[key] = message;
        continue;
      }
      final contents = <GatewayMessageContent>[
        ..._contentsOf(current),
      ];
      for (final incoming in _contentsOf(message)) {
        final index = contents.indexWhere((content) => content.id == incoming.id);
        if (index == -1) {
          contents.add(incoming);
        } else if (message.isLiveOutput) {
          contents[index] = incoming;
        }
      }
      final nextStatus = message.status ?? current.status;
      final terminalStatus =
          nextStatus != null && _terminalItemStatuses.contains(nextStatus);
      byKey[key] = GatewayMessage(
        id: current.id,
        itemId: current.itemId ?? message.itemId,
        turnId: current.turnId,
        role: current.role == MessageRole.system ? message.role : current.role,
        kind: current.kind == 'unknown' ? message.kind : current.kind,
        content: contents.map((content) => content.displayText).join('\n'),
        createdAt: current.createdAt,
        isStreaming: terminalStatus
            ? false
            : message.isLiveOutput
                ? current.isStreaming || message.isStreaming
                : message.isStreaming,
        isLiveOutput: current.isLiveOutput || message.isLiveOutput,
        contentIds: contents.map((content) => content.id).toList(growable: false),
        contents: contents,
        title: current.title ?? message.title,
        status: nextStatus,
        approvalStatus: message.approvalStatus ?? current.approvalStatus,
        approvalDescription:
            message.approvalDescription ?? current.approvalDescription,
        relatedItemId: current.relatedItemId ?? message.relatedItemId,
        sequence: current.sequence ?? message.sequence,
        tool: message.tool ?? current.tool,
        meta: message.meta ?? current.meta,
      );
    }
    return [for (final key in order) byKey[key]!];
  }

  ConversationTimelineBlock _blockFor(
    GatewayMessage item,
    TimelineApproval? approval,
  ) {
    final common = (
      id: item.id,
      turnId: item.turnId,
      sourceItemIds: [item.id, if (item.itemId != null) item.itemId!],
      isStreaming: item.isStreaming,
      status: item.status,
    );
    final contents = _contentsOf(item);
    switch (item.kind) {
      case 'message':
        final text = _textFor(contents, const {'text', 'activity-summary'});
        if (item.role == MessageRole.user) {
          return UserMessageBlock(
            id: common.id,
            turnId: common.turnId,
            sourceItemIds: common.sourceItemIds,
            isStreaming: common.isStreaming,
            text: text,
            attachments: List.unmodifiable(contents.where((content) =>
                const {'image', 'audio', 'resource-link', 'embedded-resource'}
                    .contains(content.kind))),
            status: common.status,
          );
        }
        return AssistantMessageBlock(
          id: common.id,
          turnId: common.turnId,
          sourceItemIds: common.sourceItemIds,
          isStreaming: common.isStreaming,
          text: text,
          attachments: List.unmodifiable(contents.where((content) =>
              const {'image', 'audio', 'resource-link', 'embedded-resource'}
                  .contains(content.kind))),
          status: common.status,
        );
      case 'reasoning':
        return ReasoningBlock(
          id: common.id,
          turnId: common.turnId,
          sourceItemIds: common.sourceItemIds,
          isStreaming: common.isStreaming,
          summary: _textFor(
            contents,
            const {'reasoning-summary', 'text', 'activity-summary'},
          ),
          status: common.status,
        );
      case 'command':
        return CommandBlock(
          id: common.id,
          turnId: common.turnId,
          sourceItemIds: common.sourceItemIds,
          isStreaming: common.isStreaming,
          title: item.title ?? '命令执行',
          command: _commandInputText(item.tool),
          output: _toolOutcomeText(item.tool).isNotEmpty
              ? _toolOutcomeText(item.tool)
              : _textFor(contents, const {'output'}),
          tool: item.tool,
          approval: approval,
          status: common.status,
        );
      case 'tool':
        return ToolBlock(
          id: common.id,
          turnId: common.turnId,
          sourceItemIds: common.sourceItemIds,
          isStreaming: common.isStreaming,
          title: item.title ?? '工具调用',
          summary: _textFor(contents, const {'activity-summary', 'text'}),
          detail: _toolOutcomeText(item.tool).isNotEmpty
              ? _toolOutcomeText(item.tool)
              : _textFor(contents, const {'output'}),
          tool: item.tool,
          approval: approval,
          status: common.status,
        );
      case 'file-change':
        return FileChangesBlock(
          id: common.id,
          turnId: common.turnId,
          sourceItemIds: common.sourceItemIds,
          isStreaming: common.isStreaming,
          title: item.title ?? '文件已更改',
          summary: _textFor(contents, const {
            'activity-summary',
            'text',
            'output',
          }),
          status: common.status,
        );
      case 'approval':
        final approval = _approval(item);
        return ApprovalBlock(
          id: common.id,
          turnId: common.turnId,
          sourceItemIds: common.sourceItemIds,
          isStreaming: common.isStreaming,
          title: approval.title,
          description: approval.description ?? '',
          status: approval.status,
        );
      default:
        return UnknownActivityBlock(
          id: common.id,
          turnId: common.turnId,
          sourceItemIds: common.sourceItemIds,
          isStreaming: common.isStreaming,
          title: item.title ?? '活动',
          detail: _textFor(contents, const {
            'text',
            'reasoning-summary',
            'command',
            'output',
            'activity-summary',
          }),
          status: common.status,
        );
    }
  }

  TimelineApproval _approval(GatewayMessage item) => TimelineApproval(
        id: item.id,
        title: item.title ?? '需要审批',
        description: item.approvalDescription ??
            _textFor(_contentsOf(item), const {'text', 'activity-summary'}),
        status: item.approvalStatus ?? item.status,
      );

  List<GatewayMessageContent> _contentsOf(GatewayMessage item) {
    if (item.contents.isNotEmpty) return item.contents;
    final fallbackId = item.contentId ??
        (item.contentIds.isEmpty ? item.id : item.contentIds.first);
    return [
      GatewayMessageContent(
        id: fallbackId,
        kind: _legacyContentKind(item.kind),
        text: item.content,
      ),
    ];
  }

  String _textFor(
    List<GatewayMessageContent> contents,
    Set<String> acceptedKinds,
  ) =>
      contents
          .where((content) => acceptedKinds.contains(content.kind))
          .map((content) => content.displayText)
          .where((text) => text.trim().isNotEmpty)
          .join('\n\n');

  String _toolOutcomeText(GatewayToolInvocation? tool) {
    final outcome = tool?.outcome;
    if (outcome == null) return '';
    return outcome.content
        .map((content) {
          final truncation = content.truncation;
          if (truncation == null) return content.displayText;
          return '${content.displayText}\n'
              '[内容已截断：originalBytes=${truncation.originalBytes}, '
              'retainedBytes=${truncation.retainedBytes}, '
              'strategy=${truncation.strategy}]';
        })
        .where((value) => value.isNotEmpty)
        .join('\n\n');
  }

  String _commandInputText(GatewayToolInvocation? tool) {
    final input = tool?.input;
    if (input is! GatewayCommandToolInput) return '';
    final truncation = input.truncation;
    if (truncation == null) return input.command;
    return '${input.command}\n'
        '[内容已截断：originalBytes=${truncation.originalBytes}, '
        'retainedBytes=${truncation.retainedBytes}, '
        'strategy=${truncation.strategy}]';
  }

  String _legacyContentKind(String itemKind) => switch (itemKind) {
        'reasoning' => 'reasoning-summary',
        'command' => 'command',
        'tool' || 'file-change' || 'approval' => 'activity-summary',
        _ => 'text',
      };
}
