import '../../../ui/components/app_surface.dart';
import '../../../ui/theme/app_semantics.dart';
import '../../../ui/layout/app_layout.dart';
import 'package:flutter/material.dart';

import '../../../core/domain/models.dart';
import '../../../application/sessions/device_session.dart';

/// Shared list layout for home, project, chat and search results.
/// Uses a single grouped surface with hairline dividers rather than stacking
/// per-row bordered cards.
class ConversationList extends StatelessWidget {
  const ConversationList({
    super.key,
    required this.conversations,
    required this.onTap,
    required this.itemKey,
    this.onLongPress,
    this.leading = const [],
    this.trailing = const [],
    this.embedded = false,
    this.padding = const EdgeInsets.all(AppLayout.space16),
  });

  final List<ConversationSummary> conversations;
  final ValueChanged<ConversationSummary> onTap;
  final ValueChanged<ConversationSummary>? onLongPress;
  final Key Function(ConversationSummary) itemKey;
  final List<Widget> leading;
  final List<Widget> trailing;
  final bool embedded;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: embedded,
    primary: embedded ? false : null,
    physics: embedded ? const NeverScrollableScrollPhysics() : null,
    padding: padding,
    children: [
      for (final widget in leading) ...[
        widget,
        const SizedBox(height: AppLayout.space10),
      ],
      if (conversations.isNotEmpty)
        AppGroupedList(
          children: [
            for (final conversation in conversations)
              ConversationListItem(
                key: itemKey(conversation),
                conversation: conversation,
                onTap: onTap,
                onLongPress: onLongPress,
                grouped: true,
              ),
          ],
        ),
      for (final widget in trailing) ...[
        const SizedBox(height: AppLayout.space10),
        widget,
      ],
    ],
  );
}

class ConversationListItem extends StatelessWidget {
  const ConversationListItem({
    super.key,
    required this.conversation,
    required this.onTap,
    this.onLongPress,
    this.grouped = false,
  });

  final ConversationSummary conversation;
  final ValueChanged<ConversationSummary> onTap;
  final ValueChanged<ConversationSummary>? onLongPress;
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final tile = _ConversationTile(
      key: Key('conversation-${conversation.id}'),
      conversation: conversation,
      grouped: grouped,
      onTap: () => onTap(conversation),
      onLongPress: onLongPress == null ? null : () => onLongPress!(conversation),
    );
    if (grouped) return tile;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: tile,
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({
    super.key,
    required this.conversation,
    required this.grouped,
    required this.onTap,
    this.onLongPress,
  });

  final ConversationSummary conversation;
  final bool grouped;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: grouped
          ? BorderRadius.zero
          : BorderRadius.circular(AppLayout.cardRadius),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppLayout.space16,
          vertical: AppLayout.space12,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          conversation.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: conversation.readState.unread
                              ? theme.titleStrong
                              : theme.titleRegular,
                        ),
                      ),
                      ConversationIndicators(
                        running: conversationIsInProgress(conversation),
                        unread: conversation.readState.unread,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppLayout.space12),
                Text(
                  relativeConversationTime(conversation.updatedAt),
                  style: theme.timestampText,
                ),
              ],
            ),
            const SizedBox(height: AppLayout.space4),
            if (conversation.preview != null)
              Text(
                conversation.preview!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.mutedCaption,
              )
            else
              HeadTailPath(conversation.workspaceRoot ?? '无 workspaceRoot'),
          ],
        ),
      ),
    );
  }
}

class ConversationIndicators extends StatelessWidget {
  const ConversationIndicators({
    super.key,
    required this.running,
    required this.unread,
  });
  final bool running;
  final bool unread;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (running)
        const Padding(
          padding: EdgeInsets.only(left: AppLayout.space6),
          child: Tooltip(
            message: '运行中',
            child: SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: '运行中',
              ),
            ),
          ),
        ),
      if (unread)
        Padding(
          padding: const EdgeInsets.only(left: AppLayout.space6),
          child: Semantics(
            label: '未读',
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Theme.of(context).semantics.unread,
              ),
            ),
          ),
        ),
    ],
  );
}

class HeadTailPath extends StatelessWidget {
  const HeadTailPath(this.path, {super.key});
  final String path;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).pathText;
    return LayoutBuilder(
      builder: (context, constraints) {
        final characters = path.characters;
        String shortened(int length) {
          if (length >= characters.length) return path;
          final head = (length / 2).ceil();
          return '${characters.take(head)}…${characters.skip(characters.length - (length - head))}';
        }

        final painter = TextPainter(
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        );
        var low = 0;
        var high = characters.length;
        while (low < high) {
          final mid = (low + high + 1) ~/ 2;
          painter.text = TextSpan(text: shortened(mid), style: style);
          painter.layout();
          if (painter.width <= constraints.maxWidth) {
            low = mid;
          } else {
            high = mid - 1;
          }
        }
        painter.dispose();
        return Tooltip(
          message: path,
          child: Text(
            shortened(low),
            semanticsLabel: path,
            maxLines: 1,
            style: style,
          ),
        );
      },
    );
  }
}

String relativeConversationTime(DateTime value, {DateTime? now}) {
  final local = value.toLocal();
  final current = (now ?? DateTime.now()).toLocal();
  final day = DateTime(local.year, local.month, local.day);
  final today = DateTime(current.year, current.month, current.day);
  final difference = today.difference(day).inDays;
  final time =
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  if (difference == 0) return time;
  if (difference == 1) return '昨天';
  if (difference < 7 && difference > 1) return '$difference 天前';
  return '${local.month}/${local.day}';
}
