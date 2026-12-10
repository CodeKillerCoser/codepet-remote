import 'package:flutter/material.dart';

import '../../../application/sessions/device_session.dart';
import '../../../core/domain/models.dart';
import '../../../ui/layout/app_layout.dart';
import '../../../ui/theme/app_semantics.dart';
import '../../common/app_toast.dart';

enum _ConversationAction { markRead, rename, delete }

Future<void> showConversationActionsSheet(
  BuildContext context, {
  required DeviceSession session,
  required ConversationSummary conversation,
  ValueChanged<ConversationSummary>? onRenamed,
  ValueChanged<ConversationSummary>? onDeleted,
}) async {
  final canMarkRead = conversation.readState.unread;
  final canRename = session.canRenameConversation(conversation);
  final canDelete = session.canDeleteConversation(conversation);
  final action = await showModalBottomSheet<_ConversationAction>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final colors = theme.colorScheme;
      return SafeArea(
        child: Padding(
          key: const Key('conversation-actions-sheet'),
          padding: AppLayout.selectionSheetPadding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppLayout.space12,
                  0,
                  AppLayout.space12,
                  AppLayout.space8,
                ),
                child: Text(
                  conversation.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              if (canMarkRead)
                ListTile(
                  key: const Key('conversation-action-mark-read'),
                  leading: const Icon(Icons.mark_chat_read_outlined),
                  title: const Text('标记为已读'),
                  onTap: () => Navigator.of(
                    sheetContext,
                  ).pop(_ConversationAction.markRead),
                ),
              ListTile(
                key: const Key('conversation-action-rename'),
                enabled: canRename,
                leading: const Icon(Icons.edit_outlined),
                title: const Text('重命名'),
                subtitle: canRename
                    ? null
                    : const Text('当前 Host / Provider 暂不支持重命名会话'),
                onTap: canRename
                    ? () => Navigator.of(
                        sheetContext,
                      ).pop(_ConversationAction.rename)
                    : null,
              ),
              ListTile(
                key: const Key('conversation-action-delete'),
                enabled: canDelete,
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: canDelete ? colors.error : null,
                ),
                title: Text(
                  '删除会话',
                  style: canDelete
                      ? theme.textTheme.bodyLarge?.copyWith(color: colors.error)
                      : null,
                ),
                subtitle: canDelete
                    ? null
                    : const Text('当前 Host / Provider 暂不支持删除会话'),
                onTap: canDelete
                    ? () => Navigator.of(
                        sheetContext,
                      ).pop(_ConversationAction.delete)
                    : null,
              ),
            ],
          ),
        ),
      );
    },
  );
  if (!context.mounted || action == null) return;
  switch (action) {
    case _ConversationAction.markRead:
      try {
        await session.markConversationRead(conversation);
        if (context.mounted) {
          AppToast.show(
            type: AppToastType.success,
            duration: const Duration(seconds: 2),
            content: const TextSpan(text: '已标记为已读'),
          );
        }
      } catch (error) {
        if (context.mounted) {
          AppToast.show(
            type: AppToastType.error,
            duration: const Duration(seconds: 3),
            content: TextSpan(text: '标记已读失败：$error'),
          );
        }
      }
    case _ConversationAction.rename:
      final updated = await showDialog<ConversationSummary>(
        context: context,
        builder: (_) => _RenameConversationDialog(
          session: session,
          conversation: conversation,
        ),
      );
      if (updated != null) {
        onRenamed?.call(updated);
        if (context.mounted) {
          AppToast.show(
            type: AppToastType.success,
            duration: const Duration(seconds: 2),
            content: const TextSpan(text: '会话已重命名'),
          );
        }
      }
    case _ConversationAction.delete:
      final deleted = await showDialog<bool>(
        context: context,
        builder: (_) => _DeleteConversationDialog(
          session: session,
          conversation: conversation,
        ),
      );
      if (deleted == true) {
        onDeleted?.call(conversation);
        if (context.mounted) {
          AppToast.show(
            type: AppToastType.success,
            duration: const Duration(seconds: 2),
            content: const TextSpan(text: '会话已删除'),
          );
        }
      }
  }
}

class _RenameConversationDialog extends StatefulWidget {
  const _RenameConversationDialog({
    required this.session,
    required this.conversation,
  });

  final DeviceSession session;
  final ConversationSummary conversation;

  @override
  State<_RenameConversationDialog> createState() =>
      _RenameConversationDialogState();
}

class _RenameConversationDialogState extends State<_RenameConversationDialog> {
  late final TextEditingController _controller;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.conversation.title);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _error = '会话名称不能为空');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final updated = await widget.session.renameConversation(
        conversation: widget.conversation,
        title: trimmed,
      );
      if (mounted) Navigator.of(context).pop(updated);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = error.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('重命名会话'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('rename-conversation-input'),
            controller: _controller,
            enabled: !_saving,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(labelText: '会话名称'),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppLayout.space12),
            Text(_error!, style: Theme.of(context).errorText),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const Key('confirm-rename-conversation'),
        onPressed: _saving ? null : _submit,
        child: _saving
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('保存'),
      ),
    ],
  );
}

class _DeleteConversationDialog extends StatefulWidget {
  const _DeleteConversationDialog({
    required this.session,
    required this.conversation,
  });

  final DeviceSession session;
  final ConversationSummary conversation;

  @override
  State<_DeleteConversationDialog> createState() =>
      _DeleteConversationDialogState();
}

class _DeleteConversationDialogState extends State<_DeleteConversationDialog> {
  bool _deleting = false;
  String? _error;

  Future<void> _confirm() async {
    if (_deleting) return;
    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      await widget.session.deleteConversation(widget.conversation);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _deleting = false;
          _error = error.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('删除会话？'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('将删除“${widget.conversation.title}”，此操作无法撤销。'),
          if (_error != null) ...[
            const SizedBox(height: AppLayout.space12),
            Text(_error!, style: Theme.of(context).errorText),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _deleting ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('confirm-delete-conversation'),
          style: FilledButton.styleFrom(
            backgroundColor: colors.error,
            foregroundColor: colors.onError,
          ),
          onPressed: _deleting ? null : _confirm,
          child: _deleting
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('删除'),
        ),
      ],
    );
  }
}
