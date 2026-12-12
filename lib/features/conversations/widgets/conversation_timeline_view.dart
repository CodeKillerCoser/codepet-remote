import '../../../ui/theme/app_markdown_theme.dart';
import '../../../ui/theme/app_semantics.dart';
import '../../../ui/components/app_surface.dart';
import '../../../ui/layout/app_layout.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../application/conversations/conversation_timeline.dart';
import '../../../core/domain/models.dart';
import '../../common/app_toast.dart';
import '../../../application/files/file_links.dart';
import '../../files/workspace_browser.dart';
import '../../common/sticky_detail_header.dart';

class ConversationTimelineBlockView extends StatelessWidget {
  const ConversationTimelineBlockView({
    super.key,
    required this.block,
    this.allowCopy = true,
  });

  final ConversationTimelineBlock block;
  final bool allowCopy;

  @override
  Widget build(BuildContext context) => switch (block) {
        UserMessageBlock value => _UserMessage(block: value),
        AssistantMessageBlock value => _AssistantMessage(block: value, allowCopy: allowCopy),
        TurnFailureBlock value => _TurnFailure(block: value),
        TurnProcessBlock value => _TurnProcess(block: value),
        ReasoningBlock value => _ReasoningActivity(block: value),
        CommandBlock value => _CommandActivity(block: value),
        ToolBlock value => _ToolActivity(block: value),
        FileChangesBlock value => _FileChangesActivity(block: value),
        ApprovalBlock value => _ApprovalActivity(block: value),
        UnknownActivityBlock value => _UnknownActivity(block: value),
      };
}

class _TurnFailure extends StatelessWidget {
  const _TurnFailure({required this.block});
  final TurnFailureBlock block;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      child: AppSurface(
        color: Theme.of(context).errorSurface,
        border: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.error_outline, color: colors.error, size: 20),
            const SizedBox(width: AppLayout.space8),
            Expanded(child: Text('执行失败', style: Theme.of(context).bodyEmphasis.copyWith(color: colors.error))),
          ]),
          const SizedBox(height: AppLayout.space8),
          SelectableText(block.message, style: Theme.of(context).errorText),
          if (block.retryable) ...[
            const SizedBox(height: AppLayout.space8),
            Text('可稍后重新发送。', style: Theme.of(context).errorText),
          ],
          if (block.completedAt != null) ...[
            const SizedBox(height: AppLayout.space4),
            Text('${MaterialLocalizations.of(context).formatShortDate(block.completedAt!.toLocal())} '
              '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(block.completedAt!.toLocal()))}',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.error)),
          ],
        ]),
      ),
    );
  }
}

class _UserMessage extends StatelessWidget {
  const _UserMessage({required this.block});

  final UserMessageBlock block;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.82,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(AppLayout.bubbleRadius),
                  topRight: Radius.circular(AppLayout.bubbleRadius),
                  bottomLeft: Radius.circular(AppLayout.bubbleRadius),
                  bottomRight: Radius.circular(AppLayout.bubbleTailRadius),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppLayout.space14,
                  vertical: AppLayout.space10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (block.attachments.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final attachment in block.attachments)
                            _UserAttachmentLabel(attachment: attachment),
                        ],
                      ),
                    if (block.attachments.isNotEmpty && block.text.isNotEmpty)
                      const SizedBox(height: AppLayout.space8),
                    if (block.text.isNotEmpty)
                      _MarkdownContent(
                        data: block.text,
                        textStyle: Theme.of(context).chatMessageBody,
                      ),
                  ],
                ),
              ),
            ),

          ],
        ),
      ),
    );
  }
}

class _UserAttachmentLabel extends StatelessWidget {
  const _UserAttachmentLabel({required this.attachment});

  final GatewayMessageContent attachment;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(attachment.uri ?? '');
    final fallback = switch (attachment.kind) {
      'image' => '图片附件',
      'audio' => '音频附件',
      _ => '文件附件',
    };
    final name = attachment.name?.trim();
    final label = name?.isNotEmpty == true
        ? name!
        : uri != null && uri.scheme != 'data' && uri.pathSegments.isNotEmpty
            ? uri.pathSegments.last
            : fallback;
    final path = workspaceLink(attachment.uri);
    final access = WorkspaceScope.of(context);
    if (path != null && access != null) {
      return _FileChip(path: path, label: label, access: access);
    }
    return Tooltip(
      message: label,
      child: Chip(
        key: ValueKey('user-attachment-${attachment.id}'),
        avatar: Icon(switch (attachment.kind) {
          'image' => Icons.image_outlined,
          'audio' => Icons.audio_file_outlined,
          _ => Icons.insert_drive_file_outlined,
        }, size: 18),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

class _FileChip extends StatelessWidget {
  const _FileChip({required this.path, required this.access, this.label});
  final String path;
  final String? label;
  final WorkspaceAccess access;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: path,
    child: ActionChip(
      avatar: const Icon(Icons.insert_drive_file_outlined, size: 18),
      label: Text(label ?? path.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis),
      onPressed: () => access.preview(context, path),
    ),
  );
}

class _MessageFiles extends StatelessWidget {
  const _MessageFiles(this.block);
  final AssistantMessageBlock block;
  @override
  Widget build(BuildContext context) {
    final access = WorkspaceScope.of(context);
    if (access == null) return const SizedBox.shrink();
    final paths = <String, String?>{
      if (!block.isRunning)
        for (final path in messageFilePaths(block.text)) path: null,
      for (final file in block.attachments)
        if (workspaceLink(file.uri) case final String path) path: file.name,
    };
    if (paths.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: AppLayout.space8,
      children: [
        for (final entry in paths.entries)
          _FileChip(path: entry.key, label: entry.value, access: access),
      ],
    );
  }
}

class _AssistantMessage extends StatelessWidget {
  const _AssistantMessage({required this.block, required this.allowCopy});

  final AssistantMessageBlock block;
  final bool allowCopy;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppLayout.space4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _MarkdownContent(
              data: block.text,
              textStyle: Theme.of(context).chatMessageBody,
            ),
            _MessageFiles(block),
            if ((allowCopy && !block.isRunning) || block.isRunning) ...[
              const SizedBox(height: AppLayout.space4),
              Row(
                children: [
                  if (allowCopy && !block.isRunning) _CopyAction(text: block.text),
                  if (block.isRunning) ...[
                    const SizedBox(width: AppLayout.space4),
                    const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      );
}

class _TurnProcess extends StatefulWidget {
  const _TurnProcess({required this.block});
  final TurnProcessBlock block;
  @override
  State<_TurnProcess> createState() => _TurnProcessState();
}

class _TurnProcessState extends State<_TurnProcess> {
  bool _expanded = false;
  final _headerKey = GlobalKey();

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (!_expanded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final headerContext = _headerKey.currentContext;
        if (mounted && headerContext != null) {
          Scrollable.ensureVisible(headerContext,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
        }
      });
    }
  }
  @override
  void didUpdateWidget(_TurnProcess oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.block.completed && widget.block.completed) _expanded = false;
  }
  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    final duration = block.duration;
    final seconds = duration?.inSeconds;
    final label = seconds == null ? '执行过程' :
      '用时 ${seconds ~/ 60 > 0 ? '${seconds ~/ 60}分 ' : ''}${seconds % 60}秒';
    final expanded = !block.completed || _expanded;
    final content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (expanded)
        for (final child in block.children)
          Padding(padding: const EdgeInsets.only(bottom: AppLayout.space4),
            child: ConversationTimelineBlockView(key: ValueKey(child.id), block: child, allowCopy: false)),
    ]);
    if (!block.completed) return content;
    final theme = Theme.of(context);
    final header = Material(
      key: _headerKey,
      color: theme.scaffoldBackgroundColor,
      surfaceTintColor: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppLayout.space4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Material(
            color: theme.badgeSurface,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key('process-toggle-${block.id}'),
              onTap: _toggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppLayout.space12,
                  vertical: AppLayout.space6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 14,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppLayout.space6),
                    Text(label, style: theme.mutedCaption),
                    const SizedBox(width: AppLayout.space4),
                    Icon(
                      expanded
                          ? Icons.expand_more_rounded
                          : Icons.chevron_right_rounded,
                      size: 16,
                      color: theme.colorScheme.outline,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return expanded ? StickyDetailHeader(header: header, content: content) : header;
  }
}

class FileChangeSummaryView extends StatelessWidget {
  const FileChangeSummaryView({super.key, required this.summary});
  final FileChangeSummary summary;
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: ActionChip(
      avatar: const Icon(Icons.difference_outlined, size: 16),
      label: Text('文件变更 · ${summary.count} 次'),
      onPressed: summary.details.isEmpty ? null : () => showModalBottomSheet<void>(
        context: context, showDragHandle: true, useSafeArea: true,
        builder: (context) => SingleChildScrollView(
          padding: const EdgeInsets.all(AppLayout.space16),
          child: SelectableText(summary.details.join('\n\n')),
        )),
    ),
  );
}

class _ReasoningActivity extends StatefulWidget {
  const _ReasoningActivity({required this.block});

  final ReasoningBlock block;

  @override
  State<_ReasoningActivity> createState() => _ReasoningActivityState();
}

class _ReasoningActivityState extends State<_ReasoningActivity> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => _ExpandableActivity(
        icon: Icons.psychology_outlined,
        title: widget.block.isRunning ? '正在思考' : '思考过程',
        status: widget.block.status,
        running: widget.block.isRunning,
        expanded: _expanded,
        onToggle: () => setState(() => _expanded = !_expanded),
        child: _MarkdownContent(data: widget.block.summary),
      );
}

class _CommandActivity extends StatelessWidget {
  const _CommandActivity({required this.block});

  final CommandBlock block;

  @override
  Widget build(BuildContext context) {
    return _ToolActivityLauncher(
      key: Key('timeline-command-${block.id}'),
      icon: Icons.terminal_outlined,
      title: block.tool?.name ?? block.title,
      command: block.tool?.input is GatewayCommandToolInput
        ? (block.tool!.input as GatewayCommandToolInput).command : block.command,
      status: block.status,
      running: block.isRunning,
      onOpen: () => _showToolDetails(
        context,
        icon: Icons.terminal_outlined,
        title: block.title,
        status: block.status,
        running: block.isRunning,
        child: _CommandDetails(block: block),
      ),
      approval: block.approval,
    );
  }
}

class _ToolActivity extends StatelessWidget {
  const _ToolActivity({required this.block});

  final ToolBlock block;

  @override
  Widget build(BuildContext context) {
    return _ToolActivityLauncher(
      icon: Icons.build_outlined,
      title: block.tool?.name ?? block.title,
      command: switch (block.tool?.input) {
        GatewayCommandToolInput input => input.command,
        GatewayStructuredToolInput input => jsonEncode(input.value),
        GatewayOpaqueToolInput input => input.value,
        _ => block.summary,
      },
      status: block.status,
      running: block.isRunning,
      onOpen: () => _showToolDetails(
        context,
        icon: Icons.build_outlined,
        title: block.title,
        status: block.status,
        running: block.isRunning,
        child: _ToolInvocationDetails(
          tool: block.tool,
          fallback: [block.summary, block.detail]
              .where((part) => part.isNotEmpty)
              .join('\n\n'),
        ),
      ),
      approval: block.approval,
    );
  }
}

class _ToolActivityLauncher extends StatelessWidget {
  const _ToolActivityLauncher({
    super.key,
    required this.icon,
    required this.title,
    required this.command,
    required this.status,
    required this.running,
    required this.onOpen,
    this.approval,
  });

  final IconData icon;
  final String title;
  final String command;
  final String? status;
  final bool running;
  final VoidCallback onOpen;
  final TimelineApproval? approval;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: theme.badgeSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppLayout.compactRadius),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppLayout.space10,
                vertical: AppLayout.space8,
              ),
              child: Row(
                children: [
                  Icon(icon, size: 15, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: AppLayout.space8),
                  if (command.isNotEmpty) ...[
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 120),
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.bodyEmphasis.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppLayout.space8),
                    Expanded(
                      child: Text(
                        command.replaceAll('\n', ' '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.codeText.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ] else
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.bodyEmphasis.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  const SizedBox(width: AppLayout.space8),
                  if (running)
                    SizedBox.square(
                      dimension: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        color: theme.colorScheme.outline,
                      ),
                    )
                  else
                    Icon(
                      status == 'failed'
                          ? Icons.warning_amber_rounded
                          : status == 'completed'
                              ? Icons.check_rounded
                              : Icons.remove_rounded,
                      size: 16,
                      semanticLabel: status == null ? null : _statusLabel(status!),
                      color: status == 'failed'
                          ? theme.colorScheme.error
                          : status == 'completed'
                              ? theme.semantics.success
                              : theme.colorScheme.outline,
                    ),
                ],
              ),
            ),
          ),
        ),
        if (approval != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppLayout.space4,
              AppLayout.space4,
              AppLayout.space4,
              AppLayout.space8,
            ),
            child: _AttachedApproval(approval: approval!),
          ),
      ],
    );
  }
}

void _showToolDetails(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String? status,
  required bool running,
  required Widget child,
}) {
  showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.68,
      minChildSize: 0.32,
      maxChildSize: 0.94,
      snap: true,
      snapSizes: const [0.68, 0.94],
      builder: (context, scrollController) => _ToolDetailSheet(
        icon: icon,
        title: title,
        status: status,
        running: running,
        scrollController: scrollController,
        child: child,
      ),
    ),
  );
}

class _ToolDetailSheet extends StatelessWidget {
  const _ToolDetailSheet({
    required this.icon,
    required this.title,
    required this.status,
    required this.running,
    required this.scrollController,
    required this.child,
  });

  final IconData icon;
  final String title;
  final String? status;
  final bool running;
  final ScrollController scrollController;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      key: const Key('tool-detail-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppLayout.space20, 0, AppLayout.space8, AppLayout.space12),
          child: Row(
            children: [
              Icon(icon, size: 22, color: colors.primary),
              const SizedBox(width: AppLayout.space12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '工具详情',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: AppLayout.space2),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).titleStrong,
                    ),
                  ],
                ),
              ),
              if (running)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: AppLayout.space10),
                  child: SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (status != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppLayout.space6),
                  child: _StatusLabel(status: status!),
                ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(AppLayout.space20, AppLayout.space16, AppLayout.space20, AppLayout.space32),
            child: child,
          ),
        ),
      ],
    );
  }
}

class _CommandDetails extends StatelessWidget {
  const _CommandDetails({required this.block});

  final CommandBlock block;

  @override
  Widget build(BuildContext context) {
    final input = block.tool?.input;
    final outcome = block.tool?.outcome;
    final commandInput = input is GatewayCommandToolInput ? input : null;
    final failure = outcome is GatewayToolFailure ? outcome : null;
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (block.tool != null) ...[
            _ToolInvocationSummary(tool: block.tool!),
            const SizedBox(height: 18),
          ],
          if (block.command.isNotEmpty)
            _ToolDetailSection(label: '命令', text: block.command),
          if (block.command.isNotEmpty && block.output.isNotEmpty)
            const SizedBox(height: 18),
          if (block.output.isNotEmpty)
            _ToolDetailSection(label: '输出', text: block.output),
          if (commandInput?.actions.isNotEmpty == true) ...[
            const SizedBox(height: 18),
            _ToolDetailSection(
              label: '命令动作',
              text: commandInput!.actions
                  .map((action) => [
                        action.kind,
                        action.path ?? action.query ?? action.name,
                        action.command,
                      ].whereType<String>().join(' · '))
                  .join('\n'),
            ),
          ],
          if (failure?.error.message case final String error) ...[
            if (block.output.isNotEmpty || block.command.isNotEmpty)
              const SizedBox(height: 18),
            _ToolDetailSection(label: '错误', text: error),
          ],
          if (block.command.isEmpty && block.output.isEmpty)
            Text(
              '暂无详情',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
        ],
      );
  }
}

class _ToolInvocationDetails extends StatelessWidget {
  const _ToolInvocationDetails({required this.tool, required this.fallback});

  final GatewayToolInvocation? tool;
  final String fallback;

  @override
  Widget build(BuildContext context) {
    final tool = this.tool;
    if (tool == null) {
      return fallback.isEmpty
          ? Text(
              '暂无详情',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            )
          : _MarkdownContent(data: fallback);
    }
    final inputValue = switch (tool.input) {
      GatewayCommandToolInput value => [
          value.command,
          if (value.cwd != null) 'cwd: ${value.cwd}',
          if (value.shell != null) 'shell: ${value.shell}',
        ].join('\n'),
      GatewayStructuredToolInput value =>
        const JsonEncoder.withIndent('  ').convert(value.value),
      GatewayOpaqueToolInput value => value.value,
    };
    final inputTruncation = switch (tool.input) {
      GatewayStructuredToolInput value => value.truncation,
      GatewayOpaqueToolInput value => value.truncation,
      GatewayCommandToolInput value => value.truncation,
    };
    final input = inputTruncation == null
        ? inputValue
        : '$inputValue\n[内容已截断：originalBytes=${inputTruncation.originalBytes}, '
            'retainedBytes=${inputTruncation.retainedBytes}, '
            'strategy=${inputTruncation.strategy}]';
    final outcome = tool.outcome;
    final result = (outcome?.content ?? const <GatewayMessageContent>[])
        .map((content) {
          final value = content.displayText;
          final truncation = content.truncation;
          if (truncation == null) return value;
          return '$value\n[内容已截断：originalBytes=${truncation.originalBytes}, '
              'retainedBytes=${truncation.retainedBytes}, '
              'strategy=${truncation.strategy}]';
        })
        .where((value) => value.isNotEmpty)
        .join('\n\n');
    final failure = outcome is GatewayToolFailure ? outcome : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ToolInvocationSummary(tool: tool),
        if (input.isNotEmpty) ...[
          const SizedBox(height: 18),
          _ToolDetailSection(label: '参数', text: input),
        ],
        if (result.isNotEmpty) ...[
          const SizedBox(height: 18),
          _ToolDetailSection(label: '结果', text: result),
        ],
        if (failure?.error.message case final String error) ...[
          const SizedBox(height: 18),
          _ToolDetailSection(label: '错误', text: error),
        ],
        if (input.isEmpty &&
            result.isEmpty &&
            failure == null &&
            fallback.isNotEmpty) ...[
          const SizedBox(height: 18),
          _MarkdownContent(data: fallback),
        ],
      ],
    );
  }
}

class _ToolInvocationSummary extends StatelessWidget {
  const _ToolInvocationSummary({required this.tool});

  final GatewayToolInvocation tool;

  @override
  Widget build(BuildContext context) {
    final source = [tool.originKind, tool.originName]
        .whereType<String>()
        .where((value) => value.isNotEmpty)
        .join(' · ');
    final duration = tool.durationMs == null ? null : '${tool.durationMs} ms';
    final commandInput =
        tool.input is GatewayCommandToolInput
            ? tool.input as GatewayCommandToolInput
            : null;
    final outcome = tool.outcome;
    final details = <String>[
      '调用：${tool.namespace == null ? tool.name : '${tool.namespace}/${tool.name}'}',
      '来源：$source',
      '类别：${tool.category}',
      if (commandInput?.cwd != null) '目录：${commandInput!.cwd}',
      if (outcome?.exitCode != null) '退出码：${outcome!.exitCode}',
      if (outcome?.processId != null) '进程：${outcome!.processId}',
      if (duration != null) '耗时：$duration',
      if (tool.readOnly != null) '只读：${tool.readOnly! ? '是' : '否'}',
      if (tool.destructive != null) '破坏性：${tool.destructive! ? '是' : '否'}',
      if (tool.idempotent != null) '幂等：${tool.idempotent! ? '是' : '否'}',
      if (tool.openWorld != null) '访问外部世界：${tool.openWorld! ? '是' : '否'}',
    ];
    return _ToolDetailSection(label: '概览', text: details.join('\n'));
  }
}

class _ToolDetailSection extends StatelessWidget {
  const _ToolDetailSection({required this.label, required this.text});

  final String label;
  final String text;

  @override
  Widget build(BuildContext context) => Column(
        key: Key(
          'tool-detail-${label == '命令' ? 'command' : label == '输出' ? 'output' : label}',
        ),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            style: Theme.of(context).labelStrong.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: AppLayout.space8),
          _CodePanel(text: text),
        ],
      );
}

class _FileChangesActivity extends StatelessWidget {
  const _FileChangesActivity({required this.block});

  final FileChangesBlock block;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.center,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          borderRadius: BorderRadius.circular(AppLayout.pillRadius),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppLayout.space16, vertical: AppLayout.space9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.difference_outlined, size: 18),
              const SizedBox(width: AppLayout.space8),
              Flexible(
                child: Text(
                  block.summary.isEmpty
                      ? block.title
                      : '${block.title}  ${block.summary}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (block.isRunning) ...[
                const SizedBox(width: AppLayout.space10),
                const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ApprovalActivity extends StatelessWidget {
  const _ApprovalActivity({required this.block});

  final ApprovalBlock block;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).approvalSurface,
        borderRadius: BorderRadius.circular(AppLayout.radius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppLayout.space12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.approval_outlined, size: 19),
                const SizedBox(width: AppLayout.space8),
                Expanded(
                  child: Text(
                    block.title,
                    style: Theme.of(context).bodyStrong,
                  ),
                ),
                if (block.status != null) _StatusLabel(status: block.status!),
              ],
            ),
            if (block.description.isNotEmpty) ...[
              const SizedBox(height: AppLayout.space8),
              _MarkdownContent(data: block.description),
            ],
          ],
        ),
      ),
    );
  }
}

class _UnknownActivity extends StatelessWidget {
  const _UnknownActivity({required this.block});

  final UnknownActivityBlock block;

  @override
  Widget build(BuildContext context) => _ExpandableActivity(
        icon: Icons.info_outline,
        title: block.title,
        status: block.status,
        running: block.isRunning,
        expanded: true,
        onToggle: null,
        child: _MarkdownContent(data: block.detail),
      );
}

class _MarkdownContent extends StatefulWidget {
  const _MarkdownContent({
    required this.data,
    this.textStyle,
  });

  final String data;
  final TextStyle? textStyle;

  @override
  State<_MarkdownContent> createState() => _MarkdownContentState();
}

class _MarkdownContentState extends State<_MarkdownContent> {
  MarkdownBody? _cachedMarkdown;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _cacheMarkdown();
  }

  @override
  void didUpdateWidget(_MarkdownContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data ||
        oldWidget.textStyle != widget.textStyle) {
      _cacheMarkdown();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SelectionArea(child: _cachedMarkdown!);
  }

  Future<void> _openLink(String? href) async {
    if (href == null || href.trim().isEmpty) return;
    final path = workspaceLink(href);
    final access = WorkspaceScope.of(context);
    if (access != null && path != null) {
      access.preview(context, path);
      return;
    }
    final uri = Uri.tryParse(href.trim());
    if (uri == null ||
        !const {'http', 'https', 'mailto', 'tel', 'sms'}.contains(uri.scheme) ||
        ((uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isEmpty)) {
      AppToast.show(
        type: AppToastType.warning,
        content: const TextSpan(text: '此链接无法在当前设备打开'),
      );
      return;
    }
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } on PlatformException {
      // The platform may throw instead of returning false when no app handles it.
    }
    if (!mounted) return;
    AppToast.show(
      type: AppToastType.error,
      content: const TextSpan(text: '无法打开链接，请复制链接后重试'),
    );
  }

  void _cacheMarkdown() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final body = widget.textStyle ?? theme.textTheme.bodyMedium!;
    final access = WorkspaceScope.of(context);
    _cachedMarkdown = MarkdownBody(
      data: widget.data,
      fitContent: false,
      softLineBreak: true,
      onTapLink: (text, href, title) => _openLink(href),
      imageBuilder: (uri, title, alt) {
        final path = workspaceLink(uri.toString());
        if (access != null && path != null) {
          return _FileChip(path: path, label: alt?.isEmpty == true ? null : alt, access: access);
        }
        return Tooltip(
          message: uri.toString(),
          child: Text(
            alt == null || alt.isEmpty ? '[图片]' : '[图片：$alt]',
            style: body.copyWith(
              color: colors.onSurfaceVariant,
              fontStyle: FontStyle.italic,
            ),
          ),
        );
      },
      styleSheet: AppMarkdownTheme.style(theme, body),
    );
  }
}

class _ExpandableActivity extends StatelessWidget {
  const _ExpandableActivity({
    required this.icon,
    required this.title,
    required this.status,
    required this.running,
    required this.expanded,
    required this.onToggle,
    required this.child,
  });

  final IconData icon;
  final String title;
  final String? status;
  final bool running;
  final bool expanded;
  final VoidCallback? onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ActivityHeader(
          icon: icon,
          title: title,
          status: status,
          running: running,
          onTap: onToggle,
          expanded: expanded,
        ),
        AnimatedCrossFade(
          duration: const Duration(milliseconds: 160),
          crossFadeState: expanded
              ? CrossFadeState.showSecond
              : CrossFadeState.showFirst,
          firstChild: const SizedBox(width: double.infinity),
          secondChild: Padding(
            padding: const EdgeInsets.fromLTRB(AppLayout.space4, AppLayout.space2, AppLayout.space4, AppLayout.space8),
            child: child,
          ),
        ),
      ],
    );
  }
}

class _ActivityHeader extends StatelessWidget {
  const _ActivityHeader({
    required this.icon,
    required this.title,
    required this.status,
    required this.running,
    required this.onTap,
    required this.expanded,
  });

  final IconData icon;
  final String title;
  final String? status;
  final bool running;
  final VoidCallback? onTap;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(AppLayout.radius),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppLayout.space4, vertical: AppLayout.space8),
        child: Row(
          children: [
            Icon(icon, size: 19, color: colors.onSurfaceVariant),
            const SizedBox(width: AppLayout.space8),
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).bodyEmphasis.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
            if (running)
              const Padding(
                padding: EdgeInsets.only(right: AppLayout.space8),
                child: SizedBox.square(
                  dimension: 13,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else if (status != null)
              Padding(
                padding: const EdgeInsets.only(right: AppLayout.space6),
                child: _StatusLabel(status: status!),
              ),
            if (onTap != null)
              Icon(
                expanded ? Icons.expand_more : Icons.chevron_right,
                size: 20,
                color: colors.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );
  }
}

class _AttachedApproval extends StatelessWidget {
  const _AttachedApproval({required this.approval});

  final TimelineApproval approval;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).approvalSurface,
        borderRadius: BorderRadius.circular(AppLayout.radius),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppLayout.space10, vertical: AppLayout.space8),
        child: Row(
          children: [
            const Icon(Icons.approval_outlined, size: 17),
            const SizedBox(width: AppLayout.space8),
            Expanded(
              child: Text(
                approval.description?.isNotEmpty == true
                    ? '${approval.title} · ${approval.description}'
                    : approval.title,
              ),
            ),
            if (approval.status != null)
              _StatusLabel(status: approval.status!),
          ],
        ),
      ),
    );
  }
}

class _CodePanel extends StatelessWidget {
  const _CodePanel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (text.isEmpty) return const SizedBox.shrink();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(AppLayout.radius),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppLayout.space14, AppLayout.space10, AppLayout.space6, AppLayout.space12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SelectionArea(
                child: Text(
                  text,
                  style: Theme.of(context).codeText,
                ),
              ),
            ),

          ],
        ),
      ),
    );
  }
}

class _CopyAction extends StatelessWidget {
  const _CopyAction({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IconButton(
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        minimumSize: const Size(30, 30),
        padding: const EdgeInsets.all(AppLayout.space6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: theme.secondaryActionIcon,
      ),
      iconSize: 15,
      tooltip: '复制',
      onPressed: text.isEmpty
          ? null
          : () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (!context.mounted) return;
              AppToast.show(
                type: AppToastType.success,
                duration: const Duration(seconds: 2),
                content: TextSpan(
                  children: [
                    TextSpan(
                      text: '已复制',
                      style: Theme.of(context).bodyEmphasis,
                    ),
                    const TextSpan(text: '到剪贴板'),
                  ],
                ),
              );
            },
      icon: const Icon(Icons.copy_rounded),
    );
  }
}

class _StatusLabel extends StatelessWidget {
  const _StatusLabel({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) => Text(
        _statusLabel(status),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
      );
}

String _statusLabel(String status) => switch (status) {
      'pending' => '等待中',
      'running' => '进行中',
      'completed' => '已完成',
      'failed' => '失败',
      'interrupted' => '已中断',
      'declined' => '已拒绝',
      'approved' => '已批准',
      'denied' => '已拒绝',
      'expired' => '已过期',
      _ => status,
    };
