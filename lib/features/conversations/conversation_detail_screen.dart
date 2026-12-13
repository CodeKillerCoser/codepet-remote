import '../../ui/components/app_status_pill.dart';
import '../../ui/layout/app_layout.dart';
import '../../ui/theme/app_semantics.dart';
import '../../ui/layout/app_scaffold.dart';
import 'dart:async';
import 'dart:typed_data';
import 'widgets/conversation_images.dart';

import 'package:flutter/material.dart';

import '../../application/conversations/conversation_detail_controller.dart';
import '../../application/conversations/conversation_timeline.dart';
import '../../application/sessions/device_session.dart';
import '../../core/domain/models.dart';
import '../../core/domain/conversation_input_queue.dart';
import 'widgets/conversation_input_queue_view.dart';
import '../../core/domain/notification.dart';
import '../common/identity_icons.dart';
import '../common/floating_detail_panel.dart';
import '../terminal/conversation_terminal_sheet.dart';
import '../files/workspace_browser.dart';
import '../connection/device_connection_notice.dart';
import '../connection/connection_traffic_view.dart';
import 'widgets/conversation_timeline_view.dart';

const int _messagePageSize = 40;
const double _nearBottomThreshold = 160;
const double _nearTopThreshold = 240;
const ConversationTimelineProjector _timelineProjector =
    ConversationTimelineProjector();

class ConversationDetailScreen extends StatefulWidget {
  const ConversationDetailScreen({
    super.key,
    required this.session,
    required this.conversation,
    this.notificationTarget,
  });

  static RouteSettings routeSettings(DeviceSession session, ConversationSummary conversation) => RouteSettings(
    arguments: NotificationTarget(deviceId: session.device.deviceId,
      providerId: conversation.resource?.providerId ?? conversation.providerId,
      conversationId: conversation.resource?.nativeResourceId ?? conversation.id));
  final NotificationTarget? notificationTarget;
  final DeviceSession session;
  final ConversationSummary conversation;

  @override
  State<ConversationDetailScreen> createState() =>
      _ConversationDetailScreenState();
}

class _ConversationDetailScreenState extends State<ConversationDetailScreen> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _messagesCenterKey = GlobalKey();
  final TextEditingController _draftController = TextEditingController();
  final FocusNode _draftFocus = FocusNode();
  late ConversationDetailController _controller;
  List<ConversationTimelineBlock> _timeline = const [];
  final GlobalKey _notificationAnchor = GlobalKey();
  String? _notificationBlockId;
  bool _notificationLocated = false;
  String? _notificationHint;
  bool _metadataExpanded = false;
  int _hiddenMessageCount = 0;
  String? _centerBlockId;
  bool _showScrollToBottom = false;
  int _scrollRequest = 0;
  bool _followOutput = true;
  bool _userScrolling = false;
  bool _initialScrollPending = false;
  bool _autoLoadEarlierScheduled = false;

  GatewayProvider? get _provider => _controller.provider;
  ConversationDetail? get _detail => _controller.detail;
  String? get _error => _controller.error;
  String? get _sendError => _controller.sendError;
  String? get _interactionError => _controller.interactionError;
  String? get _accessModeId => _controller.accessModeId;
  String? get _reasoningEffortId => _controller.reasoningEffortId;
  ModelSelection? get _modelSelection => _controller.modelSelection;
  bool get _sending => _controller.sending;
  bool get _outcomeUnknown => _controller.outcomeUnknown;
  GatewayMessage? get _pendingApproval => _controller.pendingApproval;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScroll);
    _draftController.addListener(_draftChanged);
    _controller = ConversationDetailController(
      session: widget.session,
      conversation: widget.conversation,
    )..addListener(_controllerChanged);
    unawaited(_controller.reload(forceRefresh: widget.notificationTarget != null));
  }

  @override
  void didUpdateWidget(ConversationDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == widget.session &&
        conversationRoutingKey(oldWidget.conversation) ==
            conversationRoutingKey(widget.conversation)) {
      return;
    }
    _draftFocus.unfocus();
    _images = [];
    _picking = false;
    _followOutput = true;
    _userScrolling = false;
    _initialScrollPending = false;
    _autoLoadEarlierScheduled = false;
    _scrollRequest++;
    _timeline = const [];
    _centerBlockId = null;
    _hiddenMessageCount = 0;
    _notificationLocated = false;
    _notificationBlockId = null;
    _notificationHint = null;
    _controller
      ..removeListener(_controllerChanged)
      ..dispose();
    _controller = ConversationDetailController(
      session: widget.session,
      conversation: widget.conversation,
    )..addListener(_controllerChanged);
    unawaited(_controller.reload(forceRefresh: widget.notificationTarget != null));
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_controllerChanged)
      ..dispose();
    _draftController.removeListener(_draftChanged);
    _draftController.dispose();
    _draftFocus.dispose();
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _draftChanged() {
    if (mounted) setState(() {});
  }

  void _controllerChanged() {
    if (!mounted) return;
    final renderTrace = _controller.consumePendingRenderTrace();
    final projectionStopwatch = renderTrace == null ? null : (Stopwatch()..start());
    final wasNearBottom = _isNearBottom();
    final previousWasEmpty = _timeline.isEmpty;
    final detail = _controller.detail;
    final firstDetail = previousWasEmpty && detail != null;
    final nextTimeline = detail == null
        ? const <ConversationTimelineBlock>[]
        : _timelineProjector.projectForDisplay(detail);
    if (renderTrace case (final context, final eventCursor, final turnId)) {
      widget.session.traceRecorder.instant(
        'mobile.timeline.projected',
        context: context,
        attributes: {
          'event.cursor': eventCursor,
          'turn.id': turnId,
          'durationUs': projectionStopwatch!.elapsedMicroseconds,
          'timeline.blocks': nextTimeline.length,
        },
      );
    }
    final followOutput = _controller.consumeFollowOutputRequest();
    setState(() {
      _timeline = nextTimeline;
      if (previousWasEmpty && detail != null) {
        _hiddenMessageCount = nextTimeline.length > _messagePageSize
            ? nextTimeline.length - _messagePageSize
            : 0;
      } else {
        _convergeHiddenMessageCount(nextTimeline.length);
      }
      if (detail == null) {
        _showScrollToBottom = false;
        _scrollRequest++;
      }
    });
    if (renderTrace case (final context, final eventCursor, final turnId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.session.traceRecorder.instant(
          'mobile.first_output.rendered',
          context: context,
          attributes: {
            'event.cursor': eventCursor,
            'turn.id': turnId,
          },
        );
      });
    }
    if (firstDetail) {
      _initialScrollPending = true;
      _scrollToBottom();
    } else if (followOutput && wasNearBottom && _followOutput && !_userScrolling) {
      _followStreamingOutput();
    } else {
      _scheduleScrollStateUpdate();
    }
    if (_controller.hasLoadedHistory) _locateNotification();
  }

  void _locateNotification() {
    final target = widget.notificationTarget;
    if (target == null || _notificationLocated || _detail == null) return;
    _notificationLocated = true;
    final requestId = target.requestId;
    if (requestId != null && _pendingApproval?.id != requestId) {
      setState(() => _notificationHint = '此提醒对应的授权未在当前页面找到，请以当前会话状态为准');
    }
    ConversationTimelineBlock? match;
    for (final block in _timeline) {
      final requestMatches = requestId != null && (block.sourceItemIds.contains(requestId) ||
        (block is CommandBlock && block.approval?.id == requestId));
      if (requestMatches || (requestId == null && block.turnId == target.turnId)) match = block;
    }
    if (match == null) {
      if (requestId == null && target.turnId != null) {
        setState(() => _notificationHint = '已打开对应会话；更早的任务结果可通过“显示更早消息”查看');
      }
      return;
    }
    setState(() {
      _notificationBlockId = match!.id;
      _hiddenMessageCount = 0;
    });
    // Let the normal initial scroll finish before locating the requested item.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final anchor = _notificationAnchor.currentContext;
        if (mounted && anchor != null) {
          unawaited(Scrollable.ensureVisible(anchor, alignment: 0.4));
        }
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  Future<void> _bindRuntime() => _controller.reload(forceRefresh: true);

  List<Uint8List> _images = [];
  bool _picking = false;

  Future<void> _pickImages() async {
    _draftFocus.unfocus();
    final controller = _controller;
    setState(() => _picking = true);
    try {
      final images = await pickConversationImages(_images);
      if (mounted && identical(controller, _controller)) {
        setState(() => _images = images);
      }
    } catch (error) {
      if (mounted && identical(controller, _controller)) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is FormatException ? error.message : '无法读取图片，请重新选择'),
        ));
      }
    } finally {
      if (mounted && identical(controller, _controller)) setState(() => _picking = false);
    }
  }

  bool get _canSend => !_picking && (_images.isEmpty || _controller.imageTurnReady) &&
      _controller.canSend(_draftController.text);

  bool get _composerEnabled => _controller.composerEnabled;

  Future<void> _send() async {
    final text = _draftController.text;
    final controller = _controller;
    if (!_canSend) return;
    // A late acknowledgement must not dismiss a newly activated composer.
    _draftFocus.unfocus();
    final sent = await controller.send(text, images: _images);
    if (!mounted || !sent || !identical(controller, _controller)) return;
    if (_images.isNotEmpty) setState(() => _images = []);
    if (_draftController.text == text) _draftController.clear();
    _scrollToBottom();
  }

  Future<void> _retryQueueSubmission() async {
    final controller = _controller;
    final text = controller.pendingQueueSubmission?.text;
    final confirmed = await controller.retryQueueSubmission();
    if (mounted && identical(controller, _controller) && confirmed && _draftController.text == text) _draftController.clear();
  }
  Future<void> _editQueuedInput(ConversationQueuedInput item) async {
    final controller = _controller;
    final withdrawn = await controller.withdrawQueuedInput(item, edit: true);
    if (!mounted || !identical(controller, _controller) || withdrawn == null) return;
    await _restoreQueuedEdit(withdrawn);
  }
  Future<void> _restoreQueuedEdit(ConversationQueuedInput item) async {
    _controller.preserveQueueDraft(_draftController.text);
    _controller.restoreQueueSelection(item.selection);
    _draftController.value = TextEditingValue(text: item.text, selection: TextSelection.collapsed(offset: item.text.length));
    await _controller.acknowledgeQueuedEdit(item);
  }
  void _restoreSavedQueueDraft() {
    final draft = _controller.takeSavedQueueDraft();
    if (draft == null) return;
    _controller.preserveQueueDraft(_draftController.text);
    _controller.restoreQueueSelection(draft.selection);
    _draftController.value = TextEditingValue(text: draft.text, selection: TextSelection.collapsed(offset: draft.text.length));
  }
  Future<void> _deleteQueuedInput(ConversationQueuedInput item) async {
    final controller = _controller;
    if (item.uncertain) {
      final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: const Text('确认已核对会话'),
        content: const Text('这条消息可能已经送达。此操作只移除待核对记录，不会撤回已发送消息，也不会重新发送。'),
        actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('返回核对')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('已核对，移除记录'))]));
      if (!mounted || !identical(controller, _controller) || confirmed != true) return;
    }
    await controller.withdrawQueuedInput(item, edit: false);
  }

  void _clearUnknownOutcome() => _controller.clearUnknownOutcome();
  Future<void> _interrupt() => _controller.interrupt();
  Future<void> _resolveApproval(ApprovalDecision decision) =>
      _controller.resolveApproval(decision);
  void _convergeHiddenMessageCount(int messageCount) {
    if (_hiddenMessageCount <= messageCount) return;
    _hiddenMessageCount = messageCount > _messagePageSize
        ? messageCount - _messagePageSize
        : 0;
  }

  bool _isNearBottom() {
    if (!_scrollController.hasClients) return true;
    return _scrollController.position.extentAfter <= _nearBottomThreshold;
  }

  void _handleScroll() {
    if (!mounted) return;
    final shouldShow = _scrollController.hasClients &&
        (!_isNearBottom() || !_followOutput);
    if (shouldShow != _showScrollToBottom) {
      setState(() {
        _showScrollToBottom = shouldShow;
      });
    }
    _scheduleAutoLoadEarlier();
  }

  void _scheduleAutoLoadEarlier({bool fromTopOverscroll = false}) {
    if (_autoLoadEarlierScheduled) return;
    if (!fromTopOverscroll && !_canAutoLoadEarlierFromPosition()) return;
    if (!_hasEarlierAvailableForAutoLoad) return;
    _autoLoadEarlierScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoLoadEarlierScheduled = false;
      if (!mounted || !_hasEarlierAvailableForAutoLoad) return;
      if (!fromTopOverscroll && !_canAutoLoadEarlierFromPosition()) return;
      _showEarlierMessages();
    });
  }

  bool get _hasEarlierAvailableForAutoLoad =>
      !_initialScrollPending &&
      _controller.hasLoadedHistory &&
      !_controller.loadingEarlier &&
      _controller.historyError == null &&
      (_hiddenMessageCount > 0 || _controller.hasEarlier);

  bool _canAutoLoadEarlierFromPosition() {
    if (!_scrollController.hasClients) return false;
    final position = _scrollController.position;
    if (position.pixels < position.minScrollExtent) return true;
    if (position.maxScrollExtent <= position.minScrollExtent) return false;
    return position.extentBefore <= _nearTopThreshold;
  }

  void _scheduleScrollStateUpdate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handleScroll();
    });
  }

  void _followStreamingOutput() {
    final request = ++_scrollRequest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          request != _scrollRequest ||
          !_followOutput ||
          _userScrolling ||
          !_scrollController.hasClients) {
        return;
      }
      _scrollController.jumpTo(
        _scrollController.position.maxScrollExtent,
      );
      _handleScroll();
    });
  }

  void _scrollToBottom() {
    _followOutput = true;
    _userScrolling = false;
    final request = ++_scrollRequest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          request != _scrollRequest ||
          !_followOutput ||
          _userScrolling ||
          !_scrollController.hasClients) {
        _initialScrollPending = false;
        return;
      }
      unawaited(
        _scrollController
            .animateTo(
              _scrollController.position.maxScrollExtent,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
            )
            .then((_) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _initialScrollPending = false;
            if (!mounted ||
                request != _scrollRequest ||
                !_scrollController.hasClients) {
              return;
            }
            _scrollController.jumpTo(
              _scrollController.position.maxScrollExtent,
            );
          });
        }),
      );
    });
  }

  void _showEarlierMessages() {
    if (_hiddenMessageCount == 0) {
      unawaited(_controller.loadEarlier());
      return;
    }
    _scrollRequest++;
    setState(() {
      _hiddenMessageCount = _hiddenMessageCount > _messagePageSize
          ? _hiddenMessageCount - _messagePageSize
          : 0;
    });
    _scheduleScrollStateUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final provider = _provider ??
        widget.session.providerForConversation(
          _detail?.summary ?? widget.conversation,
        );
    final providerIdentity = provider?.id ??
        widget.conversation.providerId;
    final summary = _detail?.summary ?? widget.conversation;
    final lease = widget.session.runtimeLease;
    final files = lease?.workspaceFiles;
    final resource = summary.resource;
    final access = files == null || resource == null || lease == null
        ? null
        : WorkspaceAccess(files, resource, () => mounted &&
            lease.sameRuntime(widget.session.runtimeLease) &&
            resource == (_detail?.summary ?? widget.conversation).resource);
    final displayStatus = _detail?.execution.status ?? summary.status;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    return AppScaffold(
      resizeToAvoidBottomInset: false,
      bottomBarBorder: false,
      appBar: AppBar(
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(
            height: 1,
            color: Theme.of(context).subtleBorder,
          ),
        ),
        actions: [
          if (access != null)
            IconButton(
              tooltip: '工作区文件',
              icon: const Icon(Icons.folder_outlined),
              onPressed: () => Navigator.push(context, MaterialPageRoute<void>(
                builder: (_) => WorkspaceBrowser(access: access),
              )),
            ),
          IconButton(
            key: const Key('open-conversation-terminal'),
            tooltip: '电脑终端',
            onPressed: () => unawaited(showConversationTerminal(
              context: context,
              controller: widget.session.terminalForConversation(summary),
            )),
            icon: const Icon(Icons.terminal_outlined),
          ),
          IconButton(
            key: const Key('refresh-conversation'),
            tooltip: '刷新会话',
            onPressed: _controller.canRefreshLatest
                ? () => unawaited(_controller.refreshLatest())
                : null,
            icon: _controller.refreshingLatest
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
          if (_controller.canRelease)
            PopupMenuButton<String>(
              key: const Key('conversation-actions'),
              tooltip: '会话操作',
              onSelected: (_) => unawaited(_controller.releaseImmediately()),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'release',
                  key: Key('release-immediately'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('立即释放'),
                      Text('停止此 Provider 的所有会话任务', style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
        ],
        leadingWidth: 48,
        titleSpacing: 0,
        toolbarHeight: widget.session.connectionTraffic == null
            ? 64
            : 88 * MediaQuery.textScalerOf(context).scale(1),
        title: _ConversationTitle(
          summary: summary,
          status: displayStatus,
          session: widget.session,
          expanded: _metadataExpanded,
          onTap: () => setState(() {
            _metadataExpanded = !_metadataExpanded;
          }),
          providerIcon: ProviderIcon(
            key: const Key('conversation-provider-icon'),
            icon: provider?.icon,
            providerIdentity: providerIdentity,
            size: 18,
            color: Theme.of(context).brandAccent,
            semanticLabel: provider?.displayName ?? 'Provider',
          ),
        ),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: Column(
              children: [
                if (_detail != null &&
                    DeviceConnectionNotice.shouldShow(
                      widget.session,
                      includeConnecting: true,
                    ))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppLayout.space12,
                      AppLayout.space8,
                      AppLayout.space12,
                      AppLayout.space4,
                    ),
                    child: DeviceConnectionNotice(
                      session: widget.session,
                      compact: true,
                    ),
                  )
                else if (_error != null)
                  MaterialBanner(
                    content: Text(
                      _error!,
                      key: const Key('conversation-history-error'),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => unawaited(_bindRuntime()),
                        child: const Text('重新加载'),
                      ),
                    ],
                  )
                else if (_controller.historyError != null &&
                    _hiddenMessageCount == 0 &&
                    !_controller.hasEarlier)
                  MaterialBanner(
                    content: Text(
                      _controller.historyError!,
                      key: const Key('conversation-refresh-error'),
                    ),
                    actions: [
                      TextButton(
                        onPressed: _controller.canRefreshLatest
                            ? () => unawaited(_controller.refreshLatest())
                            : null,
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                Expanded(child: WorkspaceScope(access: access, child: _buildBody())),
              ],
            ),
          ),
          Positioned(
            top: 8,
            left: 12,
            right: 12,
            child: IgnorePointer(
              ignoring: !_metadataExpanded,
              child: AnimatedSwitcher(
                key: const Key('conversation-title-metadata-animation'),
                duration: const Duration(milliseconds: 220),
                reverseDuration: const Duration(milliseconds: 180),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) {
                  final curvedAnimation = CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                    reverseCurve: Curves.easeInCubic,
                  );
                  return FadeTransition(
                    opacity: curvedAnimation,
                    child: SizeTransition(
                      sizeFactor: curvedAnimation,
                      alignment: Alignment.topCenter,
                      child: child,
                    ),
                  );
                },
                child: _metadataExpanded
                    ? _ConversationMetadataPanel(
                        key: const Key('conversation-title-metadata'),
                        summary: summary,
                      )
                    : const SizedBox.shrink(
                        key: Key('conversation-title-metadata-collapsed'),
                      ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: AnimatedPadding(
        key: const Key('keyboard-aware-composer'),
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(bottom: keyboardInset),
        child: _buildComposer(),
      ),
      floatingActionButton: _showScrollToBottom
          ? FloatingActionButton.small(
              key: const Key('scroll-to-bottom'),
              tooltip: '回到底部',
              elevation: 2,
              backgroundColor: Theme.of(context).floatingSurface,
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              shape: CircleBorder(
                side: BorderSide(color: Theme.of(context).subtleBorder),
              ),
              onPressed: _scrollToBottom,
              child: const Icon(Icons.arrow_downward_rounded, size: 19),
            )
          : null,
    );
  }

  Widget _buildBody() {
    final detail = _detail;
    if (detail == null && _error == null) {
      if (DeviceConnectionNotice.shouldShow(
        widget.session,
        includeConnecting: true,
      )) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(AppLayout.space24),
            child: DeviceConnectionNotice(session: widget.session),
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    if (detail == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppLayout.space24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: AppLayout.space16),
              OutlinedButton(
                onPressed: () => unawaited(_bindRuntime()),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    final timeline = _timeline;
    var centerBlockIndex = _centerBlockId == null
        ? -1 : timeline.indexWhere((block) => block.id == _centerBlockId);
    if (centerBlockIndex < 0) {
      centerBlockIndex = timeline.length > _messagePageSize
          ? timeline.length - _messagePageSize : 0;
      if (timeline.isNotEmpty) _centerBlockId = timeline[centerBlockIndex].id;
    }
    final centerBlockCount = timeline.length - centerBlockIndex;
    final earlierVisibleBlockCount =
        centerBlockIndex - _hiddenMessageCount;
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth != 0) return false;
        if (notification is ScrollStartNotification &&
            notification.dragDetails != null) {
          _initialScrollPending = false;
          _userScrolling = true;
          _followOutput = false;
          _scrollRequest++;
          _handleScroll();
        } else if (notification is OverscrollNotification &&
            notification.overscroll < 0) {
          _initialScrollPending = false;
          _scheduleAutoLoadEarlier(fromTopOverscroll: true);
        } else if (notification is ScrollEndNotification && _userScrolling) {
          _userScrolling = false;
          // Resume only when the user actually returns to the bottom.
          _followOutput = notification.metrics.extentAfter <= 1;
          _handleScroll();
        }
        return false;
      },
      child: CustomScrollView(
        key: const Key('conversation-detail'),
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        center: _messagesCenterKey,
        slivers: [
          if (_hiddenMessageCount > 0 || _controller.hasEarlier)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppLayout.space16,
                AppLayout.space8,
                AppLayout.space16,
                AppLayout.space12,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(
                      child: TextButton.icon(
                        key: const Key('show-earlier-messages'),
                        onPressed:
                            _controller.loadingEarlier ? null : _showEarlierMessages,
                        icon: _controller.loadingEarlier
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.expand_less),
                        label: Text(
                          _controller.loadingEarlier ? '正在加载更早消息…' : '显示更早消息',
                        ),
                      ),
                    ),
                    if (_controller.historyError != null)
                      Text(
                        _controller.historyError!,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).errorText,
                      ),
                  ],
                ),
              ),
            ),
          if (earlierVisibleBlockCount > 0)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(AppLayout.space16, 0, AppLayout.space16, 0),
              sliver: SliverList(
                delegate: SliverChildListDelegate.fixed([
                  for (var index = 0;
                      index < earlierVisibleBlockCount;
                      index++)
                    Builder(builder: (context) {
                      final block = timeline[centerBlockIndex - index - 1];
                      return Padding(
                        key: block.id == _notificationBlockId ? _notificationAnchor : Key('message-${block.id}'),
                        padding: const EdgeInsets.only(bottom: AppLayout.space10),
                        child: ConversationTimelineBlockView(
                          key: ValueKey(block.id),
                          block: block,
                          allowCopy: _detail?.activeTurn?.id != block.turnId &&
                            _detail?.effectiveStatus != ConversationStatus.running,
                        ),
                      );
                    }),
                ]),
              ),
            ),
          SliverPadding(
            key: _messagesCenterKey,
            padding: const EdgeInsets.fromLTRB(AppLayout.space16, 0, AppLayout.space16, AppLayout.space28),
            sliver: timeline.isEmpty
                ? const SliverToBoxAdapter(child: _NoHistoryNotice())
                : SliverList(
                        // The latest page is deliberately bounded and fixed so
                        // scrolling to the bottom uses an exact max extent.
                        delegate: SliverChildListDelegate.fixed([
                          for (var index = 0;
                              index < centerBlockCount;
                              index++)
                            Builder(builder: (context) {
                              final block =
                                  timeline[centerBlockIndex + index];
                              return Padding(
                                key: block.id == _notificationBlockId ? _notificationAnchor : Key('message-${block.id}'),
                                padding: EdgeInsets.only(
                                  bottom: index == centerBlockCount - 1
                                      ? 0
                                      : AppLayout.space10,
                                ),
                                child: ConversationTimelineBlockView(
                                  key: ValueKey(block.id),
                                  block: block,
                          allowCopy: _detail?.activeTurn?.id != block.turnId &&
                            _detail?.effectiveStatus != ConversationStatus.running,
                                ),
                              );
                            }),
                        ]),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildComposer() {
    if (_controller.interactionPaused) {
      return Material(
        key: const Key('interaction-released'),
        color: Theme.of(context).colorScheme.surface,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(AppLayout.space16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_controller.releasing ? '正在立即释放…' :
                    _controller.resumingReleased ? '正在重新接管…' :
                    _controller.releaseError ?? '已暂停接管。重新接管后可继续对话。'),
                TextButton(
                  key: const Key('resume-released'),
                  onPressed: _controller.canResumeReleased ? _controller.resumeReleased : null,
                  child: const Text('重新接管'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final interactionError = _interactionError;
    if (interactionError != null) {
      final theme = Theme.of(context);
      return DecoratedBox(
        key: const Key('interaction-unavailable'),
        decoration: BoxDecoration(
          color: theme.elevatedSurface,
          border: Border(top: BorderSide(color: theme.subtleBorder, width: .5)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppLayout.space16,
              AppLayout.space14,
              AppLayout.space16,
              AppLayout.space12,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.edit_off_outlined,
                  size: 19,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: AppLayout.space10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        interactionError,
                        key: const Key('interaction-error'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                      if (_controller.canForceTakeover) ...[
                        const SizedBox(height: AppLayout.space6),
                        Text(
                          '强制接管将先结束符合条件的 Codex / ChatGPT App，再结束其他非 CodePet 管理的 Codex 进程及其任务。',
                          style: theme.mutedCaption,
                        ),
                        const SizedBox(height: AppLayout.space4),
                        TextButton(
                          key: const Key('force-takeover'),
                          onPressed: _controller.forceTakeover,
                          child: const Text('强制接管'),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final capabilities = _provider?.capabilities.turnSend;
    final selectorEnabled = _composerEnabled && _controller.uploadProgress == null;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasToolbarSelectors =
        capabilities?.accessMode != null ||
        capabilities?.reasoningEffort != null ||
        capabilities?.modelCatalog != null;
    return Material(
      key: const Key('conversation-composer'),
      elevation: 0,
      color: colors.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppLayout.space12,
            AppLayout.space6,
            AppLayout.space12,
            AppLayout.space10,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_detail != null && _timelineProjector.fileChanges(_detail!).count > 0) ...[
                FileChangeSummaryView(summary: _timelineProjector.fileChanges(_detail!)),
                const SizedBox(height: AppLayout.space6),
              ],
              if (_notificationHint != null) ...[
                Text(
                  _notificationHint!,
                  key: const Key('notification-status-hint'),
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: AppLayout.space6),
              ],
              if (_pendingApproval != null) ...[
                _ApprovalActions(
                  approval: _pendingApproval!,
                  resolving: _controller.resolvingApprovalId != null,
                  canApprove: _controller.canResolveApproval(ApprovalDecision.approve),
                  canDeny: _controller.canResolveApproval(ApprovalDecision.deny),
                  onApprove: () => unawaited(_resolveApproval(ApprovalDecision.approve)),
                  onDeny: () => unawaited(_resolveApproval(ApprovalDecision.deny)),
                ),
                const SizedBox(height: AppLayout.space8),
              ],
              if (_controller.supportsInputQueue) ...[
                ConversationInputQueueView(
                  queue: _controller.inputQueue,
                  enabled: _controller.canQueueAction,
                  canSteer: _controller.canSteerQueuedInput,
                  steerDisabledReason: _controller.queueSteerDisabledReason,
                  error: _controller.queueError,
                  notice: _controller.queueNotice,
                  onSteer: (item) => unawaited(_controller.steerQueuedInput(item)),
                  onEdit: (item) => unawaited(_editQueuedInput(item)),
                  onDelete: (item) => unawaited(_deleteQueuedInput(item)),
                  onRestore: (item) => unawaited(_restoreQueuedEdit(item)),
                  onResume: () => unawaited(_controller.resumeInputQueue()),
                  onRefresh: () => unawaited(_controller.refreshInputQueue()),
                ),
                if (_controller.pendingQueueSubmission != null)
                  TextButton(
                    key: const Key('queue-confirm-submission'),
                    onPressed: _sending || widget.session.runtimeLease == null
                        ? null
                        : () => unawaited(_retryQueueSubmission()),
                    child: const Text('核对上次入队结果'),
                  ),
                if (_controller.hasSavedQueueDraft)
                  TextButton(
                    key: const Key('queue-restore-draft'),
                    onPressed: _restoreSavedQueueDraft,
                    child: const Text('恢复之前的草稿'),
                  ),
              ],
              DecoratedBox(
                decoration: BoxDecoration(
                  color: _composerEnabled
                      ? theme.floatingSurface
                      : colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(AppLayout.composerRadius),
                  border: Border.all(color: theme.subtleBorder),
                  boxShadow: _composerEnabled
                      ? [
                          BoxShadow(
                            color: theme.composerShadow,
                            blurRadius: 12,
                            offset: const Offset(0, 3),
                          ),
                        ]
                      : null,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_images.isNotEmpty)
                      ConversationImages(
                        images: _images,
                        ready: _controller.imageTurnReady,
                        progress: _controller.uploadProgress,
                        onCancel: _controller.cancelUpload,
                        onRemove: _controller.sending || _picking ? null
                            : (index) => setState(() => _images.removeAt(index)),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppLayout.space16,
                        AppLayout.space10,
                        AppLayout.space14,
                        AppLayout.space4,
                      ),
                      child: TextField(
                        key: const Key('turn-input'),
                        focusNode: _draftFocus,
                        controller: _draftController,
                        enabled: _composerEnabled,
                        minLines: 1,
                        maxLines: 5,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: _composerHint,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: AppLayout.space4,
                          ),
                          isDense: true,
                        ),
                      ),
                    ),
                    if (_sendError != null) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppLayout.space16,
                        ),
                        child: Text(
                          _sendError!,
                          key: const Key('turn-send-error'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.error,
                          ),
                        ),
                      ),
                      if (_outcomeUnknown)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppLayout.space8,
                          ),
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 4,
                            children: [
                              TextButton.icon(
                                key: const Key('turn-unknown-refresh'),
                                onPressed: widget.session.runtimeLease == null
                                    ? null
                                    : () => unawaited(_bindRuntime()),
                                icon: const Icon(Icons.refresh_rounded, size: 18),
                                label: const Text('刷新会话核对'),
                              ),
                              TextButton(
                                key: const Key('turn-unknown-dismiss'),
                                onPressed: _clearUnknownOutcome,
                                child: const Text('已核对，继续编辑'),
                              ),
                            ],
                          ),
                        ),
                    ],
                    if (_controller.controlError != null) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppLayout.space16,
                        ),
                        child: Text(
                          _controller.controlError!,
                          key: const Key('conversation-control-error'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.error,
                          ),
                        ),
                      ),
                    ],
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        AppLayout.space10,
                        hasToolbarSelectors ? AppLayout.space2 : 0,
                        AppLayout.space8,
                        AppLayout.space8,
                      ),
                      child: Row(
                        key: const Key('composer-toolbar'),
                        children: [
                          if (_controller.supportsImages)
                            IconButton(
                              tooltip: '添加图片',
                              onPressed: !_composerEnabled || _controller.sending ||
                                  _picking || _images.length >= 4 ? null : _pickImages,
                              icon: const Icon(Icons.add_photo_alternate_outlined),
                            ),
                          Expanded(
                            child: SingleChildScrollView(
                              key: const Key('composer-options-scroll'),
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  if (capabilities?.accessMode != null)
                                    _ChoiceSelector(
                                      key: const Key('access-mode-selector'),
                                      icon: Icons.shield_outlined,
                                      tooltipLabel: '访问',
                                      choices: capabilities!.accessMode!,
                                      selectedId: _accessModeId,
                                      enabled: selectorEnabled,
                                      onSelected: (value) {
                                        _controller.selectAccessMode(value);
                                      },
                                    ),
                                  if (capabilities?.accessMode != null &&
                                      capabilities?.reasoningEffort != null)
                                    const SizedBox(width: AppLayout.space6),
                                  if (capabilities?.reasoningEffort != null)
                                    _ChoiceSelector(
                                      key: const Key('reasoning-effort-selector'),
                                      icon: Icons.psychology_outlined,
                                      tooltipLabel: '推理',
                                      choices: capabilities!.reasoningEffort!,
                                      selectedId: _reasoningEffortId,
                                      enabled: selectorEnabled,
                                      onSelected: (value) {
                                        _controller.selectReasoningEffort(value);
                                      },
                                    ),
                                  if ((capabilities?.accessMode != null ||
                                          capabilities?.reasoningEffort != null) &&
                                      capabilities?.modelCatalog != null)
                                    const SizedBox(width: AppLayout.space6),
                                  if (capabilities?.modelCatalog != null)
                                    _ModelSelector(
                                      key: const Key('model-selector'),
                                      catalog: capabilities!.modelCatalog!,
                                      selected: _modelSelection,
                                      enabled: selectorEnabled,
                                      onSelected: (value) {
                                        _controller.selectModel(value);
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: AppLayout.space8),
                          if (_controller.canInterrupt || _controller.interrupting)
                            Padding(
                              padding: const EdgeInsets.only(right: AppLayout.space6),
                              child: IconButton.filled(
                                key: const Key('turn-interrupt'),
                                tooltip: '停止任务',
                                style: IconButton.styleFrom(
                                  backgroundColor: colors.error,
                                  foregroundColor: colors.onError,
                                  minimumSize: const Size(36, 36),
                                  padding: EdgeInsets.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: _controller.canInterrupt
                                    ? () => unawaited(_interrupt())
                                    : null,
                                icon: _controller.interrupting
                                    ? const SizedBox.square(
                                        dimension: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.stop_rounded, size: 19),
                              ),
                            ),
                          if (_controller.supportsInputQueue ||
                              !(_controller.canInterrupt || _controller.interrupting))
                            IconButton.filled(
                              key: const Key('turn-send'),
                              tooltip: _images.isEmpty && _controller.willQueueInput ? '加入队列' : '发送',
                              style: IconButton.styleFrom(
                                backgroundColor: colors.primary,
                                foregroundColor: colors.onPrimary,
                                disabledBackgroundColor: colors.surfaceContainerHigh,
                                disabledForegroundColor:
                                    colors.onSurfaceVariant.withValues(alpha: .5),
                                minimumSize: const Size(36, 36),
                                padding: EdgeInsets.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: _canSend ? () => unawaited(_send()) : null,
                              icon: _sending
                                  ? const SizedBox.square(
                                      dimension: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.arrow_upward_rounded, size: 19),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _composerHint => _controller.composerHint;
}

class _ApprovalActions extends StatelessWidget {
  const _ApprovalActions({required this.approval, required this.resolving,
    required this.canApprove, required this.canDeny,
    required this.onApprove, required this.onDeny});

  final GatewayMessage approval;
  final bool resolving;
  final bool canApprove;
  final bool canDeny;
  final VoidCallback onApprove;
  final VoidCallback onDeny;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.approvalSurface,
        borderRadius: BorderRadius.circular(AppLayout.cardRadius),
        border: Border.all(color: theme.approvalBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppLayout.space14,
          AppLayout.space12,
          AppLayout.space12,
          AppLayout.space10,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.shield_outlined,
                  size: 17,
                  color: theme.semantics.warning,
                ),
                const SizedBox(width: AppLayout.space6),
                Expanded(
                  child: Text(
                    approval.title ?? '需要审批',
                    key: const Key('pending-approval-title'),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            if (approval.approvalDescription?.isNotEmpty == true) ...[
              const SizedBox(height: AppLayout.space4),
              Text(
                approval.approvalDescription!,
                key: const Key('pending-approval-description'),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.mutedCaption,
              ),
            ],
            const SizedBox(height: AppLayout.space8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (resolving)
                  const Padding(
                    padding: EdgeInsets.only(right: AppLayout.space12),
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                TextButton(
                  key: const Key('approval-deny'),
                  onPressed: canDeny ? onDeny : null,
                  child: const Text('拒绝'),
                ),
                const SizedBox(width: AppLayout.space6),
                FilledButton(
                  key: const Key('approval-approve'),
                  onPressed: canApprove ? onApprove : null,
                  child: const Text('批准'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ConversationTitle extends StatelessWidget {
  const _ConversationTitle({
    required this.summary,
    required this.status,
    required this.session,
    required this.providerIcon,
    required this.expanded,
    required this.onTap,
  });

  final ConversationSummary summary;
  final ConversationStatus status;
  final DeviceSession session;
  final Widget providerIcon;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final statusColor = switch (status) {
      ConversationStatus.unknown => colorScheme.outline,
      ConversationStatus.running => Theme.of(context).semantics.success,
      ConversationStatus.waitingApproval => Theme.of(context).semantics.warning,
      ConversationStatus.waitingUserInput => colorScheme.primary,
      ConversationStatus.error => colorScheme.error,
      ConversationStatus.idle ||
      ConversationStatus.archived => colorScheme.outline,
    };
    return InkWell(
      key: const Key('conversation-title-metadata-toggle'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppLayout.compactRadius),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: Theme.of(context).badgeSurface,
                  borderRadius: BorderRadius.circular(AppLayout.subtleRadius),
                ),
                alignment: Alignment.center,
                child: providerIcon,
              ),
              const SizedBox(width: AppLayout.space10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summary.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 1),
                    Row(
                      key: const Key('conversation-title-status'),
                      children: [
                        Expanded(
                          child: Text(
                            session.displayDeviceName,
                            key: const Key('conversation-device-context'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: colorScheme.onSurfaceVariant),
                          ),
                        ),
                        const SizedBox(width: AppLayout.space8),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          _statusLabel(status),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              AnimatedRotation(
                key: const Key('conversation-title-metadata-arrow'),
                turns: expanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: Icon(
                  Icons.expand_more,
                  size: 20,
                  semanticLabel: expanded ? '收起会话信息' : '展开会话信息',
                ),
              ),
              const SizedBox(width: AppLayout.space8),
            ],
          ),
          ConnectionTrafficView(
            key: const Key('conversation-connection-traffic'),
            read: () => session.connectionTraffic,
            compact: true,
          ),
        ],
      ),
    );
  }
}

class _ConversationMetadataPanel extends StatelessWidget {
  const _ConversationMetadataPanel({
    super.key,
    required this.summary,
  });

  final ConversationSummary summary;

  bool get _hasPreview =>
      summary.preview != null && summary.preview!.isNotEmpty;
  bool get _hasModel =>
      summary.model != null || summary.reasoningEffort != null;
  bool get _hasWorkspace => summary.workspaceRoot != null;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final secondaryStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
        );
    return FloatingDetailPanel(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.45),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(AppLayout.space16, AppLayout.space10, AppLayout.space16, AppLayout.space12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(Icons.shield_outlined, size: 16),
                  const SizedBox(width: AppLayout.space6),
                  Expanded(child: Text(
                    '权限 · ${summary.permissionLevel}',
                    style: secondaryStyle,
                  )),
                ],
              ),
              if (_hasPreview) ...[
                const SizedBox(height: AppLayout.space6),
                Text(
                  summary.preview!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: secondaryStyle,
                ),
              ],
              if (_hasModel) ...[
                const SizedBox(height: AppLayout.space6),
                Text(
                  [summary.model, summary.reasoningEffort]
                      .whereType<String>()
                      .join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: secondaryStyle,
                ),
              ],
              if (_hasWorkspace) ...[
                const SizedBox(height: AppLayout.space6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.folder_outlined, size: 16),
                    const SizedBox(width: AppLayout.space6),
                    Expanded(
                      child: SelectableText(
                        summary.workspaceRoot!,
                        style: Theme.of(context).pathText,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ChoiceSelector extends StatelessWidget {
  const _ChoiceSelector({
    super.key,
    required this.icon,
    required this.tooltipLabel,
    required this.choices,
    required this.selectedId,
    required this.enabled,
    required this.onSelected,
  });

  final IconData icon;
  final String tooltipLabel;
  final ProviderChoiceSet choices;
  final String? selectedId;
  final bool enabled;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final selected = choices.option(selectedId);
    final available = choices.availableOptions;
    final canChoose = enabled && available.length > 1;
    return PopupMenuButton<String>(
      enabled: canChoose,
      initialValue: selectedId,
      tooltip: canChoose ? '选择$tooltipLabel' : '',
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final option in choices.options)
          PopupMenuItem<String>(
            value: option.id,
            enabled: option.enabled,
            child: _OptionLabel(
              title: option.displayName,
              description: option.enabled
                  ? option.description
                  : option.disabledReason ?? option.description,
            ),
          ),
      ],
      child: _SelectorFace(
        icon: icon,
        label: selected?.displayName ??
            (available.isEmpty ? '无可用选项' : '请选择'),
        enabled: canChoose,
      ),
    );
  }
}

class _ModelSelector extends StatelessWidget {
  const _ModelSelector({
    super.key,
    required this.catalog,
    required this.selected,
    required this.enabled,
    required this.onSelected,
  });

  final ModelCatalog catalog;
  final ModelSelection? selected;
  final bool enabled;
  final ValueChanged<ModelSelection> onSelected;

  @override
  Widget build(BuildContext context) {
    final available = catalog.availableSelections.toList(growable: false);
    final canChoose = enabled && available.length > 1;
    return PopupMenuButton<ModelSelection>(
      enabled: canChoose,
      initialValue: selected,
      tooltip: canChoose ? '选择模型' : '',
      onSelected: onSelected,
      itemBuilder: _entries,
      child: _SelectorFace(
        icon: Icons.memory_outlined,
        label: _selectionLabel ??
            (available.isEmpty ? '无可用模型' : '请选择模型'),
        enabled: canChoose,
      ),
    );
  }

  List<PopupMenuEntry<ModelSelection>> _entries(BuildContext context) {
    if (catalog case final FlatModelCatalog flat) {
      return [
        for (final model in flat.models)
          PopupMenuItem<ModelSelection>(
            value: FlatModelSelection(modelId: model.id),
            enabled: model.enabled,
            child: _OptionLabel(
              title: model.displayName,
              description: model.enabled
                  ? model.description
                  : model.disabledReason ?? model.description,
            ),
          ),
      ];
    }
    final grouped = catalog as GroupedModelCatalog;
    return [
      for (final provider in grouped.providers) ...[
        PopupMenuItem<ModelSelection>(
          enabled: false,
          height: 34,
          child: Text(
            provider.displayName,
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
        for (final model in provider.models)
          PopupMenuItem<ModelSelection>(
            value: GroupedModelSelection(
              providerId: provider.id,
              modelId: model.id,
            ),
            enabled: model.enabled,
            child: Padding(
              padding: const EdgeInsets.only(left: AppLayout.space12),
              child: _OptionLabel(
                title: model.displayName,
                description: model.enabled
                    ? model.description
                    : model.disabledReason ?? model.description,
              ),
            ),
          ),
      ],
    ];
  }

  String? get _selectionLabel {
    final model = catalog.modelFor(selected);
    if (model == null) return null;
    if (catalog case final GroupedModelCatalog grouped) {
      final provider = grouped.providerFor(selected);
      if (provider != null) {
        return '${provider.displayName} · ${model.displayName}';
      }
    }
    return model.displayName;
  }
}

class _SelectorFace extends StatelessWidget {
  const _SelectorFace({
    required this.icon,
    required this.label,
    required this.enabled,
  });

  final IconData icon;
  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = enabled ? colors.onSurface : colors.onSurfaceVariant;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 180),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.badgeSurface,
          borderRadius: BorderRadius.circular(AppLayout.fullRadius),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppLayout.space10,
            vertical: AppLayout.space6,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: AppLayout.space6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.pillLabel.copyWith(color: color),
                ),
              ),
              if (enabled) ...[
                const SizedBox(width: AppLayout.space2),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 15,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionLabel extends StatelessWidget {
  const _OptionLabel({required this.title, this.description});

  final String title;
  final String? description;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title),
          if (description != null && description!.isNotEmpty)
            Text(
              description!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      );
}

class _NoHistoryNotice extends StatelessWidget {
  const _NoHistoryNotice();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(AppLayout.space16),
      decoration: BoxDecoration(
        color: theme.elevatedSurface,
        borderRadius: BorderRadius.circular(AppLayout.cardRadius),
        border: Border.all(color: theme.subtleBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppIconBadge(
            icon: Icons.info_outline_rounded,
            size: 32,
            iconSize: 18,
          ),
          const SizedBox(width: AppLayout.space12),
          Expanded(
            child: Text(
              'Host 当前没有返回已提交的历史内容；连接后的实时输出仍会显示在这里。',
              style: theme.mutedText,
            ),
          ),
        ],
      ),
    );
  }
}

String _statusLabel(ConversationStatus status) {
  return switch (status) {
    ConversationStatus.unknown => "状态未知",
    ConversationStatus.idle => '空闲',
    ConversationStatus.running => '运行中',
    ConversationStatus.waitingApproval => '等待审批',
    ConversationStatus.waitingUserInput => '等待输入',
    ConversationStatus.error => '错误',
    ConversationStatus.archived => '已归档',
  };
}
