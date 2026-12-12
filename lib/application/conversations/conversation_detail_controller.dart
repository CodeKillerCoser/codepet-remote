import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'conversation_message_cache.dart';
import 'conversation_image_upload.dart';

import '../../core/domain/models.dart';
import '../../core/domain/conversation_input_queue.dart';
import '../ports/conversation_input_queue_gateway.dart';
import '../errors/application_failures.dart';
import '../ports/gateway_client.dart';
import '../ports/trace_recorder.dart';
import '../sessions/device_session.dart';
import '../support/application_notifier.dart';
import '../sync/gateway_event_window.dart';

const Duration _interactionRetryInterval = Duration(seconds: 10);
const String unknownTurnOutcomeMessage =
    '上次发送结果未知。请先刷新会话核对；确认后再次发送会创建新请求，仍可能产生重复任务。';

class ConversationDetailController extends ApplicationNotifier {
  ConversationDetailController({
    required DeviceSession session,
    required ConversationSummary conversation,
    DateTime Function()? now,
  })  : _session = session,
        _now = now ?? (() => DateTime.now().toUtc()) {
    _conversation = conversation;
    _detail = ConversationDetail(summary: conversation);
    _historyRevision = session.historyRevision;
    _observedLease = session.runtimeLease;
    session.addListener(_sessionChanged);
  }

  late int _historyRevision;
  bool _recoveringHistory = false;
  Timer? _queueTimer;
  ConversationInputQueue? _queueProjection;
  DeviceSessionRuntimeLease? _queueLease;
  bool _queueLoading = false;
  bool _queueBusy = false;
  String? _queueError;
  String? _queueNotice;
  int? _queueEventRevision;
  DeviceSession _session;
  late ConversationSummary _conversation;
  final DateTime Function() _now;
  ConversationMessageSource? _source;
  ConversationDetail? _localDetail;
  ConversationDetail? get _detail => _source?.detail ?? _localDetail;
  set _detail(ConversationDetail? value) {
    _localDetail = value;
    if (value != null && _source != null) _source!.detail = value;
  }
  Timer? _interactionRetryTimer;
  final Set<String> _appliedCursors = {};
  final Set<String> _tracedFirstOutputTurns = {};
  DeviceSessionRuntimeLease? _observedLease;
  _CapabilityBinding? _binding;
  GatewayProvider? _provider;
  PendingTurnSend? _pendingSend;
  String? _error;
  String? _sendError;
  String? _interactionError;
  String? _controlError;
  String? _releaseError;
  bool _resumingReleased = false;
  String? _accessModeId;
  String? _reasoningEffortId;
  ModelSelection? _modelSelection;
  int _runtimeEpoch = 0;
  bool _disposed = false;
  bool _sending = false;
  bool _interactionAcquired = false;
  bool _interactionRequestInFlight = false;
  bool _selectionInitializedFromInteraction = false;
  bool _outcomeUnknown = false;
  bool _staleCapabilities = false;
  bool _interrupting = false;
  String? _resolvingApprovalId;
  bool _followOutputRequested = false;
  String? _markingReadToken;
  String? _lastInteractionFailure;
  DateTime? _lastMarkReadFailureLogAt;
  (TraceCorrelation?, String, String)? _pendingRenderTrace;

  DeviceSession get session => _session;
  GatewayProvider? get provider => _provider;
  ConversationDetail? get detail => _detail;
  String? get error => _error;
  String? get sendError => _sendError;
  String? get interactionError => _interactionError;
  String? get controlError => _controlError;
  String? get accessModeId => _accessModeId;
  String? get reasoningEffortId => _reasoningEffortId;
  ModelSelection? get modelSelection => _modelSelection;
  bool get sending => _sending;
  bool get interactionAcquired => _interactionAcquired;
  bool get outcomeUnknown => _outcomeUnknown;
  bool get staleCapabilities => _staleCapabilities;
  bool get hasLoadedHistory => _source?.initialized == true;
  bool get loadingEarlier => _source?.loadingEarlier ?? false;
  bool get refreshingLatest => _source?.refreshingLatest ?? false;
  bool get canRefreshLatest => _source?.initialized == true &&
      _source?.loadLatest != null && _source?.refreshingLatest == false &&
      _session.connectionState == DeviceConnectionState.online;

  Future<void> refreshLatest() async {
    if (canRefreshLatest) await _source!.refreshLatest();
  }
  bool get hasEarlier => _source?.nextCursor != null;
  String? get historyError => _source?.historyError;
  bool get interrupting => _interrupting;
  String? get resolvingApprovalId => _resolvingApprovalId;

  GatewayMessage? get pendingApproval {
    final pending = _detail?.committedMessages
        .where((message) => message.kind == 'approval' &&
            message.approvalStatus == 'pending' &&
            message.resource != null &&
            message.approvalDecisions.isNotEmpty)
        .toList(growable: false);
    if (pending == null || pending.isEmpty) return null;
    pending.sort((left, right) => right.createdAt.compareTo(left.createdAt));
    return pending.first;
  }

  ConversationSummary get currentConversation {
    final key = conversationRoutingKey(_conversation);
    var resolved = _conversation;
    var readState = _conversation.readState;
    for (final conversation in _session.conversations) {
      if (conversationRoutingKey(conversation) == key) {
        resolved = conversation;
        readState = readState.merge(conversation.readState);
        break;
      }
    }
    final providerId =
        _conversation.resource?.providerId ?? _conversation.providerId;
    final recent = _session.recentControllerFor(providerId);
    if (recent != null) {
      for (final conversation in recent.conversations) {
        if (conversationRoutingKey(conversation) == key) {
          if (identical(resolved, _conversation)) {
            resolved = conversation;
          }
          readState = readState.merge(conversation.readState);
          break;
        }
      }
    }
    return resolved.withReadState(readState);
  }

  String get _interactionProviderId => currentConversation.resource?.providerId ?? currentConversation.providerId;
  bool get interactionPaused => _session.interactionPaused(_interactionProviderId) ||
      (_provider?.status == ProviderStatus.stopped &&
       _provider?.methods.contains('conversation.releaseInteraction') == true);
  bool get releasing => _session.interactionReleasing(_interactionProviderId);
  String? get releaseError => _releaseError;
  bool get canRelease => !_disposed && !releasing && !_resumingReleased &&
      _session.runtimeLease?.supportsConversationRelease == true &&
      _provider?.connectionStatus != 'offline' &&
      _provider?.methods.contains('conversation.releaseInteraction') == true;
  bool get resumingReleased => _resumingReleased;
  bool get canResumeReleased => interactionPaused && !releasing && !_resumingReleased &&
      _session.runtimeLease != null && _provider != null &&
      _provider?.connectionStatus != 'offline' &&
      (_provider?.status == ProviderStatus.ready || _provider?.status == ProviderStatus.stopped);

  Future<void> releaseImmediately() async {
    if (!canRelease) return;
    final session = _session;
    final conversation = currentConversation;
    _releaseError = null;
    try {
      await session.releaseConversation(conversation);
    } catch (error) {
      if (_disposed || !identical(session, _session) ||
          conversationRoutingKey(conversation) != conversationRoutingKey(currentConversation)) {
        return;
      }
      _releaseError = '立即释放失败，已暂停自动接管：$error';
      notifyApplicationListeners();
    }
  }

  Future<void> resumeReleased() async {
    if (!canResumeReleased) return;
    final session = _session;
    final lease = session.runtimeLease!;
    final conversation = currentConversation;
    final providerId = _interactionProviderId;
    _resumingReleased = true;
    session.pauseProviderInteraction(providerId);
    final revision = session.interactionRevision(providerId);
    _releaseError = null;
    notifyApplicationListeners();
    try {
      // A released instance is Stopped and its summary can lack loaded capability
      // details. Explicit resume must reach the Host before ordinary reload can
      // use the Ready capability binding. Stay paused through status transitions.
      if (lease.supportsConversationResume) {
        final result = await lease.resumeConversation(conversation);
        if (result.interaction == null) {
          throw result.interactionError ?? StateError('Conversation interaction was not acquired');
        }
      } else {
        await lease.acquireInteraction(conversation);
      }
      if (_disposed || !identical(session, _session) || !session.ownsRuntimeLease(lease) ||
          revision != session.interactionRevision(providerId) ||
          conversationRoutingKey(conversation) != conversationRoutingKey(currentConversation)) {
        return;
      }
      if (session.resumeProviderInteraction(providerId)) await reload(forceRefresh: true);
    } catch (error) {
      if (!_disposed && identical(session, _session) &&
          conversationRoutingKey(conversation) == conversationRoutingKey(currentConversation)) {
        _releaseError = '重新接管失败：$error';
      }
    } finally {
      _resumingReleased = false;
      if (!_disposed) notifyApplicationListeners();
    }
  }

  bool get canForceTakeover =>
      !_disposed && !interactionPaused && !_interactionAcquired && !_interactionRequestInFlight &&
      !_sending && !_outcomeUnknown && _interactionError != null &&
      (_lastInteractionFailure == 'conversation_write_conflict' ||
       _lastInteractionFailure == 'force_takeover_failed') &&
      _session.runtimeLease?.supportsConversationResume == true &&
      _provider?.isAvailable == true &&
      _detail?.effectiveStatus == ConversationStatus.idle &&
      _detail?.activeTurn == null && pendingApproval == null;

  Future<void> forceTakeover() async {
    if (!canForceTakeover) return;
    final lease = _session.runtimeLease!;
    final binding = _binding;
    if (binding == null) return;
    _interactionRetryTimer?.cancel();
    _interactionRetryTimer = null;
    await _acquireInteraction(
      lease: lease, binding: binding,
      conversation: currentConversation, epoch: _runtimeEpoch,
      acquire: () async {
        final result = await lease.resumeConversation(currentConversation, force: true);
        if (result.interaction == null) {
          throw result.interactionError ?? StateError('Conversation interaction was not acquired');
        }
        return result.interaction!;
      },
    );
  }

  bool consumeFollowOutputRequest() {
    final value = _followOutputRequested;
    _followOutputRequested = false;
    return value;
  }

  (TraceCorrelation?, String, String)? consumePendingRenderTrace() {
    final value = _pendingRenderTrace;
    _pendingRenderTrace = null;
    return value;
  }

  void replace({
    required DeviceSession session,
    required ConversationSummary conversation,
  }) {
    _lastInteractionFailure = null;
    _releaseError = null;
    _releaseSource();
    if (!identical(_session, session)) {
      _session.removeListener(_sessionChanged);
      _session = session;
      _session.addListener(_sessionChanged);
    }
    _conversation = conversation;
    _observedLease = _session.runtimeLease;
    unawaited(reload());
  }

  void _sessionChanged() {
    if (_historyRevision != _session.historyRevision) {
      _historyRevision = _session.historyRevision;
      unawaited(_recoverHistory());
    }
    final queueRevision = _session.inputQueueRevisions[_queueKey];
    if (queueRevision != _queueEventRevision) {
      _queueEventRevision = queueRevision;
      unawaited(refreshInputQueue());
    }
    if (interactionPaused) {
      _interactionRetryTimer?.cancel();
      _interactionRetryTimer = null;
      _interactionAcquired = false;
    }
    final lease = _session.runtimeLease;
    final conversation = currentConversation;
    final provider = _session.providerForConversation(conversation);
    // Explicit resume owns the transition from Stopped through Starting to Ready.
    // Do not start an overlapping snapshot load on those status notifications.
    if (_resumingReleased && _sameLease(_observedLease, lease)) {
      _provider = provider;
      notifyApplicationListeners();
      return;
    }
    final nextBinding = lease == null || provider == null
        ? null
        : _CapabilityBinding.from(lease, provider);
    if (_sameLease(_observedLease, lease) && _binding == nextBinding) {
      _provider = provider;
      final detail = _detail;
      if (detail != null) {
        // The subscribed detail stream owns execution once its snapshot lands.
        final summary = hasLoadedHistory
            ? conversation.mergeRuntimeMetadata(detail.summary).withReadState(
                detail.summary.readState.merge(conversation.readState))
            : detail.summary.mergeRuntimeMetadata(conversation).withReadState(
                detail.summary.readState.merge(conversation.readState));
        _detail = detail.withSummary(summary);
        if (hasLoadedHistory && lease != null && nextBinding != null) {
          _markReadIfVisible(summary, _runtimeEpoch, lease, nextBinding);
        }
      }
      notifyApplicationListeners();
      return;
    }
    _observedLease = lease;
    unawaited(reload());
  }

  Future<void> _recoverHistory() async {
    if (_recoveringHistory) return;
    _recoveringHistory = true;
    try {
      do {
        final lease = _observedLease;
        final binding = _binding;
        if (_disposed || lease == null || binding == null || _source == null) return;
        final revision = _session.historyRevision;
        unawaited(refreshInputQueue());
        await _loadSnapshot(lease: lease, binding: binding, conversation: currentConversation,
          epoch: _runtimeEpoch, historyRevision: revision);
        if (revision == _session.historyRevision) return;
      } while (!_disposed);
    } finally {
      _recoveringHistory = false;
    }
  }

  bool _sameLease(
    DeviceSessionRuntimeLease? left,
    DeviceSessionRuntimeLease? right,
  ) => left?.sameRuntime(right) ?? right == null;

  Future<void> reload({bool forceRefresh = false}) async {
    final epoch = ++_runtimeEpoch;
    final historyRevision = _session.historyRevision;
    _markingReadToken = null;
    _interactionRetryTimer?.cancel();
    _interactionRetryTimer = null;
    final previousBinding = _binding;
    _releaseSource();
    _appliedCursors.clear();
    final lease = _session.runtimeLease;
    final conversation = currentConversation;
    final provider = _session.providerForConversation(conversation);
    final binding = lease == null || provider == null
        ? null
        : _CapabilityBinding.from(lease, provider);
    final pendingSend = _pendingSend;
    final sameConversation = pendingSend != null &&
        conversationRoutingKey(pendingSend.conversation) ==
            conversationRoutingKey(conversation);
    final preserveUnknown = sameConversation &&
        (_outcomeUnknown || (_sending && previousBinding != binding));
    _observedLease = lease;
    _binding = binding;
    _provider = provider;
    _detail = (_detail ?? ConversationDetail(summary: conversation))
        .withSummary(conversation);
    if (lease != null && provider != null && binding != null) {
      _error = null;
    }
    _sendError = preserveUnknown ? unknownTurnOutcomeMessage : null;
    _interactionError = null;
    _controlError = null;
    _accessModeId = null;
    _reasoningEffortId = null;
    _modelSelection = null;
    _sending = false;
    uploadProgress = null;
    _interactionAcquired = false;
    _interactionRequestInFlight = false;
    _selectionInitializedFromInteraction = false;
    _outcomeUnknown = preserveUnknown;
    if (!preserveUnknown) {
      _pendingSend = null;
    }
    _staleCapabilities = false;
    _interrupting = false;
    _resolvingApprovalId = null;
    notifyApplicationListeners();
    if (lease == null || provider == null || binding == null) return;
    if (!provider.capabilitiesLoaded) return;
    unawaited(refreshInputQueue());
    final source = _session.messageCache.acquire(conversation, binding);
    _source = source;
    source.addListener(_sourceChanged);
    if (source.initialLoad != null) {
      await source.initialLoad!.future;
      if (_acceptsRuntime(epoch, lease, binding)) await reload(forceRefresh: forceRefresh);
      return;
    }
    if (forceRefresh || source.streamError != null) {
      source.version++;
      source.initialized = false;
      unawaited(source.window?.close());
      source.window = null;
    }
    if (source.initialized) {
      final mergedSummary = conversation
          .mergeRuntimeMetadata(source.detail.summary)
          .withReadState(
            source.detail.summary.readState.merge(conversation.readState),
          );
      source.detail = source.detail.withSummary(mergedSummary);
      _initializeSelection(source.detail.summary);
      notifyApplicationListeners();
      _markReadIfVisible(source.detail.summary, epoch, lease, binding);
      if (provider.methods.contains('turn.send')) {
        await _acquireInteraction(lease: lease, binding: binding,
          conversation: conversation, epoch: epoch);
      }
      _markReadIfVisible(source.detail.summary, epoch, lease, binding);
      return;
    }

    final initialLoad = Completer<void>();
    source.initialLoad = initialLoad;
    try {
      ConversationResumeResult? resumed;
      GatewayEventWindow? resumeWindow;
      if (provider.methods.contains('turn.send')) {
        if (lease.supportsConversationResume) {
          resumeWindow = lease.openEventWindow();
        }
        await _acquireInteraction(
          lease: lease,
          binding: binding,
          conversation: conversation,
          epoch: epoch,
          acquire: resumeWindow == null ? null : () async {
            final result = await lease.resumeConversation(conversation);
            resumed = result;
            if (result.interaction == null) {
              throw result.interactionError ?? StateError('Conversation interaction was not acquired');
            }
            return result.interaction!;
          },
        );
      }
      if (!_acceptsRuntime(epoch, lease, binding)) {
        if (resumeWindow != null) await resumeWindow.close();
        return;
      }
      if (!provider.methods.contains('conversation.get')) {
        if (_acceptsRuntime(epoch, lease, binding)) {
          _error = '当前 Provider 不支持加载会话详情。';
          notifyApplicationListeners();
        }
        if (resumeWindow != null) await resumeWindow.close();
        return;
      }
      await _loadSnapshot(
        lease: lease,
        binding: binding,
        conversation: conversation,
        epoch: epoch,
        initializeSelection: true,
        historyRevision: historyRevision,
        loadHistory: resumed?.loadHistory,
        eventWindow: resumeWindow,
      );
    } finally {
      source.initialLoad = null;
      initialLoad.complete();
    }
  }

  Future<void> _acquireInteraction({
    required DeviceSessionRuntimeLease lease,
    required _CapabilityBinding binding,
    required ConversationSummary conversation,
    required int epoch,
    Future<ConversationInteraction> Function()? acquire,
  }) async {
    if (interactionPaused || _interactionRequestInFlight ||
        !_acceptsRuntime(epoch, lease, binding)) {
      return;
    }
    final interactionRevision = _session.interactionRevision(_interactionProviderId);
    _interactionRequestInFlight = true;
    notifyApplicationListeners();
    try {
      final interaction = await (acquire?.call() ?? lease.acquireInteraction(conversation));
      if (!_acceptsRuntime(epoch, lease, binding) || interactionPaused ||
          interactionRevision != _session.interactionRevision(_interactionProviderId)) {
        return;
      }
      if (_lastInteractionFailure != null) {
        _session.logger.info(
          'Conversation interaction recovered for device '
          '${_session.device.deviceId} conversation=${conversation.id}',
        );
      } else {
        _session.logger.fine(
          'Conversation interaction acquired for device '
          '${_session.device.deviceId} conversation=${conversation.id}',
        );
      }
      _lastInteractionFailure = null;
      _interactionAcquired = true;
      _interactionError = null;
      if (!_selectionInitializedFromInteraction &&
          _hasSelection(interaction.selection)) {
        _initializeSelectionFrom(interaction.selection);
        _selectionInitializedFromInteraction = true;
      }
      notifyApplicationListeners();
    } catch (error, stackTrace) {
      if (!_acceptsRuntime(epoch, lease, binding) || interactionPaused ||
          interactionRevision != _session.interactionRevision(_interactionProviderId)) {
        return;
      }
      if (error is GatewayProtocolException && error.code == 'interaction_released') {
        _session.pauseProviderInteraction(_interactionProviderId);
        return;
      }
      final failure = error is GatewayProtocolException
          ? error.code
          : error.runtimeType.toString();
      if (_lastInteractionFailure != failure) {
        _session.logger.warning(
          'Conversation interaction acquisition failed for device '
          '${_session.device.deviceId} conversation=${conversation.id} '
          'classification=$failure',
          error: error,
          stackTrace: stackTrace,
        );
      }
      _lastInteractionFailure = failure;
      _interactionAcquired = false;
      _interactionError = _interactionFailureMessage(error);
      _scheduleInteractionRetry(
        lease: lease,
        binding: binding,
        conversation: conversation,
        epoch: epoch,
      );
      notifyApplicationListeners();
    } finally {
      if (epoch == _runtimeEpoch) {
        _interactionRequestInFlight = false;
        notifyApplicationListeners();
      }
    }
  }

  void _scheduleInteractionRetry({
    required DeviceSessionRuntimeLease lease,
    required _CapabilityBinding binding,
    required ConversationSummary conversation,
    required int epoch,
  }) {
    _interactionRetryTimer?.cancel();
    _interactionRetryTimer = Timer(_interactionRetryInterval, () {
      unawaited(_acquireInteraction(
        lease: lease,
        binding: binding,
        conversation: conversation,
        epoch: epoch,
      ));
    });
  }

  bool _hasSelection(TurnSendSelection selection) =>
      selection.accessModeId != null ||
      selection.reasoningEffortId != null ||
      selection.model != null;

  String _interactionFailureMessage(Object error) {
    if (error is GatewayProtocolException &&
        error.code == 'conversation_write_conflict') {
      return '该会话正在被另一个客户端写入，暂时无法继续对话。';
    }
    if (error is GatewayProtocolException && error.code == 'conversation_active') {
      return '会话仍有活动，暂时无法强制接管。';
    }
    if (error is GatewayProtocolException && error.code == 'force_takeover_failed') {
      return '未能安全结束其他 Codex 进程，请重试或在电脑上关闭后再接管。';
    }
    return '无法获取会话交互权：$error';
  }

  Future<void> _loadSnapshot({
    required DeviceSessionRuntimeLease lease,
    required _CapabilityBinding binding,
    required ConversationSummary conversation,
    required int epoch,
    required int historyRevision,
    bool initializeSelection = false,
    Future<ConversationSnapshot> Function()? loadHistory,
    GatewayEventWindow? eventWindow,
  }) async {
    bool ownsSnapshot() => _acceptsRuntime(epoch, lease, binding) && historyRevision == _session.historyRevision;
    _error = null;
    notifyApplicationListeners();
    final window = eventWindow ?? lease.openEventWindow();
    final stopwatch = Stopwatch()..start();
    try {
      final snapshot = await (loadHistory?.call() ?? lease.getConversation(conversation));
      final fetchElapsedMs = stopwatch.elapsedMilliseconds;
      if (!ownsSnapshot()) {
        await window.close();
        return;
      }
      var detail = snapshot.detail;
      // Provider history can omit client read state or lag behind the list.
      // Preserve the activity observed when opening this snapshot so that the
      // read acknowledgement does not get skipped or acknowledge an old version.
      detail = detail.withSummary(conversation.mergeRuntimeMetadata(detail.summary).withReadState(
        conversation.readState.merge(detail.summary.readState),
      ));
      final baseline = window.startCursor;
      if (baseline == null) {
        throw const GatewayCursorGapException(
          'Detail event window has no subscribed baseline cursor',
        );
      }
      await window.waitForSnapshot(
        baselineCursor: baseline, snapshotCursor: snapshot.snapshotCursor,
      );
      if (!ownsSnapshot()) {
        await window.close();
        return;
      }
      final source = _source!;
      unawaited(source.window?.close());
      if (!ownsSnapshot()) {
        await window.close();
        return;
      }
      source.window = window;
      source.loadLatest = () async => (await lease.getConversation(conversation)).detail;
      source.nextCursor = snapshot.nextCursor;
      source.loadedCursors.clear();
      source.historyError = null;
      source.streamError = null;
      source.initialized = true;
      _detail = detail;
      _provider = _session.providerForConversation(conversation);
      if (initializeSelection && !_selectionInitializedFromInteraction) {
        _initializeSelection(detail.summary);
      }
      notifyApplicationListeners();
      _session.logger.fine(
        'Conversation snapshot loaded for device ${_session.device.deviceId} '
        'conversation=${conversation.id} '
        'messages=${detail.committedMessages.length} '
        'fetchElapsedMs=$fetchElapsedMs '
        'installElapsedMs=${stopwatch.elapsedMilliseconds - fetchElapsedMs} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      final logger = _session.logger;
      final deviceId = _session.device.deviceId;
      window.install(
        baselineCursor: baseline,
        snapshotCursor: snapshot.snapshotCursor,
        onEvent: source.applyEvent,
        onError: (Object error, StackTrace stackTrace) {
          if (source.closed) return;
          logger.warning('Conversation event window failed for device $deviceId conversation=${conversation.id}',
            error: error, stackTrace: stackTrace);
          source.streamError = '事件流异常：$error';
          source.initialized = false;
          source.notifyApplicationListeners();
          source.window = null;
          unawaited(window.close());
        },
      );
      _markReadIfVisible(_detail!.summary, epoch, lease, binding);
    } catch (error, stackTrace) {
      _session.logger.warning(
        'Conversation snapshot failed for device ${_session.device.deviceId} '
        'conversation=${conversation.id} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        error: error,
        stackTrace: stackTrace,
      );
      if (ownsSnapshot()) {
        final previousWindow = _source?.window;
        _source?.window = null;
        _source?.initialized = false;
        _error = error.toString();
        notifyApplicationListeners();
        if (previousWindow != null) unawaited(previousWindow.close());
      }
      await window.close();
    }
  }

  bool _acceptsRuntime(
    int epoch,
    DeviceSessionRuntimeLease lease,
    _CapabilityBinding binding,
  ) =>
      !_disposed &&
      epoch == _runtimeEpoch &&
      _binding == binding &&
      _session.ownsRuntimeLease(lease);

  void _initializeSelection(ConversationSummary summary) {
    _initializeSelectionFrom(summary.turnSendSelection);
  }

  void _initializeSelectionFrom(TurnSendSelection? current) {
    final capabilities = _provider?.capabilities.turnSend;
    _accessModeId = _initialChoice(
      capabilities?.accessMode,
      current?.accessModeId,
    );
    _reasoningEffortId = _initialChoice(
      capabilities?.reasoningEffort,
      current?.reasoningEffortId,
    );
    final catalog = capabilities?.modelCatalog;
    final currentModel = current?.model;
    if (catalog == null) {
      _modelSelection = null;
    } else if (catalog.accepts(currentModel)) {
      _modelSelection = currentModel;
    } else {
      final available = catalog.availableSelections.toList(growable: false);
      final defaultSelection = catalog.defaultSelection;
      _modelSelection = catalog.accepts(defaultSelection)
          ? defaultSelection
          : available.length == 1
              ? available.single
              : null;
    }
  }

  String? _initialChoice(ProviderChoiceSet? choices, String? current) {
    if (choices == null) return null;
    if (choices.accepts(current)) return current;
    if (choices.accepts(choices.defaultId)) return choices.defaultId;
    final available = choices.availableOptions;
    return available.length == 1 ? available.single.id : null;
  }

  void selectAccessMode(String? value) {
    _accessModeId = value;
    notifyApplicationListeners();
  }

  void selectReasoningEffort(String? value) {
    _reasoningEffortId = value;
    notifyApplicationListeners();
  }

  void selectModel(ModelSelection? value) {
    _modelSelection = value;
    notifyApplicationListeners();
  }

  void _applyEvent(
    GatewayEvent event,
    int epoch,
    DeviceSessionRuntimeLease lease,
    _CapabilityBinding binding,
  ) {
    if (!_acceptsRuntime(epoch, lease, binding) ||
        !_appliedCursors.add(event.eventCursor)) {
      return;
    }
    if (_appliedCursors.length > 512) {
      _appliedCursors.remove(_appliedCursors.first);
    }
    final detail = _detail;
    if (detail == null) return;
    _followOutputRequested |= event is TurnOutputDeltaEvent;
    if (event is TurnOutputDeltaEvent &&
        _tracedFirstOutputTurns.add(event.turnId)) {
      _pendingRenderTrace = (
        _session.traceRecorder.currentContext,
        event.eventCursor,
        event.turnId,
      );
    }
    if (event is ConversationActivityChangedEvent) {
      _markReadIfVisible(detail.summary, epoch, lease, binding);
    }
  }

  void _markReadIfVisible(
    ConversationSummary conversation,
    int epoch,
    DeviceSessionRuntimeLease lease,
    _CapabilityBinding binding,
  ) {
    if (!conversation.readState.unread ||
        !_acceptsRuntime(epoch, lease, binding)) {
      return;
    }
    final token = '$epoch\u0000${conversation.readState.activityVersion}';
    if (_markingReadToken == token) return;
    _markingReadToken = token;
    unawaited(_markRead(
      conversation,
      token: token,
      epoch: epoch,
      lease: lease,
      binding: binding,
    ));
  }

  Future<void> _markRead(
    ConversationSummary conversation, {
    required String token,
    required int epoch,
    required DeviceSessionRuntimeLease lease,
    required _CapabilityBinding binding,
  }) async {
    try {
      final state = await _session.markConversationRead(conversation);
      if (!_acceptsRuntime(epoch, lease, binding)) return;
      final detail = _detail;
      if (detail == null || detail.summary.id != conversation.id) return;
      _detail = detail.withSummary(
        detail.summary.withReadState(detail.summary.readState.merge(state)),
      );
      notifyApplicationListeners();
    } catch (error) {
      // Read acknowledgement is best-effort. Keeping the unread marker lets a
      // later snapshot or activity event safely retry it.
      final now = _now();
      final previous = _lastMarkReadFailureLogAt;
      if (previous == null ||
          now.difference(previous) >= const Duration(minutes: 1)) {
        _lastMarkReadFailureLogAt = now;
        _session.logger.fine(
          'Conversation read acknowledgement failed for device '
          '${_session.device.deviceId} conversation=${conversation.id} '
          'error=$error',
        );
      }
    } finally {
      if (_markingReadToken == token) _markingReadToken = null;
    }
  }

  void _sourceChanged() {
    final source = _source;
    final lease = _observedLease;
    final binding = _binding;
    if (source == null || source.closed || lease == null || binding == null) {
      return;
    }
    _error = source.streamError;
    final incoming = source.lastEvent;
    if (incoming != null) {
      final observed = incoming is ObservedGatewayEvent ? incoming : null;
      _session.traceRecorder.runWithContext(observed?.traceContext,
        () => _applyEvent(observed?.event ?? incoming, _runtimeEpoch, lease, binding));
    }
    notifyApplicationListeners();
  }

  void _releaseSource() {
    final source = _source;
    if (source == null) return;
    _localDetail = source.detail;
    source.removeListener(_sourceChanged);
    _session.messageCache.release(source);
    _source = null;
  }

  Future<void> loadEarlier() async {
    final source = _source;
    final lease = _observedLease;
    final binding = _binding;
    final epoch = _runtimeEpoch;
    final cursor = source?.nextCursor;
    if (source == null || source.closed || source.loadingEarlier ||
        cursor == null || lease == null || binding == null ||
        !_acceptsRuntime(epoch, lease, binding)) {
      return;
    }
    final version = source.version;
    source.loadingEarlier = true;
    source.historyError = null;
    notifyApplicationListeners();
    try {
      final page = await lease.getConversationPage(source.detail.summary, cursor: cursor);
      if (source.closed || source.version != version || !_session.ownsRuntimeLease(lease)) return;
      if (page.nextCursor == cursor ||
          (page.nextCursor != null && source.loadedCursors.contains(page.nextCursor))) {
        throw const FormatException('History returned a repeated page cursor');
      }
      source.detail = source.detail.prependHistory(page.detail);
      source.loadedCursors.add(cursor);
      source.nextCursor = page.nextCursor;
    } catch (error) {
      if (!source.closed && source.version == version) {
        source.historyError = '加载更早消息失败：$error';
      }
    } finally {
      source.loadingEarlier = false;
      if (!source.closed) source.notifyApplicationListeners();
    }
  }

  TurnSendSelection get selection => TurnSendSelection(
        accessModeId: _accessModeId,
        reasoningEffortId: _reasoningEffortId,
        model: _modelSelection,
      );

  bool get selectionValid {
    final capabilities = _provider?.capabilities.turnSend;
    return capabilities != null && capabilities.accepts(selection);
  }

  bool get conversationBlocksSend => _detail?.execution.blocksSend ?? true;

  bool get willQueueInput {
    final execution = _detail?.execution;
    return supportsInputQueue && execution != null &&
        execution.acceptsInput && execution.blocksSend;
  }

  bool get supportsImages => _provider?.methods.contains('turn.uploadImage') == true &&
      _session.runtimeLease?.imageGateway != null && currentConversation.resource != null;
  bool get imageTurnReady => supportsImages && _interactionAcquired &&
      !conversationBlocksSend && (!supportsInputQueue ||
          (queueReady && !_queueBusy && inputQueue!.items.isEmpty));
  double? uploadProgress;
  bool _cancelUpload = false;
  void cancelUpload() => _cancelUpload = true;

  bool canSend(String text) {
    final lease = _session.runtimeLease;
    final provider = _provider;
    final execution = _detail?.execution;
    if (execution == null || !execution.acceptsInput) return false;
    final canSubmit = supportsInputQueue
        ? queueReady && pendingQueueSubmission == null &&
            (_interactionAcquired || execution.blocksSend)
        : _interactionAcquired && !execution.blocksSend;
    return lease != null &&
        _session.ownsRuntimeLease(lease) &&
        provider != null &&
        provider.isAvailable &&
        provider.methods.contains('turn.send') &&
        provider.capabilities.turnSend != null &&
        !interactionPaused && canSubmit &&
        !_staleCapabilities &&
        !_sending &&
        !_outcomeUnknown &&
        selectionValid &&
        text.trim().isNotEmpty;
  }

  bool get composerEnabled => supportsInputQueue
      ? _detail?.execution.acceptsInput == true
      : _detail != null && _provider?.isAvailable == true &&
        _provider?.methods.contains('turn.send') == true &&
        !interactionPaused && _interactionAcquired && !_staleCapabilities &&
        !_sending && !conversationBlocksSend && !_outcomeUnknown;

  bool get canInterrupt {
    final lease = _session.runtimeLease;
    final turn = _detail?.activeTurn;
    final provider = _provider;
    return !interactionPaused && lease != null &&
        lease.supportsConversationControl &&
        _session.ownsRuntimeLease(lease) &&
        provider?.isAvailable == true &&
        provider?.methods.contains('turn.interrupt') == true &&
        turn != null &&
        !turn.status.isTerminal &&
        !_interrupting;
  }

  bool canResolveApproval(ApprovalDecision decision) {
    final lease = _session.runtimeLease;
    final approval = pendingApproval;
    final provider = _provider;
    return !interactionPaused && lease != null &&
        lease.supportsConversationControl &&
        _session.ownsRuntimeLease(lease) &&
        provider?.isAvailable == true &&
        provider?.methods.contains('approval.resolve') == true &&
        approval != null &&
        approval.approvalDecisions.contains(decision) &&
        _resolvingApprovalId == null;
  }

  Future<bool> interrupt() async {
    if (!canInterrupt) return false;
    final lease = _session.runtimeLease!;
    final binding = _binding;
    final turn = _detail!.activeTurn!;
    if (binding == null) return false;
    final epoch = _runtimeEpoch;
    _interrupting = true;
    _controlError = null;
    notifyApplicationListeners();
    try {
      final interrupted = await lease.interruptTurn(
        conversation: currentConversation,
        turn: turn,
      );
      if (!_acceptsRuntime(epoch, lease, binding)) return false;
      _detail = _detail?.withTurn(interrupted);
      notifyApplicationListeners();
      return true;
    } catch (error) {
      if (!_acceptsRuntime(epoch, lease, binding)) return false;
      _controlError = '停止任务失败：$error';
      notifyApplicationListeners();
      return false;
    } finally {
      if (_acceptsRuntime(epoch, lease, binding)) {
        _interrupting = false;
        notifyApplicationListeners();
      }
    }
  }

  Future<bool> resolveApproval(ApprovalDecision decision) async {
    if (!canResolveApproval(decision)) return false;
    final lease = _session.runtimeLease!;
    final binding = _binding;
    final approval = pendingApproval!;
    if (binding == null) return false;
    final epoch = _runtimeEpoch;
    _resolvingApprovalId = approval.id;
    _controlError = null;
    notifyApplicationListeners();
    try {
      final resolved = await lease.resolveApproval(
        approval: approval,
        decision: decision,
      );
      if (!_acceptsRuntime(epoch, lease, binding)) return false;
      _detail = _detail?.withApproval(resolved);
      notifyApplicationListeners();
      return true;
    } catch (error) {
      if (!_acceptsRuntime(epoch, lease, binding)) return false;
      _controlError = '处理审批失败：$error';
      notifyApplicationListeners();
      return false;
    } finally {
      if (_acceptsRuntime(epoch, lease, binding)) {
        _resolvingApprovalId = null;
        notifyApplicationListeners();
      }
    }
  }

  Future<bool> send(String text, {List<Uint8List> images = const []}) => _session.traceRecorder.trace(
        'ui.turn.send',
        (_) => _send(text, images),
        attributes: {
          'device.id': _session.device.deviceId,
          'conversation.id': currentConversation.id,
        },
      );

  Future<bool> _send(String text, List<Uint8List> images) async {
    if (!canSend(text) || (images.isNotEmpty && !imageTurnReady)) return false;
    if (supportsInputQueue && images.isEmpty) return _enqueueInput(text);
    final lease = _session.runtimeLease;
    final provider = _provider;
    final binding = _binding;
    if (lease == null || provider == null || binding == null) return false;
    final epoch = _runtimeEpoch;
    final attempt = PendingTurnSend(
      clientRequestId: _newClientRequestId(),
      text: text,
      selection: selection,
      capabilityRevision: provider.capabilities.revision,
      providerId: provider.id,
      conversation: currentConversation,
    );
    List<String> ids = const [];
    ConversationImageUpload? upload;
    if (images.isNotEmpty) {
      _sending = true;
      _sendError = null;
      _cancelUpload = false;
      uploadProgress = 0;
      notifyApplicationListeners();
      upload = ConversationImageUpload(lease.imageGateway!, attempt.conversation);
      bool valid() => _acceptsRuntime(epoch, lease, binding) &&
          !_cancelUpload && imageTurnReady && !interactionPaused;
      try {
        ids = await upload.upload(images, valid: valid, progress: (value) {
          uploadProgress = value;
          notifyApplicationListeners();
        });
        if (!valid()) throw StateError('图片上传已停止');
      } catch (error) {
        upload.abort();
        if (_acceptsRuntime(epoch, lease, binding)) {
          uploadProgress = null;
          _sending = false;
          _sendError = _cancelUpload ? '已取消上传' : '图片未发送，请重试。$error';
          notifyApplicationListeners();
        }
        return false;
      }
      uploadProgress = null;
    }
    _detail = _detail?.stageUserInput(
      clientRequestId: attempt.clientRequestId,
      text: attempt.text,
      createdAt: _now(),
    );
    _sending = true;
    _sendError = null;
    _pendingSend = attempt;
    final stopwatch = Stopwatch()..start();
    _session.logger.info(
      'Turn send started for device ${_session.device.deviceId} '
      'provider=${attempt.providerId} conversation=${attempt.conversation.id} '
      'requestId=${attempt.clientRequestId}',
    );
    notifyApplicationListeners();
    try {
      final receipt = await lease.sendTurn(
        imageAttachmentIds: ids,
        providerId: attempt.providerId,
        conversation: attempt.conversation,
        clientRequestId: attempt.clientRequestId,
        capabilityRevision: attempt.capabilityRevision,
        text: attempt.text,
        selection: attempt.selection,
      );
      if (!_acceptsRuntime(epoch, lease, binding)) {
        _session.logger.warning(
          'Turn send response ignored after runtime changed for device '
          '${_session.device.deviceId} provider=${attempt.providerId} '
          'conversation=${attempt.conversation.id} '
          'requestId=${attempt.clientRequestId}',
        );
        return false;
      }
      _detail = _detail?.accept(receipt);
      _accessModeId = receipt.effectiveSelection.accessModeId;
      _reasoningEffortId = receipt.effectiveSelection.reasoningEffortId;
      _modelSelection = receipt.effectiveSelection.model;
      _pendingSend = null;
      _outcomeUnknown = false;
      _sendError = null;
      _session.logger.info(
        'Turn send accepted for device ${_session.device.deviceId} '
        'provider=${attempt.providerId} conversation=${attempt.conversation.id} '
        'requestId=${attempt.clientRequestId} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      notifyApplicationListeners();
      return true;
    } catch (error, stackTrace) {
      if (!isGatewayOutcomeUnknown(error)) upload?.abort();
      final classification = error is GatewayProtocolException
          ? error.code
          : isGatewayOutcomeUnknown(error)
              ? 'outcome_unknown'
              : error.runtimeType.toString();
      _session.logger.warning(
        'Turn send failed for device ${_session.device.deviceId} '
        'provider=${attempt.providerId} conversation=${attempt.conversation.id} '
        'requestId=${attempt.clientRequestId} '
        'classification=$classification '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        error: error,
        stackTrace: stackTrace,
      );
      if (!_acceptsRuntime(epoch, lease, binding)) return false;
      if (error is GatewayProtocolException &&
          error.code == 'stale_capability_revision') {
        _detail = _detail?.rejectStagedUserInput(attempt.clientRequestId);
        _staleCapabilities = true;
        _accessModeId = null;
        _reasoningEffortId = null;
        _modelSelection = null;
        _pendingSend = null;
        _outcomeUnknown = false;
        _sendError = 'Provider 能力已更新，正在重新连接并刷新选项。';
        notifyApplicationListeners();
        unawaited(_session.connect());
      } else if (isGatewayOutcomeUnknown(error)) {
        _outcomeUnknown = true;
        _sendError = unknownTurnOutcomeMessage;
        notifyApplicationListeners();
        unawaited(reload(forceRefresh: true));
      } else {
        _detail = _detail?.rejectStagedUserInput(attempt.clientRequestId);
        _pendingSend = null;
        _outcomeUnknown = false;
        _sendError = error.toString();
        notifyApplicationListeners();
      }
      return false;
    } finally {
      if (_acceptsRuntime(epoch, lease, binding)) {
        _sending = false;
        notifyApplicationListeners();
      }
    }
  }

  void clearUnknownOutcome() {
    if (!_outcomeUnknown) return;
    _session.logger.info(
      'Unknown turn outcome acknowledged for device '
      '${_session.device.deviceId} conversation=${currentConversation.id}',
    );
    _pendingSend = null;
    _outcomeUnknown = false;
    _sendError = null;
    notifyApplicationListeners();
  }

  String _newClientRequestId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  String get composerHint {
    if (_session.runtimeLease == null) return supportsInputQueue ? '设备离线，可先编辑草稿' : '设备离线';
    if (_staleCapabilities) return 'Provider 能力已变化，正在刷新';
    if (_detail == null) return '正在加载会话';
    if (_outcomeUnknown) return '发送结果未知，请先刷新会话核对';
    if (supportsInputQueue && pendingQueueSubmission != null) return '上次入队尚未确认，可保留当前草稿';
    final execution = _detail!.execution;
    if (execution.status == ConversationStatus.unknown) return '会话状态未知，请刷新';
    if (willQueueInput) {
      return canSteerQueuedInput
          ? '输入消息加入队列，或引导当前任务' : '输入消息加入队列';
    }
    final status = execution.status;
    if (status == ConversationStatus.running) {
      return '当前任务仍在运行';
    }
    if (status == ConversationStatus.waitingApproval) {
      return '当前任务正在等待审批';
    }
    if (status == ConversationStatus.waitingUserInput) {
      return '结构化用户输入暂不支持';
    }
    if (status == ConversationStatus.archived) return '已归档会话不能继续';
    if (_provider?.methods.contains('turn.send') != true) {
      return '当前 Provider 不支持继续对话';
    }
    if (!_interactionAcquired) {
      return _interactionError == null ? '正在获取会话交互权' : '暂时无法继续对话';
    }
    if (!selectionValid) return '请先选择可用的发送选项';
    return '继续对话';
  }

  String get _queueKey => currentConversation.resource?.key ?? conversationRoutingKey(currentConversation);
  bool get supportsInputQueue => _provider?.methods.contains('conversation.inputQueue.enqueue') == true;
  ConversationInputQueue? get inputQueue => _queueProjection?.conversation == currentConversation.resource ? _queueProjection : null;
  bool get queueReady => inputQueue != null && _queueLease != null &&
      _session.ownsRuntimeLease(_queueLease!) && _session.runtimeLease?.inputQueue != null;
  bool get queueBusy => _queueBusy;
  String? get queueError => _queueError;
  String? get queueNotice => _queueNotice;
  PendingQueueSubmission? get pendingQueueSubmission => _session.pendingQueueSubmissions[_queueKey];
  bool get canQueueAction => queueReady && !_queueBusy;
  bool get canSteerQueuedInput => queueSteerDisabledReason == null;
  String? get queueSteerDisabledReason {
    if (!queueReady) return '队列尚未同步或设备已离线';
    if (_queueBusy) return '正在处理队列操作';
    if (_provider?.isAvailable != true) return '当前 Provider 尚未就绪';
    if (_provider?.methods.contains('conversation.inputQueue.steer') != true) {
      return '当前 Provider 不支持引导';
    }
    if (interactionPaused) return '请先恢复会话交互';
    if (_staleCapabilities) return '正在刷新 Provider 能力';
    final execution = _detail?.execution;
    if (execution?.activeTurn?.resource == null) return '没有可引导的活动任务';
    if (execution?.steerTarget == null) return '当前任务未运行或正在等待审批/输入';
    // Queued steering is authorized and validated by the Host against its live
    // turn. A failed idle-session acquire must not disable an existing turn.
    return null;
  }
  bool get hasSavedQueueDraft => _session.queueDraftBackups[_queueKey]?.isNotEmpty == true;
  void preserveQueueDraft(String text) {
    if (text.trim().isEmpty) { return; }
    (_session.queueDraftBackups[_queueKey] ??= []).add(ConversationDraftBackup(text, selection));
  }
  ConversationDraftBackup? takeSavedQueueDraft() {
    final drafts = _session.queueDraftBackups[_queueKey];
    return drafts == null || drafts.isEmpty ? null : drafts.removeLast();
  }
  void restoreQueueSelection(TurnSendSelection value) {
    _accessModeId = value.accessModeId; _reasoningEffortId = value.reasoningEffortId;
    _modelSelection = value.model; notifyApplicationListeners();
  }
  Future<void> refreshInputQueue() async {
    final lease = _session.runtimeLease;
    final client = lease?.inputQueue;
    if (_disposed || _queueLoading || !supportsInputQueue || lease == null || client == null) return;
    _queueTimer ??= Timer.periodic(const Duration(seconds: 3), (_) => unawaited(refreshInputQueue()));
    final conversation = currentConversation;
    final epoch = _runtimeEpoch;
    _queueLoading = true;
    try {
      final snapshot = await client.getInputQueue(conversation);
      if (_disposed || epoch != _runtimeEpoch || !_session.ownsRuntimeLease(lease) ||
          currentConversation.resource != conversation.resource) { return; }
      if (_queueLease?.sameRuntime(lease) == true && inputQueue != null && snapshot.revision < inputQueue!.revision) { return; }
      final changed = !queueReady || inputQueue?.revision != snapshot.revision || _queueError != null;
      _queueProjection = snapshot; _queueLease = lease;
      if (_queueError?.startsWith('刷新待发队列失败') == true) _queueError = null;
      if (changed) notifyApplicationListeners();
    } catch (error) {
      if (!_disposed && epoch == _runtimeEpoch && _session.ownsRuntimeLease(lease)) {
        _queueError = '刷新待发队列失败：$error'; _queueLease = null;
        notifyApplicationListeners();
      }
    } finally { _queueLoading = false; }
  }
  Future<bool> _enqueueInput(String text) async {
    final attempt = PendingQueueSubmission(requestId: _newClientRequestId(), text: text,
      selection: selection, capabilityRevision: _provider!.capabilities.revision);
    _session.pendingQueueSubmissions[_queueKey] = attempt;
    return retryQueueSubmission();
  }
  Future<bool> retryQueueSubmission() async {
    final attempt = pendingQueueSubmission;
    final session = _session;
    final lease = session.runtimeLease;
    final client = lease?.inputQueue;
    if (attempt == null || lease == null || client == null || _sending) return false;
    final key = _queueKey; final conversation = currentConversation; final epoch = _runtimeEpoch;
    _sending = true; _sendError = null; notifyApplicationListeners();
    try {
      await client.enqueueInput(conversation, attempt);
      if (identical(session.pendingQueueSubmissions[key], attempt)) session.pendingQueueSubmissions.remove(key);
      if (_disposed || !identical(session, _session) || epoch != _runtimeEpoch || !session.ownsRuntimeLease(lease)) return false;
      _sendError = null; _queueError = null; _queueNotice = null;
      await refreshInputQueue(); return true;
    } catch (error) {
      if (error is GatewayProtocolException && !isGatewayOutcomeUnknown(error)) {
        if (identical(session.pendingQueueSubmissions[key], attempt)) session.pendingQueueSubmissions.remove(key);
      }
      if (!_disposed && identical(session, _session) && key == _queueKey) {
        _sendError = session.pendingQueueSubmissions.containsKey(key)
            ? '入队结果尚未确认。请核对原请求，避免重复添加。' : error.toString();
      }
      return false;
    } finally {
      if (!_disposed && identical(session, _session) && key == _queueKey) {
        _sending = false; notifyApplicationListeners();
      }
    }
  }
  Future<T?> _queueAction<T>(Future<T> Function(ConversationInputQueueGatewayClient client) action) async {
    final lease = _session.runtimeLease; final client = lease?.inputQueue;
    if (!canQueueAction || lease == null || client == null) return null;
    final key = _queueKey; final epoch = _runtimeEpoch;
    _queueBusy = true; _queueError = null; _queueNotice = null; notifyApplicationListeners();
    try {
      final result = await action(client);
      if (_disposed || epoch != _runtimeEpoch || !_session.ownsRuntimeLease(lease) || key != _queueKey) return null;
      return result;
    } catch (error) {
      if (!_disposed && epoch == _runtimeEpoch) _queueError = '队列操作未完成：$error';
      return null;
    } finally {
      _queueBusy = false;
      if (!_disposed) { await refreshInputQueue(); notifyApplicationListeners(); }
    }
  }
  Future<ConversationQueuedInput?> withdrawQueuedInput(ConversationQueuedInput item, {required bool edit}) {
    final conversation = currentConversation; final revision = inputQueue?.revision ?? 0;
    return _queueAction((client) => client.withdrawInput(conversation, itemId: item.id,
      requestId: _newClientRequestId(), expectedRevision: revision, edit: edit));
  }
  Future<void> acknowledgeQueuedEdit(ConversationQueuedInput item) async {
    final conversation = currentConversation;
    await _queueAction((client) => client.acknowledgeInputEdit(conversation, itemId: item.id));
  }
  Future<void> steerQueuedInput(ConversationQueuedInput item) async {
    if (!canSteerQueuedInput) return;
    final conversation = currentConversation; final turn = _detail!.execution.steerTarget!;
    final revision = inputQueue!.revision; final capability = _provider!.capabilities.revision;
    final result = await _queueAction((client) => client.steerInput(conversation,
      itemId: item.id, requestId: _newClientRequestId(), expectedRevision: revision,
      turn: turn, capabilityRevision: capability));
    if (result?.state == 'accepted') {
      _queueNotice = '引导已受理，等待消息同步；使用当前任务的模型与权限。';
      notifyApplicationListeners();
    }
  }
  Future<void> resumeInputQueue() async {
    final conversation = currentConversation; final revision = inputQueue?.revision ?? 0;
    await _queueAction((client) => client.resumeInputQueue(conversation, expectedRevision: revision));
  }

  @override
  void dispose() {
    _disposed = true;
    _queueTimer?.cancel();
    _runtimeEpoch++;
    _interactionRetryTimer?.cancel();
    _session.removeListener(_sessionChanged);
    _releaseSource();
    super.dispose();
  }
}

class PendingTurnSend {
  const PendingTurnSend({
    required this.clientRequestId,
    required this.text,
    required this.selection,
    required this.capabilityRevision,
    required this.providerId,
    required this.conversation,
  });

  final String clientRequestId;
  final String text;
  final TurnSendSelection selection;
  final String capabilityRevision;
  final String providerId;
  final ConversationSummary conversation;
}

class _CapabilityBinding {
  const _CapabilityBinding({
    required this.generation,
    required this.lease,
    required this.providerId,
    required this.revision,
    required this.capabilitiesLoaded,
    required this.providerGeneration,
    required this.available,
  });

  factory _CapabilityBinding.from(
    DeviceSessionRuntimeLease lease,
    GatewayProvider provider,
  ) =>
      _CapabilityBinding(
        generation: lease.generation,
        lease: lease,
        providerId: provider.id,
        revision: provider.capabilities.revision,
        capabilitiesLoaded: provider.capabilitiesLoaded,
        providerGeneration: provider.generation,
        available: provider.isAvailable,
      );

  final int generation;
  final DeviceSessionRuntimeLease lease;
  final String providerId;
  final String revision;
  final bool capabilitiesLoaded;
  final int? providerGeneration;
  final bool available;

  @override
  bool operator ==(Object other) =>
      other is _CapabilityBinding &&
      other.generation == generation &&
      lease.sameRuntime(other.lease) &&
      other.providerId == providerId &&
      other.revision == revision &&
      other.capabilitiesLoaded == capabilitiesLoaded &&
      other.providerGeneration == providerGeneration &&
      other.available == available;

  @override
  int get hashCode => Object.hash(
        generation,
        lease.runtimeIdentityHash,
        providerId,
        revision,
        capabilitiesLoaded,
        providerGeneration,
        available,
      );
}
