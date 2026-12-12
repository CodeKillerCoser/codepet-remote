import 'dart:async';

import '../conversations/conversation_message_cache.dart';
import '../ports/conversation_input_queue_gateway.dart';
import '../../core/domain/conversation_input_queue.dart';
import '../conversations/recent_conversation_controller.dart';

import '../../core/domain/connection_traffic.dart';
import '../../core/domain/models.dart';
import '../errors/application_failures.dart';
import '../ports/application_log.dart';
import '../ports/trace_recorder.dart';
import '../ports/gateway_client.dart';
import '../ports/terminal_gateway.dart';
import '../ports/workspace_files.dart';
import '../terminal/terminal_session_controller.dart';
import '../support/application_notifier.dart';
import '../sync/gateway_event_window.dart';
import '../../core/domain/paired_device.dart';

part 'device_session_runtime_lease.dart';
part 'device_session_provider_loading.dart';
part 'device_session_projection.dart';
part 'provider_data_state.dart';
part 'device_session_pagination.dart';

enum DeviceConnectionState { offline, connecting, online, failed }

class DeviceSession extends ApplicationNotifier {
  // UI projections/drafts only; the Host owns the durable queue.
  final Map<String, PendingQueueSubmission> pendingQueueSubmissions = {};
  final Map<String, List<ConversationDraftBackup>> queueDraftBackups = {};
  final Map<String, int> inputQueueRevisions = {};
  DeviceSession({
    required this.device,
    required this.clientFactory,
    this.autoReconnect = true,
    this.providerLoadTimeout = const Duration(seconds: 10),
    this.onLiveEvent,
    this.onConversationSnapshot,
    this.reconnectDelays = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 30),
    ],
    Stream<void>? reconnectSignals,
    this.logger = const NoopApplicationLog(),
    this.traceRecorder = const NoopTraceRecorder(),
  }) : assert(reconnectDelays.isNotEmpty) {
    _reconnectSignalSubscription = reconnectSignals?.listen(
      (_) => _handleReconnectSignal(),
    );
  }

  // Keep an explicit release paused across navigation and reconnects. Only a user
  // resume clears it; otherwise an automatic acquisition would undo the release.
  final Set<String> _pausedInteractionProviders = {};
  final Set<String> _releasingInteractionProviders = {};
  final Map<String, int> _interactionRevisions = {};

  bool interactionPaused(String providerId) =>
      _pausedInteractionProviders.contains(providerId);
  bool interactionReleasing(String providerId) =>
      _releasingInteractionProviders.contains(providerId);
  int interactionRevision(String providerId) =>
      _interactionRevisions[providerId] ?? 0;

  Future<void> releaseConversation(ConversationSummary conversation) async {
    final lease = runtimeLease;
    final provider = providerForConversation(conversation);
    if (lease == null ||
        !lease.supportsConversationRelease ||
        provider == null ||
        !provider.methods.contains('conversation.releaseInteraction')) {
      throw StateError('当前 Provider 不支持立即释放');
    }
    final id = provider.id;
    if (!_releasingInteractionProviders.add(id)) return;
    pauseProviderInteraction(id);
    try {
      await lease.releaseConversation(conversation);
    } finally {
      // On a timeout the kill may have succeeded. Stay paused until an explicit
      // resume, rather than blindly reacquiring and restarting the harness.
      _releasingInteractionProviders.remove(id);
      _notifyListenersImmediately();
    }
  }

  void pauseProviderInteraction(String providerId) {
    _pausedInteractionProviders.add(providerId);
    _interactionRevisions[providerId] = interactionRevision(providerId) + 1;
    _notifyListenersImmediately();
  }

  bool resumeProviderInteraction(String providerId) {
    if (interactionReleasing(providerId)) return false;
    _pausedInteractionProviders.remove(providerId);
    _interactionRevisions[providerId] = interactionRevision(providerId) + 1;
    _notifyListenersImmediately();
    return true;
  }

  final Map<String, TerminalSessionController> _terminals = {};

  TerminalSessionController terminalForConversation(ConversationSummary conversation) =>
      _terminals.putIfAbsent(conversationRoutingKey(conversation), () => TerminalSessionController(
        gateway: () => runtimeLease?.terminalGateway,
        cwd: conversation.workspaceRoot,
      ));

  final messageCache = ConversationMessageCache();
  final Map<String, RecentConversationController> _recentControllers = {};

  RecentConversationController? get selectedProviderRecent =>
      _recentControllers[selectedProviderId];

  RecentConversationController? recentControllerFor(String providerId) =>
      _recentControllers[providerId];

  String? get selectedProviderId => selectedProvider?.id ?? _selectedProviderId;

  void _ensureRecent(GatewayProvider provider) {
    final client = _client;
    if (client == null) return;
    final controller = _recentControllers.putIfAbsent(provider.id, () {
      final value = RecentConversationController(providerId: provider.id);
      value.addListener(_notifyListenersImmediately);
      return value;
    });
    controller.attach(client, provider);
  }

  static const int conversationPageSize = 20;
  static const int _maxReconnectAttempts = 5;

  PairedDevice device;
  final GatewayClient Function() clientFactory;
  final bool autoReconnect;
  final Duration providerLoadTimeout;
  final List<Duration> reconnectDelays;
  final ApplicationLog logger;
  final TraceRecorder traceRecorder;
  final void Function(GatewayEvent event)? onLiveEvent;
  final void Function(List<ConversationSummary> conversations)?
  onConversationSnapshot;
  int historyRevision = 0;
  GatewayClient? _client;
  ConnectionTraffic? get connectionTraffic {
    final client = _client;
    if (connectionState != DeviceConnectionState.online) return null;
    return client is ConnectionMetricsGatewayClient
        ? (client as ConnectionMetricsGatewayClient).connectionTraffic
        : null;
  }

  GatewayEventWindow? _eventWindow;
  Timer? _reconnectTimer;
  StreamSubscription<void>? _reconnectSignalSubscription;
  final Map<_ConversationListScope, String?> _conversationCursors = {};
  final Map<RoutedResourceId, Set<String>> _projectConversationKeys = {};
  final Set<_ConversationListScope> _loadedConversationScopes = {};
  final Map<_ConversationListScope, Object> _conversationPageLoads = {};
  final Map<String, Object> _projectPageLoads = {};
  final Map<String, String> _conversationErrors = {};
  final Map<_ConversationListScope, String> _scopeConversationErrors = {};
  final Map<String, String> _projectErrors = {};
  final Map<String, String?> _projectCursors = {};
  final Map<String, Object> _projectRefreshes = {};
  final Map<_ConversationListScope, Object> _initialConversationLoads = {};
  final Map<String, int> _providerEpochs = {};
  final Map<(String, ProviderDataKind), ProviderDataState> _providerData = {};
  final Set<(int, String, int, String)> _providerDescriptionLoads = {};
  final Set<String> _pendingProjectRefreshes = {};
  final Map<String, Object> _conversationRefreshes = {};
  final Map<String, Map<String, TurnTask>> _pendingConversationRefreshTurns =
      {};
  final Map<String, String> _livePreviewByContent = {};
  final Map<String, DateTime> _backgroundWarningTimes = {};
  final Map<String, int> _suppressedBackgroundWarnings = {};
  int _projectRequestSequence = 0;
  int _runtimeGeneration = 0;
  int _reconnectAttempt = 0;
  bool _hasStartedConnection = false;
  bool _isReconnectAttempt = false;
  bool _reconnectEnabled = false;
  bool _retryableFailure = false;
  bool _disposed = false;
  Timer? _conversationNotificationTimer;
  String? _selectedProviderId;
  DeviceConnectionState connectionState = DeviceConnectionState.offline;
  GatewayHandshake? handshake;
  String? error;
  List<ConversationSummary> conversations = const [];
  List<GatewayProject> projects = const [];

  bool get isReconnecting =>
      connectionState == DeviceConnectionState.connecting &&
      _isReconnectAttempt;
  DeviceDescriptor? get deviceDescriptor =>
      handshake?.deviceDescriptor ?? device.descriptor;
  String get displayDeviceName => device.effectiveName;
  String get displaySystemLabel {
    final descriptor = deviceDescriptor;
    if (descriptor == null) return '系统未知';
    return '${descriptor.operatingSystem} ${descriptor.systemVersion}';
  }

  DeviceSessionRuntimeLease? get runtimeLease {
    final currentClient = _client;
    if (connectionState != DeviceConnectionState.online ||
        currentClient == null) {
      return null;
    }
    return DeviceSessionRuntimeLease._(
      generation: _runtimeGeneration,
      client: currentClient,
    );
  }

  bool ownsRuntimeLease(DeviceSessionRuntimeLease lease) =>
      connectionState == DeviceConnectionState.online &&
      _ownsRuntime(lease.generation, lease._client);

  Future<ConversationReadState> markConversationRead(
    ConversationSummary conversation,
  ) async {
    final client = _client;
    if (client == null || client is! ConversationReadGatewayClient) {
      return conversation.readState;
    }
    final readClient = client as ConversationReadGatewayClient;
    final generation = _runtimeGeneration;
    final state = await readClient.markConversationRead(conversation);
    if (_ownsRuntime(generation, client)) {
      _setConversationReadState(conversation, state);
      _notifyListenersImmediately();
    }
    return state;
  }

  List<GatewayProvider> get conversationListProviders =>
      handshake?.providers
          .where((provider) => provider.methods.contains('conversation.list'))
          .toList(growable: false) ??
      const [];
  List<GatewayProvider> get conversationSearchProviders =>
      handshake?.providers
          .where((provider) => provider.methods.contains('conversation.search'))
          .toList(growable: false) ??
      const [];
  List<GatewayProvider> get projectListProviders =>
      handshake?.providers
          .where((provider) => provider.methods.contains('project.list'))
          .toList(growable: false) ??
      const [];
  GatewayProvider? get selectedProvider {
    final providers = handshake?.providers ?? const <GatewayProvider>[];
    if (providers.isEmpty) return null;
    final selectedId = _selectedProviderId;
    if (selectedId != null) {
      for (final provider in providers) {
        if (provider.id == selectedId) return provider;
      }
    }
    return providers.first;
  }

  List<ConversationSummary> get selectedProviderConversations {
    final provider = selectedProvider;
    if (provider == null) return conversations;
    return conversations
        .where(
          (conversation) =>
              conversationBelongsToProvider(conversation, provider),
        )
        .toList(growable: false);
  }

  bool get selectedProviderSupportsProjects =>
      selectedProvider?.methods.contains('project.list') == true;
  List<GatewayProject> get selectedProviderProjects {
    final providerId = selectedProvider?.id;
    if (providerId == null) return const [];
    return projects
        .where((project) => project.resource.providerId == providerId)
        .toList(growable: false);
  }

  List<ConversationSummary> get selectedProviderRecentConversations =>
      selectedProviderRecent?.conversations ?? const [];

  List<ConversationSummary> get selectedProviderStandaloneConversations {
    final grouped = {
      for (final entry in _projectConversationKeys.entries)
        if (entry.key.providerId == selectedProviderId) ...entry.value,
    };
    return selectedProviderConversations
        .where((conversation) =>
            conversation.project == null &&
            !grouped.contains(conversationRoutingKey(conversation)))
        .toList(growable: false);
  }

  List<ConversationSummary> conversationsForProject(GatewayProject project) {
    final keys = _projectConversationKeys[project.resource];
    if (keys == null || keys.isEmpty) return const [];
    final rows = {
      for (final conversation in selectedProviderConversations)
        conversationRoutingKey(conversation): conversation,
    };
    return [for (final key in keys) ?rows[key]];
  }
  bool hasLoadedProjectConversations(GatewayProject project) =>
      _loadedConversationScopes.contains(
        _ConversationListScope.project(project.resource),
      );
  bool isLoadingProjectConversations(GatewayProject project) =>
      _conversationPageLoads.containsKey(
        _ConversationListScope.project(project.resource),
      );
  String? projectConversationError(GatewayProject project) =>
      _scopeConversationErrors[_ConversationListScope.project(
        project.resource,
      )];
  bool hasFailedProjectConversations(GatewayProject project) =>
      projectConversationError(project) != null;
  String? projectConversationCountLabel(GatewayProject project) {
    if (!hasLoadedProjectConversations(project)) return null;
    final count = conversationsForProject(project).length;
    return '$count${canLoadMoreProjectConversations(project) ? '+' : ''}';
  }

  bool get canLoadMoreSelectedProviderConversations {
    final provider = selectedProvider;
    if (provider == null) return false;
    final scope = _standaloneScope(provider);
    return connectionState == DeviceConnectionState.online &&
        _conversationCursors[scope] != null;
  }

  String get selectedProviderConversationCountLabel {
    final recent = selectedProviderRecent;
    if (recent == null || !recent.supported) return '—';
    if (recent.refreshing) return '…';
    if (!recent.loaded) return '—';
    return '${recent.conversations.length}${recent.canLoadMore ? '+' : ''}';
  }

  bool get canLoadMoreSelectedProviderProjects {
    final provider = selectedProvider;
    return provider != null &&
        connectionState == DeviceConnectionState.online &&
        _projectCursors[provider.id] != null;
  }

  bool get isLoadingMoreProjects =>
      _projectPageLoads.containsKey(selectedProviderId);
  String? get loadMoreProjectsError => _projectErrors[selectedProviderId];

  ProviderDataState providerData(String providerId, ProviderDataKind kind) =>
      _providerData[(providerId, kind)] ?? const ProviderDataState();

  Future<void> retryProviderData(String providerId, ProviderDataKind kind) =>
      _retryProviderData(providerId, kind);

  void selectProvider(GatewayProvider provider) {
    final providers = handshake?.providers ?? const <GatewayProvider>[];
    if (!providers.any((item) => item.id == provider.id)) return;
    if (_selectedProviderId == provider.id) return;
    _selectedProviderId = provider.id;
    _ensureSelectedProviderLists();
    _notifyListenersImmediately();
  }

  GatewayProvider? providerForConversation(ConversationSummary conversation) {
    final providerId = conversation.resource?.providerId;
    if (providerId == null) return null;
    final providers = handshake?.providers ?? const <GatewayProvider>[];
    for (final provider in providers) {
      if (provider.id == providerId) {
        return provider;
      }
    }
    return null;
  }

  GatewayProvider? _providerForId(String providerId) {
    for (final provider in handshake?.providers ?? const <GatewayProvider>[]) {
      if (provider.id == providerId) return provider;
    }
    return null;
  }

  _ConversationListScope _standaloneScope(GatewayProvider provider) =>
      provider.methods.contains('project.list')
      ? _ConversationListScope.standalone(provider.id)
      : _ConversationListScope.all(provider.id);
  _ConversationListScope _standaloneScopeForProvider(String providerId) {
    final provider = _providerForId(providerId);
    return provider == null
        ? _ConversationListScope.standalone(providerId)
        : _standaloneScope(provider);
  }

  bool conversationBelongsToProvider(
    ConversationSummary conversation,
    GatewayProvider provider,
  ) {
    final routedProvider = providerForConversation(conversation);
    return routedProvider?.id == provider.id ||
        routedProvider == null && conversation.providerId == provider.id;
  }

  bool get canLoadMoreConversations =>
      connectionState == DeviceConnectionState.online &&
      _conversationCursors.values.any((cursor) => cursor != null);
  String get conversationCountLabel =>
      '${conversations.length}${canLoadMoreConversations ? '+' : ''}';
  bool get isLoadingMoreConversations => _conversationPageLoads.keys.any(
    (scope) => scope.providerId == selectedProviderId,
  );
  String? get loadMoreError => _conversationErrors[selectedProviderId];

  Future<void> connect() {
    logger.info('Connection requested for device ${device.deviceId}');
    _reconnectEnabled = autoReconnect;
    _retryableFailure = false;
    _cancelReconnect(resetAttempt: true);
    final current = _client;
    if (current is ManagedConnectionGatewayClient &&
        (current as ManagedConnectionGatewayClient).managesConnection) {
      (current as ManagedConnectionGatewayClient).reconcileConnection();
      return Future<void>.value();
    }
    return _connect();
  }

  StreamSubscription<List<GatewayProvider>>? _providerStatusSubscription;
  StreamSubscription<bool>? _availabilitySubscription;

  Future<void> _connect() async {
    if (connectionState == DeviceConnectionState.connecting) return;
    _isReconnectAttempt = _hasStartedConnection;
    _hasStartedConnection = true;
    logger.info(
      'Starting connection attempt for device ${device.deviceId} '
      '(attempt ${_reconnectAttempt + 1})',
    );
    final stopwatch = Stopwatch()..start();
    final oldAvailabilitySubscription = _availabilitySubscription;
    _availabilitySubscription = null;
    final oldProviderSubscription = _providerStatusSubscription;
    _providerStatusSubscription = null;
    final oldWindow = _eventWindow;
    final oldClient = _client;
    final generation = ++_runtimeGeneration;
    _eventWindow = null;
    _client = null;
    messageCache.clear();
    handshake = null;
    _resetConversationPagination();
    connectionState = DeviceConnectionState.connecting;
    error = null;
    _notifyListenersImmediately();
    await oldAvailabilitySubscription?.cancel();
    await oldProviderSubscription?.cancel();
    try {
      await oldWindow?.close();
    } catch (_) {}
    try {
      await oldClient?.close();
    } catch (_) {}
    if (generation != _runtimeGeneration) return;
    try {
      final client = clientFactory();
      _client = client;
      final window = client.openEventWindow();
      _eventWindow = window;
      final connectedHandshake = await client.connect();
      if (!_ownsRuntime(generation, client)) return;
      // Handshake establishes the device session. Provider discovery and data
      // loading are independent work and cannot fail or delay this connection.
      handshake = connectedHandshake;
      if (client is ProviderSnapshotGatewayClient) {
        _providerStatusSubscription = (client as ProviderSnapshotGatewayClient)
            .providerSnapshots
            .listen((snapshot) {
              if (!_ownsRuntime(generation, client)) return;
              final current = handshake;
              if (current == null) return;
              final ids = snapshot.map((p) => p.id).toSet();
              for (final removed in current.providers.where(
                (p) => !ids.contains(p.id),
              )) {
                _removeProvider(removed.id);
              }
              for (final provider in snapshot) {
                _applyProviderUpdate(provider);
              }
              if (!ids.contains(_selectedProviderId)) {
                _selectedProviderId = snapshot.isEmpty
                    ? null
                    : snapshot.first.id;
              }
              _ensureSelectedProviderLists();
              _notifyListenersImmediately();
            });
      }

      if (!handshake!.providers.any(
        (provider) => provider.id == _selectedProviderId,
      )) {
        _selectedProviderId = handshake!.providers.isEmpty
            ? null
            : handshake!.providers.first.id;
      }
      device = device.withDescriptor(connectedHandshake.deviceDescriptor);
      window.install(
        baselineCursor: connectedHandshake.eventCursor,
        snapshotCursor: connectedHandshake.eventCursor,
        onEvent: (incoming) {
          if (_ownsRuntime(generation, client)) {
            final observed = incoming is ObservedGatewayEvent ? incoming : null;
            traceRecorder.runWithContext(
              observed?.traceContext,
              () => _applyEvent(observed?.event ?? incoming),
            );
          }
        },
        onError: (Object value, StackTrace _) {
          unawaited(
            _failRuntime(
              '事件流异常：$value',
              cause: value,
              generation: generation,
              client: client,
            ),
          );
        },
      );
      connectionState = DeviceConnectionState.online;
      if (client is ManagedConnectionGatewayClient &&
          (client as ManagedConnectionGatewayClient).managesConnection) {
        _availabilitySubscription = (client as ManagedConnectionGatewayClient)
            .connectionAvailability
            .listen((available) {
              if (!_ownsRuntime(generation, client)) return;
              connectionState = available
                  ? DeviceConnectionState.online
                  : DeviceConnectionState.connecting;
              _isReconnectAttempt = !available;
              _notifyListenersImmediately();
            });
      }
      // Launch each description separately: an unavailable/hung Provider does
      // not keep other descriptions or the selected business data waiting.
      for (final provider in handshake!.providers) {
        if (provider.isAvailable && !provider.capabilitiesLoaded) {
          unawaited(
            _refreshProviderDescription(
              providerId: provider.id,
              revision: provider.capabilities.revision,
              generation: generation,
              client: client,
            ),
          );
        }
      }
      _ensureSelectedProviderLists();
      _retryableFailure = false;
      _reconnectAttempt = 0;
      logger.info(
        'Device ${device.deviceId} is online with ${handshake!.providers.length} '
        'provider(s), ${projects.length} project(s), and '
        '${conversations.length} conversation(s); '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      _notifyListenersImmediately();
    } catch (value, stackTrace) {
      if (generation != _runtimeGeneration) return;
      final connectionError = value.toString();
      final window = _eventWindow;
      final client = _client;
      final failureGeneration = ++_runtimeGeneration;
      _eventWindow = null;
      _client = null;
      messageCache.clear();
      handshake = null;
      _resetConversationPagination();
      error = connectionError;
      _retryableFailure = isRetryableGatewayFailure(value);
      connectionState = DeviceConnectionState.failed;
      logger.warning(
        'Connection failed for device ${device.deviceId}; '
        'retryable=$_retryableFailure '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
        error: value,
        stackTrace: stackTrace,
      );
      _notifyListenersImmediately();
      try {
        await window?.close();
      } catch (_) {}
      try {
        await client?.close();
      } catch (_) {}
      if (_retryableFailure) {
        _scheduleReconnect(failureGeneration);
      }
    }
  }

  void _scheduleReconnect(int generation) {
    if (!_canReconnect(generation) || _reconnectTimer != null) return;
    final delayIndex = _reconnectAttempt.clamp(0, reconnectDelays.length - 1);
    final delay = reconnectDelays[delayIndex];
    logger.info(
      'Reconnect scheduled for device ${device.deviceId} in '
      '${delay.inMilliseconds}ms (attempt ${_reconnectAttempt + 1})',
    );
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      _reconnect(generation);
    });
  }

  bool _canReconnect(int generation) =>
      generation == _runtimeGeneration &&
      connectionState == DeviceConnectionState.failed &&
      _reconnectEnabled &&
      _retryableFailure &&
      _reconnectAttempt < _maxReconnectAttempts &&
      !_disposed;

  void _reconnect(int generation) {
    if (!_canReconnect(generation)) return;
    _cancelReconnect();
    _reconnectAttempt++;
    unawaited(_connect());
  }

  void reconcileConnection({bool? optimize}) {
    if (_disposed || !_reconnectEnabled) return;
    final client = _client;
    if (client is ManagedConnectionGatewayClient &&
        (client as ManagedConnectionGatewayClient).managesConnection) {
      (client as ManagedConnectionGatewayClient).reconcileConnection(
        optimize: optimize,
      );
      return;
    }
    // Compatibility for injected/legacy clients without a transport owner.
    if (_canReconnect(_runtimeGeneration)) _reconnect(_runtimeGeneration);
  }

  void _handleReconnectSignal() {
    reconcileConnection();
    if (!_canReconnect(_runtimeGeneration)) return;
    logger.info(
      'Discovery signal triggered immediate reconnect for device ${device.deviceId}',
    );
    _reconnect(_runtimeGeneration);
  }

  void _cancelReconnect({bool resetAttempt = false}) {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    if (resetAttempt) _reconnectAttempt = 0;
  }

  Future<void> loadMoreConversations({String? providerId}) =>
      _loadConversationPages(providerId: providerId);

  Future<void> loadMoreSelectedProviderConversations() =>
      loadMoreConversations(providerId: selectedProvider?.id);

  Future<void> ensureProjectConversations(GatewayProject project) async {
    final scope = _ConversationListScope.project(project.resource);
    if (_loadedConversationScopes.contains(scope) ||
        _conversationPageLoads.containsKey(scope)) {
      return;
    }
    await _loadProjectConversationPage(scope, cursor: null);
  }

  bool canLoadMoreProjectConversations(GatewayProject project) =>
      connectionState == DeviceConnectionState.online &&
      _conversationCursors[_ConversationListScope.project(project.resource)] !=
          null;

  Future<void> loadMoreProjectConversations(GatewayProject project) async {
    final scope = _ConversationListScope.project(project.resource);
    final cursor = _conversationCursors[scope];
    if (cursor == null) return;
    await _loadProjectConversationPage(scope, cursor: cursor);
  }

  Future<void> _loadProjectConversationPage(
    _ConversationListScope scope, {
    required String? cursor,
  }) => _loadConversationPage(scope, cursor);

  Future<void> loadMoreSelectedProviderProjects() => _loadProjectPage();

  Future<ConversationSummary> createConversation({
    required GatewayProvider provider,
    String? title,
    String? workspaceRoot,
    String? permissionLevel,
    String? model,
    String? reasoningEffort,
    String? workspaceMode,
    GatewayProject? project,
  }) async {
    final lease = runtimeLease;
    if (lease == null ||
        !provider.isAvailable ||
        !provider.methods.contains('conversation.create')) {
      throw StateError('当前 Provider 不支持新建会话');
    }
    final createCapabilities = provider.capabilities.conversationCreate;
    final capabilities =
        createCapabilities?.selection ?? provider.capabilities.turnSend;
    final accessMode = capabilities?.accessMode;
    final effectivePermissionLevel =
        permissionLevel ??
        accessMode?.defaultId ??
        (accessMode?.availableOptions.isNotEmpty == true
            ? accessMode!.availableOptions.first.id
            : PermissionLevel.providerDefault);
    final reasoning = capabilities?.reasoningEffort;
    final effectiveReasoningEffort =
        reasoningEffort ??
        reasoning?.defaultId ??
        (reasoning?.availableOptions.isNotEmpty == true
            ? reasoning!.availableOptions.first.id
            : null);
    final modelCatalog = capabilities?.modelCatalog;
    final modelSelection =
        modelCatalog?.defaultSelection ??
        (modelCatalog?.availableSelections.isNotEmpty == true
            ? modelCatalog!.availableSelections.first
            : null);
    final effectiveModel = model ?? modelCatalog?.modelFor(modelSelection)?.id;
    final workspaceModes = createCapabilities?.workspaceMode;
    final effectiveWorkspaceMode =
        workspaceMode ??
        workspaceModes?.defaultId ??
        (workspaceModes?.availableOptions.isNotEmpty == true
            ? workspaceModes!.availableOptions.first.id
            : null);
    final requestedWorkspaceRoot = workspaceRoot?.trim();
    // Project ownership and the execution directory are separate request fields.
    final effectiveWorkspaceRoot = requestedWorkspaceRoot?.isNotEmpty == true
        ? requestedWorkspaceRoot
        : project?.roots
              .map((root) => root.path.trim())
              .where((path) => path.isNotEmpty)
              .firstOrNull;
    logger.info(
      'Conversation create started for device ${device.deviceId} '
      'provider=${provider.id} projectAttached=${project != null}',
    );
    final stopwatch = Stopwatch()..start();
    try {
      final conversation = await lease._client.createConversation(
        providerId: provider.id,
        title: title?.trim().isEmpty == true ? null : title?.trim(),
        permissionLevel: effectivePermissionLevel,
        model: effectiveModel,
        reasoningEffort: effectiveReasoningEffort,
        workspaceRoot: effectiveWorkspaceRoot,
        workspaceMode: effectiveWorkspaceMode,
        project: project?.resource,
      );
      if (!ownsRuntimeLease(lease)) {
        throw StateError('连接已变化，请重新新建会话');
      }
      _upsertEventConversation(conversation, allowInsert: true);
      if (project != null) {
        _projectConversationKeys[project.resource] = {
          conversationRoutingKey(conversation),
          ...?_projectConversationKeys[project.resource],
        };
      }
      _notifyListenersImmediately();
      logger.info(
        'Conversation create succeeded for device ${device.deviceId} '
        'provider=${provider.id} conversation=${conversation.id} '
        'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return conversation;
    } catch (error, stackTrace) {
      logger.warning(
        'Conversation create failed for device ${device.deviceId} '
        'provider=${provider.id} elapsedMs=${stopwatch.elapsedMilliseconds}',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  bool canRenameConversation(ConversationSummary conversation) {
    final gatewayClient = _client;
    final provider = providerForConversation(conversation) ??
        _providerForId(conversation.providerId);
    return connectionState == DeviceConnectionState.online &&
        gatewayClient is ConversationManagementGatewayClient &&
        provider?.isAvailable == true &&
        (provider!.methods.contains('conversation.rename') ||
            provider.methods.contains('conversation.update'));
  }

  bool canDeleteConversation(ConversationSummary conversation) {
    final gatewayClient = _client;
    final provider = providerForConversation(conversation) ??
        _providerForId(conversation.providerId);
    return connectionState == DeviceConnectionState.online &&
        gatewayClient is ConversationManagementGatewayClient &&
        provider?.isAvailable == true &&
        provider!.methods.contains('conversation.delete');
  }

  Future<ConversationSummary> renameConversation({
    required ConversationSummary conversation,
    required String title,
  }) async {
    final gatewayClient = _client;
    final trimmedTitle = title.trim();
    if (!canRenameConversation(conversation) || gatewayClient == null) {
      throw StateError('当前 Host / Provider 暂不支持重命名会话');
    }
    if (trimmedTitle.isEmpty) {
      throw ArgumentError.value(title, 'title', '会话名称不能为空');
    }
    final client = gatewayClient as ConversationManagementGatewayClient;
    final generation = _runtimeGeneration;
    logger.info(
      'Conversation rename started for device ${device.deviceId} '
      'conversation=${conversation.id}',
    );
    try {
      final updated = await client.renameConversation(
        conversation: conversation,
        title: trimmedTitle,
      );
      if (!_ownsRuntime(generation, gatewayClient)) {
        throw StateError('连接已变化，请重新重命名会话');
      }
      _upsertEventConversation(updated, allowInsert: false);
      final providerId = updated.resource?.providerId ?? updated.providerId;
      _recentControllers[providerId]?.applyConversationSummary(updated);
      messageCache.updateSummary(updated);
      _notifyListenersImmediately();
      logger.info(
        'Conversation rename succeeded for device ${device.deviceId} '
        'conversation=${conversation.id}',
      );
      return updated;
    } catch (error, stackTrace) {
      logger.warning(
        'Conversation rename failed for device ${device.deviceId} '
        'conversation=${conversation.id}',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> deleteConversation(ConversationSummary conversation) async {
    final gatewayClient = _client;
    if (!canDeleteConversation(conversation) || gatewayClient == null) {
      throw StateError('当前 Host / Provider 暂不支持删除会话');
    }
    final client = gatewayClient as ConversationManagementGatewayClient;
    final generation = _runtimeGeneration;
    logger.info(
      'Conversation delete started for device ${device.deviceId} '
      'conversation=${conversation.id}',
    );
    try {
      await client.deleteConversation(conversation);
      if (!_ownsRuntime(generation, gatewayClient)) {
        throw StateError('连接已变化，请重新删除会话');
      }
      _removeConversationLocal(conversation);
      _notifyListenersImmediately();
      logger.info(
        'Conversation delete succeeded for device ${device.deviceId} '
        'conversation=${conversation.id}',
      );
    } catch (error, stackTrace) {
      logger.warning(
        'Conversation delete failed for device ${device.deviceId} '
        'conversation=${conversation.id}',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  void _removeConversationLocal(ConversationSummary conversation) {
    final key = conversationRoutingKey(conversation);
    conversations = [
      for (final item in conversations)
        if (conversationRoutingKey(item) != key && item.id != conversation.id)
          item,
    ];
    for (final keys in _projectConversationKeys.values) {
      keys.remove(key);
    }
    final providerId = conversation.resource?.providerId ?? conversation.providerId;
    _recentControllers[providerId]?.removeConversation(conversation);
    messageCache.removeConversation(conversation);
    _terminals.remove(key)?.dispose();
  }

  Future<GatewayProject> createProject({
    required GatewayProvider provider,
    required String name,
    required List<ProjectRoot> roots,
    Map<String, String> metadata = const {},
  }) async {
    final gatewayClient = _client;
    final trimmedName = name.trim();
    if (connectionState != DeviceConnectionState.online ||
        gatewayClient == null ||
        gatewayClient is! ProjectGatewayClient ||
        !provider.isAvailable ||
        !provider.methods.contains('project.create')) {
      throw StateError('当前 Provider 不支持新建项目');
    }
    if (trimmedName.isEmpty) throw ArgumentError.value(name, 'name', '不能为空');
    final projectClient = gatewayClient as ProjectGatewayClient;
    final generation = _runtimeGeneration;
    logger.info(
      'Project create started for device ${device.deviceId} '
      'provider=${provider.id} rootCount=${roots.length}',
    );
    try {
      final project = await projectClient.createProject(
        providerId: provider.id,
        idempotencyKey:
            'remote-project-${DateTime.now().microsecondsSinceEpoch}-${++_projectRequestSequence}',
        name: trimmedName,
        roots: _trimProjectRoots(roots),
        metadata: Map.unmodifiable(metadata),
      );
      if (!_ownsRuntime(generation, gatewayClient)) {
        throw StateError('连接已变化，请重新新建项目');
      }
      _upsertProject(project);
      _notifyListenersImmediately();
      logger.info(
        'Project create succeeded for device ${device.deviceId} '
        'provider=${provider.id} project=${project.resource.key}',
      );
      return project;
    } catch (error, stackTrace) {
      logger.warning(
        'Project create failed for device ${device.deviceId} '
        'provider=${provider.id}',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<GatewayProject> updateProject({
    required GatewayProvider provider,
    required GatewayProject project,
    String? name,
    List<ProjectRoot>? roots,
    Map<String, String>? metadata,
  }) async {
    final gatewayClient = _client;
    if (connectionState != DeviceConnectionState.online ||
        gatewayClient == null ||
        gatewayClient is! ProjectGatewayClient ||
        !provider.isAvailable ||
        !provider.methods.contains('project.update')) {
      throw StateError('当前 Provider 不支持编辑项目');
    }
    if (project.resource.providerId != provider.id) {
      throw ArgumentError('项目不属于当前 Provider');
    }
    if (name == null && roots == null && metadata == null) {
      throw ArgumentError('至少需要更新一个项目字段');
    }
    final trimmedName = name?.trim();
    if (trimmedName != null && trimmedName.isEmpty) {
      throw ArgumentError.value(name, 'name', '不能为空');
    }
    final projectClient = gatewayClient as ProjectGatewayClient;
    final generation = _runtimeGeneration;
    logger.info(
      'Project update started for device ${device.deviceId} '
      'provider=${provider.id} project=${project.resource.key}',
    );
    try {
      final updated = await projectClient.updateProject(
        project: project.resource,
        name: trimmedName,
        roots: roots == null ? null : _trimProjectRoots(roots),
        metadata: metadata == null ? null : Map.unmodifiable(metadata),
      );
      if (!_ownsRuntime(generation, gatewayClient)) {
        throw StateError('连接已变化，请重新编辑项目');
      }
      _upsertProject(updated);
      _notifyListenersImmediately();
      logger.info(
        'Project update succeeded for device ${device.deviceId} '
        'provider=${provider.id} project=${project.resource.key}',
      );
      return updated;
    } catch (error, stackTrace) {
      logger.warning(
        'Project update failed for device ${device.deviceId} '
        'provider=${provider.id} project=${project.resource.key}',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> deleteProject({
    required GatewayProvider provider,
    required GatewayProject project,
  }) async {
    final gatewayClient = _client;
    if (connectionState != DeviceConnectionState.online ||
        gatewayClient == null ||
        gatewayClient is! ProjectGatewayClient ||
        !provider.isAvailable ||
        !provider.methods.contains('project.delete')) {
      throw StateError('当前 Provider 不支持删除项目');
    }
    if (project.resource.providerId != provider.id) {
      throw ArgumentError('项目不属于当前 Provider');
    }
    final projectClient = gatewayClient as ProjectGatewayClient;
    final generation = _runtimeGeneration;
    logger.info(
      'Project delete started for device ${device.deviceId} '
      'provider=${provider.id} project=${project.resource.key}',
    );
    try {
      await projectClient.deleteProject(project.resource);
      if (!_ownsRuntime(generation, gatewayClient)) {
        throw StateError('连接已变化，请重新删除项目');
      }
      _removeProject(project.resource);
      _notifyListenersImmediately();
      logger.info(
        'Project delete succeeded for device ${device.deviceId} '
        'provider=${provider.id} project=${project.resource.key}',
      );
    } catch (error, stackTrace) {
      logger.warning(
        'Project delete failed for device ${device.deviceId} '
        'provider=${provider.id} project=${project.resource.key}',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  List<ProjectRoot> _trimProjectRoots(List<ProjectRoot> roots) => roots
      .map((root) => ProjectRoot(path: root.path.trim()))
      .where((root) => root.path.isNotEmpty)
      .toList(growable: false);

  void _upsertProject(GatewayProject incoming) {
    projects = mergeRoutedProjects(projects, [incoming]);
  }

  void _removeProject(RoutedResourceId resource) {
    projects = [
      for (final project in projects)
        if (project.resource != resource) project,
    ];
    _loadedConversationScopes.remove(_ConversationListScope.project(resource));
    _conversationCursors.remove(_ConversationListScope.project(resource));
    _scopeConversationErrors.remove(_ConversationListScope.project(resource));
    _projectConversationKeys.remove(resource);
  }

  bool _ownsRuntime(int generation, GatewayClient client) =>
      generation == _runtimeGeneration && identical(_client, client);

  void _resetConversationPagination() {
    for (final controller in _recentControllers.values) {
      controller.detach();
    }
    _initialConversationLoads.clear();
    conversations = const [];
    projects = const [];
    _conversationCursors.clear();
    _projectConversationKeys.clear();
    _loadedConversationScopes.clear();
    _conversationPageLoads.clear();
    _projectPageLoads.clear();
    _conversationErrors.clear();
    _scopeConversationErrors.clear();
    _projectErrors.clear();
    _projectCursors.clear();
    _projectRefreshes.clear();
    _providerDescriptionLoads.clear();
    _providerEpochs.clear();
    _providerData.clear();
    _pendingProjectRefreshes.clear();
    _conversationRefreshes.clear();
    _pendingConversationRefreshTurns.clear();
    _livePreviewByContent.clear();
  }

  Future<void> _failRuntime(
    String message, {
    required Object cause,
    required int generation,
    required GatewayClient client,
  }) async {
    if (!_ownsRuntime(generation, client)) return;
    final window = _eventWindow;
    final failureGeneration = ++_runtimeGeneration;
    _eventWindow = null;
    _client = null;
    messageCache.clear();
    handshake = null;
    _resetConversationPagination();
    error = message;
    _retryableFailure = isRetryableGatewayFailure(cause);
    connectionState = DeviceConnectionState.failed;
    logger.warning(
      'Runtime event stream failed for device ${device.deviceId}; '
      'retryable=$_retryableFailure',
      error: cause,
    );
    _notifyListenersImmediately();
    try {
      await window?.close();
    } catch (_) {}
    try {
      await client.close();
    } catch (_) {}
    if (_retryableFailure) {
      _scheduleReconnect(failureGeneration);
    }
  }

  void _applyEvent(GatewayEvent event) {
    onLiveEvent?.call(event);
    if (event is GatewayHistoryGapEvent) {
      _recoverBusinessViews();
      return;
    }
    if (event is ConversationInputQueueChangedEvent) {
      final key = event.conversation.key;
      inputQueueRevisions[key] = event.revision;
      _notifyListenersImmediately();
      return;
    }
    if (event is GatewayProviderRemovedEvent) {
      _removeProvider(event.providerId);
      return;
    }
    if (event is GatewayProviderChangedEvent) {
      _applyProviderUpdate(event.provider);
      return;
    }
    if (event is ProjectChangedEvent) {
      if (event.changeType == ProjectChangeType.deleted) {
        _removeProject(event.project);
        _notifyListenersImmediately();
      }
      _queueProjectRefresh(event.project.providerId);
      return;
    }
    if (event is ConversationUpsertedEvent) {
      _upsertEventConversation(event.conversation);
      _notifyListenersImmediately();
      return;
    }
    if (event is ConversationActivityChangedEvent) {
      for (final controller in _recentControllers.values) {
        controller.applyActivity(event.conversationId, event.activityVersion);
      }
      final incomingState = ConversationReadState(
        unread: true,
        activityVersion: event.activityVersion,
      );
      final index = conversations.indexWhere(
        (conversation) =>
            conversationRoutingKey(conversation) == event.conversationId ||
            conversation.id == event.conversationId,
      );
      if (index == -1) return;
      final current = conversations[index];
      final mergedState = current.readState.merge(incomingState);
      conversations = [
        for (var itemIndex = 0; itemIndex < conversations.length; itemIndex++)
          if (itemIndex == index)
            current.withReadState(mergedState)
          else
            conversations[itemIndex],
      ];
      messageCache.updateReadState(current, mergedState);
      _notifyListenersImmediately();
      return;
    }
    if (event is TurnOutputDeltaEvent) {
      if (_applyDeltaToConversation(event)) {
        _scheduleConversationNotification();
      }
      return;
    }
    if (event is! TurnUpsertedEvent) return;
    if (_applyTurnToConversation(event.turn)) {
      _notifyListenersImmediately();
      return;
    }
    final providerId = _providerIdForTurn(event.turn);
    if (providerId != null) {
      unawaited(_refreshConversationsForEvent(providerId, event.turn));
    }
  }

  void _upsertEventConversation(
    ConversationSummary incoming, {
    bool allowInsert = false,
  }) {
    final key = conversationRoutingKey(incoming);
    ConversationSummary? current;
    for (final conversation in conversations) {
      if (conversationRoutingKey(conversation) == key) {
        current = conversation;
        break;
      }
    }
    // Events update known rows; membership and counts come from paginated list.
    if (current == null && !allowInsert) return;
    if (incoming.project case final project?) {
      for (final entry in _projectConversationKeys.entries) {
        if (entry.key != project) entry.value.remove(key);
      }
    }
    final eventConversation = current == null
        ? incoming
        : current
              .mergeRuntimeMetadata(incoming)
              .withReadState(current.readState);
    // Event cursors define stream order. Provider timestamps can lag metadata
    // notifications, so accept the event while keeping list order monotonic.
    final next =
        current != null && current.updatedAt.isAfter(incoming.updatedAt)
        ? ConversationSummary(
            id: eventConversation.id,
            providerId: eventConversation.providerId,
            title: eventConversation.title,
            preview: eventConversation.preview,
            status: eventConversation.status,
            permissionLevel: eventConversation.permissionLevel,
            model: eventConversation.model,
            reasoningEffort: eventConversation.reasoningEffort,
            workspaceRoot: eventConversation.workspaceRoot,
            project: eventConversation.project,
            createdAt: eventConversation.createdAt,
            updatedAt: current.updatedAt,
            activeTurn: eventConversation.activeTurn,
            turnSendSelection: eventConversation.turnSendSelection,
            resource: eventConversation.resource,
            readState: eventConversation.readState,
          )
        : eventConversation;
    conversations = sortRecentConversations([
      for (final conversation in conversations)
        if (conversationRoutingKey(conversation) != key) conversation,
      next,
    ]);
  }

  bool _applyTurnToConversation(TurnTask turn) {
    final turnConversationKey = turn.conversationResource?.key;
    final index = conversations.indexWhere(
      (conversation) =>
          conversationRoutingKey(conversation) == turn.conversationId ||
          conversation.id == turn.conversationId ||
          turnConversationKey != null &&
              conversation.resource?.key == turnConversationKey,
    );
    if (index == -1) return false;
    final current = conversations[index];
    // Conversation metadata and turn lifecycle timestamps are independent.
    // A terminal update for the active turn must win even if metadata is newer.
    final completesActiveTurn =
        turn.status.isTerminal &&
        (current.activeTurn?.id == turn.id ||
            (current.activeTurn == null && conversationIsInProgress(current)));
    if (current.updatedAt.isAfter(turn.updatedAt) && !completesActiveTurn) {
      return true;
    }
    final next = current.withTurn(turn);
    conversations = sortRecentConversations([
      for (var itemIndex = 0; itemIndex < conversations.length; itemIndex++)
        if (itemIndex == index) next else conversations[itemIndex],
    ]);
    return true;
  }

  bool _applyDeltaToConversation(TurnOutputDeltaEvent event) {
    if (event.kind != 'text' || event.delta.isEmpty) return false;
    final index = conversations.indexWhere(
      (conversation) =>
          conversationRoutingKey(conversation) == event.conversationId ||
          conversation.id == event.conversationId,
    );
    if (index == -1) return false;
    final contentKey = '${event.conversationId}\u0000${event.contentId}';
    final complete = '${_livePreviewByContent[contentKey] ?? ''}${event.delta}';
    _livePreviewByContent[contentKey] = _tailRunes(complete, 4096);
    final current = conversations[index];
    final preview = _tailRunes(complete, 240);
    final next = ConversationSummary(
      id: current.id,
      providerId: current.providerId,
      title: current.title,
      preview: preview,
      status: current.status,
      permissionLevel: current.permissionLevel,
      model: current.model,
      reasoningEffort: current.reasoningEffort,
      workspaceRoot: current.workspaceRoot,
      project: current.project,
      createdAt: current.createdAt,
      updatedAt: current.updatedAt,
      activeTurn: current.activeTurn,
      turnSendSelection: current.turnSendSelection,
      resource: current.resource,
      readState: current.readState,
    );
    conversations = [
      for (var itemIndex = 0; itemIndex < conversations.length; itemIndex++)
        if (itemIndex == index) next else conversations[itemIndex],
    ];
    return true;
  }

  String? _providerIdForTurn(TurnTask turn) {
    return (turn.conversationResource ?? turn.resource)?.providerId;
  }

  void _setConversationReadState(
    ConversationSummary conversation,
    ConversationReadState state,
  ) {
    final key = conversationRoutingKey(conversation);
    conversations = [
      for (final current in conversations)
        if (conversationRoutingKey(current) == key)
          current.withReadState(current.readState.merge(state))
        else
          current,
    ];
    final providerId = conversation.resource?.providerId ?? conversation.providerId;
    _recentControllers[providerId]?.applyReadState(conversation, state);
    messageCache.updateReadState(conversation, state);
  }

  Future<void> disconnect() async {
    logger.info('Disconnect requested for device ${device.deviceId}');
    _reconnectEnabled = false;
    unawaited(_availabilitySubscription?.cancel());
    _availabilitySubscription = null;
    _retryableFailure = false;
    _cancelReconnect(resetAttempt: true);
    final window = _eventWindow;
    final client = _client;
    _runtimeGeneration++;
    _eventWindow = null;
    _client = null;
    messageCache.clear();
    handshake = null;
    error = null;
    _resetConversationPagination();
    connectionState = DeviceConnectionState.offline;
    _notifyListenersImmediately();
    try {
      await window?.close();
    } catch (_) {}
    try {
      await client?.close();
    } catch (_) {}
    logger.info('Device ${device.deviceId} is offline');
  }

  void _logBackgroundWarning(
    String key,
    String message,
    Object error,
    StackTrace stackTrace,
  ) {
    final now = DateTime.now();
    final previous = _backgroundWarningTimes[key];
    if (previous != null &&
        now.difference(previous) < const Duration(minutes: 1)) {
      _suppressedBackgroundWarnings[key] =
          (_suppressedBackgroundWarnings[key] ?? 0) + 1;
      return;
    }
    final suppressed = _suppressedBackgroundWarnings.remove(key) ?? 0;
    _backgroundWarningTimes[key] = now;
    logger.warning(
      suppressed == 0 ? message : '$message; suppressed=$suppressed',
      error: error,
      stackTrace: stackTrace,
    );
  }

  void _scheduleConversationNotification() {
    if (_disposed || _conversationNotificationTimer != null) return;
    _conversationNotificationTimer = Timer(const Duration(milliseconds: 1), () {
      _conversationNotificationTimer = null;
      if (!_disposed) notifyApplicationListeners();
    });
  }

  void _notifyListenersImmediately() {
    if (_disposed) return;
    _cancelConversationNotification();
    notifyApplicationListeners();
  }

  void _cancelConversationNotification() {
    _conversationNotificationTimer?.cancel();
    _conversationNotificationTimer = null;
  }

  @override
  void dispose() {
    for (final terminal in _terminals.values) { terminal.dispose(); }
    _terminals.clear();
    _cancelConversationNotification();
    _disposed = true;
    for (final controller in _recentControllers.values) {
      controller.dispose();
    }
    _recentControllers.clear();
    _reconnectEnabled = false;
    unawaited(_availabilitySubscription?.cancel());
    _availabilitySubscription = null;
    _retryableFailure = false;
    _cancelReconnect(resetAttempt: true);
    unawaited(_reconnectSignalSubscription?.cancel());
    _reconnectSignalSubscription = null;
    _runtimeGeneration++;
    final window = _eventWindow;
    final client = _client;
    _eventWindow = null;
    _client = null;
    messageCache.clear();
    unawaited(window?.close());
    if (client != null) unawaited(client.close());
    super.dispose();
  }
}
