import '../../ui/components/app_status_pill.dart';
import '../../ui/layout/app_layout.dart';
import '../../ui/theme/app_semantics.dart';
import '../../ui/layout/app_scaffold.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/conversations/conversation_search_controller.dart';
import '../../application/sessions/device_session.dart';
import '../../core/domain/models.dart';
import '../common/app_toast.dart';
import '../connection/device_connection_notice.dart';
import 'conversation_detail_screen.dart';
import 'widgets/conversation_actions_sheet.dart';
import 'widgets/conversation_list_item.dart';

class ConversationSearchScreen extends StatefulWidget {
  const ConversationSearchScreen({
    super.key,
    required this.session,
    this.project,
    this.standaloneOnly = false,
  });

  final DeviceSession session;
  final RoutedResourceId? project;
  final bool standaloneOnly;

  @override
  State<ConversationSearchScreen> createState() =>
      _ConversationSearchScreenState();
}

class _ConversationSearchScreenState extends State<ConversationSearchScreen> {
  final TextEditingController _searchController = TextEditingController();
  late ConversationSearchController _controller;

  List<GatewayProvider> get _providers => _controller.providers;
  List<ConversationSummary> get _conversations => _controller.conversations;
  String? get _query => _controller.query;
  String? get _error => _controller.error;
  String? get _validationError => _controller.validationError;
  bool get _hasSearched => _controller.hasSearched;
  bool get _isLoading => _controller.isLoading;
  int get _visibleCount => _controller.visibleCount;
  bool get _canLoadMore => _controller.hasRemoteMore;

  @override
  void initState() {
    super.initState();
    _controller = ConversationSearchController(
      session: widget.session,
      project: widget.project,
      standaloneOnly: widget.standaloneOnly,
    )..addListener(_changed);
  }

  @override
  void didUpdateWidget(ConversationSearchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == widget.session &&
        oldWidget.project == widget.project &&
        oldWidget.standaloneOnly == widget.standaloneOnly) {
      return;
    }
    _controller
      ..removeListener(_changed)
      ..dispose();
    _controller = ConversationSearchController(
      session: widget.session,
      project: widget.project,
      standaloneOnly: widget.standaloneOnly,
    )..addListener(_changed);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_changed)
      ..dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _search() async {
    await _controller.search(_searchController.text);
  }

  Future<void> _loadMore() async {
    await _controller.loadMore();
  }

  void _openConversation(ConversationSummary conversation) {
    if (!_controller.resultsAreCurrent) {
      AppToast.show(
        type: AppToastType.warning,
        content: TextSpan(
          children: [
            TextSpan(
              text: '搜索结果已失效',
              style: Theme.of(context).bodyEmphasis,
            ),
            TextSpan(text: '，请重新搜索'),
          ],
        ),
      );
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: ConversationDetailScreen.routeSettings(widget.session, conversation),
        builder: (_) => ConversationDetailScreen(
          session: widget.session,
          conversation: conversation,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final online =
        widget.session.connectionState == DeviceConnectionState.online;
    final supported = online && _providers.isNotEmpty;
    return AppScaffold(
      appBar: AppBar(
        title: const Text('搜索会话'),
        actions: [
          if (_hasSearched)
            IconButton(
              key: const Key('search-refresh'),
              tooltip: '重新搜索',
              onPressed: _isLoading ? null : () => unawaited(_search()),
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppLayout.space16,
              AppLayout.space8,
              AppLayout.space16,
              AppLayout.space12,
            ),
            child: TextField(
              key: const Key('search-input'),
              controller: _searchController,
              enabled: supported,
              textInputAction: TextInputAction.search,
              autofocus: supported,
              decoration: InputDecoration(
                hintText: widget.standaloneOnly
                    ? '搜索聊天分组的会话'
                    : widget.project == null
                        ? '搜索标题或会话内容关键词'
                        : '搜索当前项目的会话',
                errorText: _validationError,
                prefixIcon: const Icon(Icons.search_rounded),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppLayout.space16,
                  vertical: AppLayout.space12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppLayout.fullRadius),
                  borderSide: BorderSide(color: Theme.of(context).subtleBorder),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppLayout.fullRadius),
                  borderSide: BorderSide(color: Theme.of(context).subtleBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppLayout.fullRadius),
                  borderSide: BorderSide(
                    color: Theme.of(context).colorScheme.primary,
                    width: 1.2,
                  ),
                ),
                suffixIcon: IconButton(
                  key: const Key('search-submit'),
                  tooltip: '搜索',
                  onPressed: supported && !_isLoading
                      ? () => unawaited(_search())
                      : null,
                  icon: const Icon(Icons.arrow_forward_rounded),
                ),
              ),
              onSubmitted: (_) => unawaited(_search()),
            ),
          ),
          Expanded(child: _buildBody(online: online, supported: supported)),
        ],
      ),
    );
  }

  Widget _buildBody({required bool online, required bool supported}) {
    if (!online) {
      return Center(
        key: const Key('search-offline'),
        child: Padding(
          padding: const EdgeInsets.all(AppLayout.space24),
          child: DeviceConnectionNotice(session: widget.session),
        ),
      );
    }
    if (!supported) {
      return _SearchMessage(
        key: Key('search-unsupported'),
        icon: Icons.search_off_outlined,
        title: '当前 Provider 不支持会话搜索',
        message: widget.session.selectedProvider == null
            ? '当前设备没有可选择的 Provider。'
            : '${widget.session.selectedProvider!.displayName} '
                '没有广告 conversation.search 能力。',
      );
    }
    if (!_hasSearched) {
      return const _SearchMessage(
        icon: Icons.manage_search_outlined,
        title: '搜索远程会话',
        message: '搜索由当前选中的 Provider 执行，结果不会加入首页会话列表。',
      );
    }
    if (_isLoading && _conversations.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _conversations.isEmpty) {
      return _SearchMessage(
        key: const Key('search-error'),
        icon: Icons.error_outline,
        title: '搜索失败',
        message: _error!,
        actionLabel: '重试',
        onAction: () => unawaited(_search()),
      );
    }

    final visibleCount = _visibleCount < _conversations.length
        ? _visibleCount
        : _conversations.length;
    final hasMore = _canLoadMore || visibleCount < _conversations.length;
    if (_conversations.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(AppLayout.space16),
        children: [
          const SizedBox(height: 80),
          _SearchMessage(
            key: const Key('search-empty'),
            icon: Icons.forum_outlined,
            title: '没有搜索结果',
            message: '没有找到与“$_query”匹配的会话。',
          ),
          if (_error != null) _InlineError(message: _error!),
          if (hasMore) _SearchPagination(loading: _isLoading, onPressed: _loadMore),
        ],
      );
    }
    return ConversationList(
      key: const Key('search-results'),
      padding: const EdgeInsets.fromLTRB(AppLayout.space16, AppLayout.space4, AppLayout.space16, AppLayout.space24),
      conversations: _conversations.take(visibleCount).toList(growable: false),
      itemKey: (conversation) => Key(
        'search-result-${conversationRoutingKey(conversation)}',
      ),
      onTap: _openConversation,
      onLongPress: (conversation) => unawaited(
        showConversationActionsSheet(
          context,
          session: widget.session,
          conversation: conversation,
          onRenamed: _controller.updateConversation,
          onDeleted: _controller.removeConversation,
        ),
      ),
      leading: [
        Text(
          '${_conversations.length}${_canLoadMore ? '+' : ''} 个结果',
          key: const Key('search-count'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (_error != null) _InlineError(message: _error!),
      ],
      trailing: [
        if (hasMore) _SearchPagination(loading: _isLoading, onPressed: _loadMore),
      ],
    );
  }
}

class _SearchPagination extends StatelessWidget {
  const _SearchPagination({
    required this.loading,
    required this.onPressed,
  });

  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Center(
        child: TextButton.icon(
          key: const Key('search-show-more'),
          onPressed: loading ? null : onPressed,
          icon: loading
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.expand_more),
          label: Text(loading ? '加载中…' : '显示更多'),
        ),
      );
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Text(
        '加载失败：$message',
        key: const Key('search-inline-error'),
        textAlign: TextAlign.center,
        style: Theme.of(context).errorText,
      );
}

class _SearchMessage extends StatelessWidget {
  const _SearchMessage({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppLayout.space24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIconBadge(
              icon: icon,
              size: 52,
              iconSize: 26,
              radius: AppLayout.cardRadius,
            ),
            const SizedBox(height: AppLayout.space14),
            Text(
              title,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppLayout.space6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.mutedText,
            ),
            if (onAction != null) ...[
              const SizedBox(height: AppLayout.space16),
              OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}
