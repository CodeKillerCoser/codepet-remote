import '../../ui/theme/app_semantics.dart';
import '../../ui/components/app_navigation_drawer.dart';
import '../../ui/components/app_status_pill.dart';
import '../../ui/components/app_surface.dart';
import '../../ui/layout/app_layout.dart';
import '../../ui/layout/app_scaffold.dart';
import 'dart:async';
import 'provider_data_notice.dart';

import 'package:flutter/material.dart';

import '../connection/connection_traffic_view.dart';
import '../../application/sessions/device_session.dart';
import '../../core/domain/models.dart';
import '../common/app_toast.dart';
import '../common/identity_icons.dart';
import '../connection/device_connection_notice.dart';
import '../conversations/conversation_detail_screen.dart';
import '../conversations/conversation_search_screen.dart';
import '../conversations/widgets/conversation_actions_sheet.dart';
import '../conversations/widgets/conversation_list_item.dart';
import 'recent_conversation_feed.dart';
export '../conversations/widgets/conversation_list_item.dart' show relativeConversationTime;

const int _projectPageSize = 6;
const int _conversationPageSize = 8;

int _standaloneWorkspaceSequence = 0;

class RemoteHomeScreen extends StatefulWidget {
  const RemoteHomeScreen({
    super.key,
    required this.sessions,
    required this.selectedIndex,
    required this.onSelectDevice,
    required this.onAddDevice,
    required this.onOpenSettings,
  });

  final List<DeviceSession> sessions;
  final int selectedIndex;
  final ValueChanged<int> onSelectDevice;
  final VoidCallback onAddDevice;
  final VoidCallback onOpenSettings;

  @override
  State<RemoteHomeScreen> createState() => _RemoteHomeScreenState();
}

class _RemoteHomeScreenState extends State<RemoteHomeScreen> {
  final Set<DeviceSession> _listenedSessions = {};
  final Map<String, _DeviceHomeViewState> _deviceViewStates = {};
  final _emptyViewState = _DeviceHomeViewState();
  final Set<String> _scheduledProjectConversationCounts = {};

  @override
  void initState() {
    super.initState();
    _syncListeners();
  }

  @override
  void didUpdateWidget(RemoteHomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncListeners();
  }

  void _syncListeners() {
    final desired = widget.sessions.toSet();
    for (final session in _listenedSessions.difference(desired)) {
      session.removeListener(_changed);
    }
    for (final session in desired.difference(_listenedSessions)) {
      session.addListener(_changed);
    }
    _listenedSessions
      ..clear()
      ..addAll(desired);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _advanceProjectWindow({
    required DeviceSession session,
    required bool hasLocalMore,
    required VoidCallback advance,
  }) async {
    if (session.isLoadingMoreProjects) return;
    if (session.canLoadMoreSelectedProviderProjects) {
      await session.loadMoreSelectedProviderProjects();
      if (!mounted ||
          session.connectionState != DeviceConnectionState.online ||
          session.loadMoreProjectsError != null) {
        return;
      }
    } else if (!hasLocalMore) {
      return;
    }
    setState(advance);
  }

  @override
  void dispose() {
    for (final session in _listenedSessions) {
      session.removeListener(_changed);
    }
    _listenedSessions.clear();
    for (final state in _deviceViewStates.values) {
      state.scrollController.dispose();
    }
    _emptyViewState.scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sessions = widget.sessions;
    final selectedIndex = sessions.isEmpty
        ? 0
        : widget.selectedIndex < 0
        ? 0
        : widget.selectedIndex >= sessions.length
        ? sessions.length - 1
        : widget.selectedIndex;
    final session = sessions.isEmpty ? null : sessions[selectedIndex];
    final selectedProvider = session?.selectedProvider;
    final projects = session == null
        ? const <GatewayProject>[]
        : session.selectedProviderProjects;
    final viewState = session == null
        ? _emptyViewState
        : _deviceViewStates.putIfAbsent(
            '${session.device.deviceId}\u0000${session.selectedProviderId ?? 'no-provider'}',
            _DeviceHomeViewState.new,
          );
    return AppScaffold(
      bottomBarBorder: false,
      drawer: _HomeDrawer(
              sessions: sessions,
              selectedIndex: selectedIndex,
              onSelect: widget.onSelectDevice,
        onAddDevice: widget.onAddDevice,
        onManageDevices: widget.onAddDevice,
        onOpenSettings: widget.onOpenSettings,
      ),
      appBar: AppBar(
        leading: Builder(
          builder: (context) => IconButton(
            key: const Key('home-navigation-menu'),
            tooltip: '打开导航菜单',
            icon: const Icon(Icons.menu),
            onPressed: () => Scaffold.of(context).openDrawer(),
          ),
        ),
        toolbarHeight: MediaQuery.textScalerOf(context).scale(
          kToolbarHeight + AppLayout.space8,
        ),
        title: session == null
            ? const Text('CodePet')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _DevicePicker(
                    sessions: sessions,
                    selectedIndex: selectedIndex,
                    onSelect: widget.onSelectDevice,
                  ),
                  if (session.connectionState == DeviceConnectionState.online &&
                      !session.isReconnecting && session.connectionTraffic != null)
                    ConnectionTrafficView(
                      key: const Key('home-connection-traffic'),
                      read: () => session.connectionTraffic,
                      compact: true,
                    )
                  else
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _deviceStateColor(context, session),
                          ),
                        ),
                        const SizedBox(width: AppLayout.space6),
                        Flexible(
                          child: Text(
                            _deviceMenuStateLabel(session),
                            key: Key('device-status-${session.device.deviceId}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
      ),
      body: sessions.isEmpty
          ? _EmptyDevices(onAddDevice: widget.onAddDevice)
          : Column(
              key: const Key('remote-home'),
              children: [
                _DeviceActions(
                  session: session!,
                  selectedProvider: selectedProvider,
                  onSelectProvider: session.selectProvider,
                ),
                Expanded(
                  child: ListView(
                    key: const Key('home-content-scroll'),
                    controller: viewState.scrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(AppLayout.pageInset(context), 4, AppLayout.pageInset(context), 32,
                    ),
                    children: [
                      if (DeviceConnectionNotice.shouldShow(
                        session,
                        includeConnecting: true,
                      )) ...[
                        DeviceConnectionNotice(session: session),
                        const SizedBox(height: AppLayout.space12),
                      ],
                      ProviderDataNotice(session: session),
                      ...[
                        _SectionTitle(
                          key: Key(
                            'projects-section-${session.device.deviceId}',
                          ),
                          title: '项目',
                          countLabel:
                              '${projects.length + 1}${session.canLoadMoreSelectedProviderProjects ? '+' : ''}',
                          expanded: viewState.projectsExpanded,
                          action:
                              selectedProvider?.isAvailable == true &&
                                  selectedProvider?.methods.contains(
                                        'project.create',
                                      ) ==
                                      true
                              ? IconButton(
                                  key: const Key('project-create'),
                                  tooltip: '新建项目',
                                  style: IconButton.styleFrom(
                                    minimumSize: const Size(32, 32),
                                    padding: EdgeInsets.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () => _showProjectEditor(
                                    context,
                                    session: session,
                                    provider: selectedProvider!,
                                  ),
                                  icon: const Icon(
                                    Icons.create_new_folder_outlined,
                                    size: 19,
                                  ),
                                )
                              : null,
                          onTap: () => setState(() {
                            viewState.projectsExpanded =
                                !viewState.projectsExpanded;
                          }),
                        ),
                        if (viewState.projectsExpanded) ...[
                          const SizedBox(height: AppLayout.space4),
                          ..._projectSectionWidgets(
                            context,
                            session,
                            projects,
                            viewState,
                          ),
                        ],
                      ],
                      const SizedBox(height: AppLayout.space20),
                      _SectionTitle(
                        key: Key('recent-section-${session.device.deviceId}'),
                        title: '最近',
                        action: session.selectedProviderRecent?.supported == true
                            ? IconButton(
                                key: const Key('refresh-recent'),
                                tooltip: '刷新最近会话',
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(32, 32),
                                  padding: EdgeInsets.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: session.connectionState == DeviceConnectionState.online &&
                                        session.selectedProviderRecent?.loading == false
                                    ? () => unawaited(session.selectedProviderRecent!.refresh())
                                    : null,
                                icon: const Icon(Icons.refresh_rounded, size: 19),
                              )
                            : null,
                        countLabel:
                            session.selectedProviderConversationCountLabel,
                        expanded: viewState.recentExpanded,
                        onTap: () => setState(() {
                          viewState.recentExpanded = !viewState.recentExpanded;
                        }),
                      ),
                      if (viewState.recentExpanded) ...[
                        const SizedBox(height: AppLayout.space4),
                        if (selectedProvider?.capabilitiesLoaded == false)
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(AppLayout.space16),
                              child: Text(
                                '智能体信息加载后显示最近对话',
                                style: Theme.of(context).mutedText,
                              ),
                            ),
                          )
                        else RecentConversationFeed(
                          key: ValueKey(viewState),
                          controller: session.selectedProviderRecent,
                          scrollController: viewState.scrollController,
                          online: session.connectionState == DeviceConnectionState.online,
                          onTap: (conversation) => _openConversation(context, session, conversation),
                          onLongPress: (conversation) => unawaited(
                            showConversationActionsSheet(
                              context,
                              session: session,
                              conversation: conversation,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
      bottomNavigationBar: session == null
          ? null
          : _ConversationActionsBar(
              searchKey: const Key('home-search'),
              createKey: const Key('home-new'),
              canSearch: selectedProvider != null,
              canCreate:
                  selectedProvider?.isAvailable == true &&
                  selectedProvider?.methods.contains('conversation.create') ==
                      true,
              onSearch: () => _openSearch(context, session),
              onCreate: selectedProvider == null
                  ? null
                  : () => _startConversation(
                      context,
                      session: session,
                      provider: selectedProvider,
                    ),
            ),
    );
  }

  List<Widget> _projectSectionWidgets(
    BuildContext context,
    DeviceSession session,
    List<GatewayProject> projects,
    _DeviceHomeViewState viewState,
  ) {
    final rows = <Widget>[_ChatProjectCard(session: session)];
    final footer = <Widget>[];
    if (session.selectedProviderSupportsProjects) {
      if (session.connectionState == DeviceConnectionState.connecting &&
          projects.isEmpty) {
        footer.add(const LinearProgressIndicator());
      } else if (session.connectionState == DeviceConnectionState.online) {
        if (projects.isEmpty) {
          if (session.canLoadMoreSelectedProviderProjects ||
              session.isLoadingMoreProjects) {
            footer.add(
              _PaginationControl(
                buttonKey: Key(
                  'show-more-projects-${session.device.deviceId}',
                ),
                label: '显示更多项目',
                loading: session.isLoadingMoreProjects,
                error: session.loadMoreProjectsError,
                onPressed: () {
                  unawaited(session.loadMoreSelectedProviderProjects());
                },
              ),
            );
          }
        } else {
          final requestedCount = viewState.projectPages * _projectPageSize;
          final visibleCount = requestedCount < projects.length
              ? requestedCount
              : projects.length;
          _scheduleProjectConversationCounts(
            session,
            projects.take(visibleCount),
          );
          rows.addAll(
            projects.take(visibleCount).map(
              (project) => _ProjectCard(
                key: Key('project-card-${project.key}'),
                project: project,
                session: session,
                provider: session.selectedProvider!,
                onOpenProject: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => _ProjectConversationsScreen(
                      project: project,
                      session: session,
                    ),
                  ),
                ),
              ),
            ),
          );
          if (visibleCount < projects.length ||
              session.canLoadMoreSelectedProviderProjects ||
              session.isLoadingMoreProjects) {
            footer.add(
              _PaginationControl(
                buttonKey: Key(
                  'show-more-projects-${session.device.deviceId}',
                ),
                label: '显示更多项目',
                loading: session.isLoadingMoreProjects,
                error: visibleCount < projects.length
                    ? null
                    : session.loadMoreProjectsError,
                onPressed: () {
                  unawaited(
                    _advanceProjectWindow(
                      session: session,
                      hasLocalMore: visibleCount < projects.length,
                      advance: () => viewState.projectPages++,
                    ),
                  );
                },
              ),
            );
          }
        }
      }
    }
    return [
      AppGroupedList(
        dividerIndent: AppLayout.space16,
        children: rows,
      ),
      if (footer.isNotEmpty) const SizedBox(height: AppLayout.space8),
      ...footer,
    ];
  }

  void _scheduleProjectConversationCounts(
    DeviceSession session,
    Iterable<GatewayProject> projects,
  ) {
    final generation = session.runtimeLease?.generation;
    if (generation == null) return;
    for (final project in projects) {
      if (session.hasLoadedProjectConversations(project) ||
          session.isLoadingProjectConversations(project) ||
          session.hasFailedProjectConversations(project)) {
        continue;
      }
      final key = '${session.device.deviceId}\u0000$generation\u0000${project.key}';
      if (!_scheduledProjectConversationCounts.add(key)) continue;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          _scheduledProjectConversationCounts.remove(key);
          return;
        }
        unawaited(
          session.ensureProjectConversations(project).whenComplete(() {
            if (session.hasLoadedProjectConversations(project)) {
              _scheduledProjectConversationCounts.remove(key);
            }
          }),
        );
      });
    }
  }

}

class _DeviceHomeViewState {
  bool projectsExpanded = true;
  bool recentExpanded = true;
  int projectPages = 1;
  final scrollController = ScrollController();
}

/// Device selection belongs to the title; the drawer remains the navigation root.
class _DevicePicker extends StatelessWidget {
  const _DevicePicker({
    required this.sessions,
    required this.selectedIndex,
    required this.onSelect,
  });

  final List<DeviceSession> sessions;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  Future<void> _chooseDevice(BuildContext context) async {
    final deviceId = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        key: const Key('device-selection-dialog'),
        title: const Text('选择设备'),
        constraints: const BoxConstraints.tightFor(width: AppLayout.selectionDialogWidth),
        titlePadding: AppLayout.selectionDialogTitlePadding,
        contentPadding: AppLayout.selectionDialogContentPadding,
        children: [
          for (var i = 0; i < sessions.length; i++)
            Padding(
              padding: EdgeInsets.only(
                bottom: i < sessions.length - 1 ? AppLayout.compactGap : 0,
              ),
              child: Material(
                type: MaterialType.transparency,
                child: ListTile(
                  key: Key('device-option-${sessions[i].device.deviceId}'),
                  selected: i == selectedIndex,
                  leading: AppIconBadge(
                    icon: operatingSystemIconData(sessions[i].displaySystemLabel),
                  ),
                  title: Text(
                    sessions[i].displayDeviceName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _deviceStateColor(context, sessions[i]),
                        ),
                      ),
                      const SizedBox(width: AppLayout.space6),
                      Flexible(
                        child: Text(
                          _deviceMenuStateLabel(sessions[i]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  trailing: i == selectedIndex ? const Icon(Icons.check) : null,
                  onTap: () =>
                      Navigator.of(context).pop(sessions[i].device.deviceId),
                ),
              ),
            ),
        ],
      ),
    );
    if (!context.mounted || deviceId == null) return;
    final index = sessions.indexWhere(
      (session) => session.device.deviceId == deviceId,
    );
    if (index >= 0) onSelect(index);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '切换设备',
    child: InkWell(
      key: const Key('home-device-menu'),
      onTap: () => _chooseDevice(context),
      borderRadius: BorderRadius.circular(AppLayout.subtleRadius),
      child: Row(
        children: [
          Flexible(
            child: Text(
              sessions[selectedIndex].displayDeviceName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: AppLayout.compactGap),
          Icon(
            Icons.expand_more,
            size: AppLayout.iconSize,
            color: Theme.of(context).secondaryActionIcon,
          ),
        ],
      ),
    ),
  );
}

class _HomeDrawer extends StatelessWidget {
  const _HomeDrawer({
    required this.sessions,
    required this.selectedIndex,
    required this.onSelect,
    required this.onAddDevice,
    required this.onManageDevices,
    required this.onOpenSettings,
  });

  final List<DeviceSession> sessions;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onAddDevice, onManageDevices, onOpenSettings;

  void _selectDevice(BuildContext context, VoidCallback action) {
    Navigator.of(context).pop();
    action();
  }

  @override
  Widget build(BuildContext context) => AppNavigationDrawer(
        key: const Key('home-navigation-drawer'),
        title: 'CodePet',
        subtitle: '你的 AI 工作空间',
        footer: ListTile(
          key: const Key('drawer-settings'),
          leading: const Icon(Icons.settings_outlined),
          title: const Text('设置'),
          onTap: onOpenSettings,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppLayout.space12,
              AppLayout.space10,
              AppLayout.space12,
              AppLayout.space8,
            ),
            child: Text('设备', style: Theme.of(context).sectionHeader),
          ),
          if (sessions.isEmpty)
            const ListTile(title: Text('还没有设备')),
          for (var i = 0; i < sessions.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: AppLayout.compactGap),
              child: ListTile(
                key: Key('device-${sessions[i].device.deviceId}'),
                selected: i == selectedIndex,
                leading: AppIconBadge(
                  icon: operatingSystemIconData(sessions[i].displaySystemLabel),
                ),
                title: Text(
                  sessions[i].displayDeviceName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _deviceStateColor(context, sessions[i]),
                      ),
                    ),
                    const SizedBox(width: AppLayout.space6),
                    Flexible(
                      child: Text(
                        '${sessions[i].displaySystemLabel} · ${_deviceMenuStateLabel(sessions[i])}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                trailing: i == selectedIndex
                    ? const Icon(Icons.check_rounded, size: 19)
                    : null,
                onTap: () => _selectDevice(context, () => onSelect(i)),
              ),
            ),
          const Padding(
            padding: EdgeInsets.symmetric(
              horizontal: AppLayout.space12,
              vertical: AppLayout.gap,
            ),
            child: Divider(),
          ),
          ListTile(
            key: const Key('drawer-add-device'),
            leading: const Icon(Icons.add_circle_outline_rounded),
            title: const Text('添加设备'),
            onTap: onAddDevice,
          ),
          ListTile(
            key: const Key('drawer-manage-devices'),
            leading: const Icon(Icons.tune_rounded),
            title: const Text('设备管理'),
            onTap: onManageDevices,
          ),
        ],
      );
}

String _deviceMenuStateLabel(DeviceSession session) => session.isReconnecting
    ? '重新连接中'
    : _deviceStateLabel(session.connectionState);

class _DeviceActions extends StatelessWidget {
  const _DeviceActions({
    required this.session,
    required this.selectedProvider,
    required this.onSelectProvider,
  });
  final DeviceSession session;
  final GatewayProvider? selectedProvider;
  final ValueChanged<GatewayProvider> onSelectProvider;
  @override
  Widget build(BuildContext context) {
    final handshake = session.handshake;
    final providers = handshake?.providers ?? const <GatewayProvider>[];
    final inset = AppLayout.pageInset(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (providers.isNotEmpty) ...[
          SizedBox(
            height: 40,
            child: ListView.separated(
              key: const Key('connected-providers'),
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: inset),
              itemCount: providers.length,
              separatorBuilder: (_, _) => const SizedBox(width: AppLayout.space8),
              itemBuilder: (context, index) {
                final provider = providers[index];
                return _ProviderIdentity(
                  provider: provider,
                  connectionState: session.connectionState,
                  selected: provider.id == selectedProvider?.id,
                  onSelected: onSelectProvider,
                );
              },
            ),
          ),
          const SizedBox(height: AppLayout.space10),
        ],
        if (providers.isEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, AppLayout.space10),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 15,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppLayout.space6),
                Expanded(
                  child: Text(
                    handshake == null ? '会话数据仅保留在本次连接中' : '未发现 Provider',
                    style: Theme.of(context).mutedCaption,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ProviderIdentity extends StatelessWidget {
  const _ProviderIdentity({
    required this.provider,
    required this.connectionState,
    required this.selected,
    required this.onSelected,
  });

  final GatewayProvider provider;
  final DeviceConnectionState connectionState;
  final bool selected;
  final ValueChanged<GatewayProvider> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ready = provider.isAvailable;
    final stateLabel = _providerStateLabel(provider, connectionState);
    final statusColor = switch (stateLabel) {
      '在线' => theme.semantics.success,
      '连接中' => theme.semantics.warning,
      _ => colors.error,
    };
    final foreground = selected ? colors.onSurface : colors.onSurfaceVariant;
    return ChoiceChip(
      key: Key('provider-${provider.id}'),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => onSelected(provider),
      visualDensity: VisualDensity.compact,
      backgroundColor: Colors.transparent,
      selectedColor: theme.selectedSurface,
      surfaceTintColor: Colors.transparent,
      side: BorderSide.none,
      shape: const StadiumBorder(),
      labelStyle: selected
          ? theme.pillLabel.copyWith(color: foreground)
          : theme.textTheme.bodyMedium?.copyWith(color: foreground),
      avatar: ProviderIcon(
        icon: provider.icon,
        providerIdentity: provider.id,
        size: 17,
        color: ready ? theme.brandAccent : colors.outline,
        semanticLabel: '${provider.displayName} Provider',
      ),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(provider.displayName),
          const SizedBox(width: AppLayout.space8),
          Semantics(
            label: stateLabel,
            child: Container(
              key: Key('provider-status-${provider.id}'),
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: statusColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    super.key,
    required this.title,
    required this.countLabel,
    required this.expanded,
    required this.onTap,
    this.action,
  });

  final String title;
  final String countLabel;
  final bool expanded;
  final VoidCallback onTap;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppLayout.compactRadius),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppLayout.space4,
            vertical: AppLayout.space2,
          ),
          child: SizedBox(
            height: 32,
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Text(title, style: theme.sectionHeader),
                      const SizedBox(width: AppLayout.space8),
                      AppCountBadge(label: countLabel),
                    ],
                  ),
                ),
                ?action,
                if (action != null) const SizedBox(width: AppLayout.space4),
                Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 19,
                  color: theme.colorScheme.onSurfaceVariant,
                  semanticLabel: expanded ? '折叠$title' : '展开$title',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    super.key,
    required this.project,
    required this.session,
    required this.provider,
    required this.onOpenProject,
  });

  final GatewayProject project;
  final DeviceSession session;
  final GatewayProvider provider;
  final VoidCallback onOpenProject;

  @override
  Widget build(BuildContext context) {
    final roots = project.roots.map((root) => root.path).join(' · ');
    final conversationCount = session.projectConversationCountLabel(project);
    final conversations = session.conversationsForProject(project);
    final canUpdate = provider.isAvailable &&
        provider.methods.contains('project.update');
    final canDelete = provider.isAvailable &&
        provider.methods.contains('project.delete');
    return InkWell(
      key: Key('project-${project.key}'),
      onTap: onOpenProject,
      onLongPress: () => unawaited(
        _showProjectActionsSheet(
          context,
          session: session,
          provider: provider,
          project: project,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppLayout.space16,
          AppLayout.space12,
          AppLayout.space8,
          AppLayout.space12,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          project.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).titleRegular,
                        ),
                      ),
                      const SizedBox(width: AppLayout.space8),
                      Text(
                        conversationCount ?? '…',
                        key: Key('project-conversation-count-${project.key}'),
                        style: Theme.of(context).badgeText,
                      ),
                      ConversationIndicators(
                        running: conversations.any(conversationIsInProgress),
                        unread: conversations.any(
                          (item) => item.readState.unread,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppLayout.space4),
                  HeadTailPath(roots.isEmpty ? '未关联目录' : roots),
                ],
              ),
            ),
            if (canUpdate || canDelete)
              PopupMenuButton<String>(
                key: Key('project-menu-${project.key}'),
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 36),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onSelected: (value) {
                  if (value == 'edit') {
                    unawaited(
                      _showProjectEditor(
                        context,
                        session: session,
                        provider: provider,
                        project: project,
                      ),
                    );
                  }
                  if (value == 'delete') {
                    unawaited(
                      _confirmDeleteProject(
                        context,
                        session: session,
                        provider: provider,
                        project: project,
                      ),
                    );
                  }
                },
                itemBuilder: (_) => [
                  if (canUpdate)
                    const PopupMenuItem(value: 'edit', child: Text('编辑项目')),
                  if (canDelete)
                    const PopupMenuItem(value: 'delete', child: Text('删除项目')),
                ],
              )
            else
              SizedBox(
                width: 36,
                height: 36,
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 19,
                  color: Theme.of(context).secondaryActionIcon,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

enum _ProjectAction { createConversation, edit, delete }

Future<void> _showProjectActionsSheet(
  BuildContext context, {
  required DeviceSession session,
  required GatewayProvider provider,
  required GatewayProject project,
}) async {
  final canCreate = provider.isAvailable &&
      provider.methods.contains('conversation.create');
  final canUpdate = provider.isAvailable &&
      provider.methods.contains('project.update');
  final canDelete = provider.isAvailable &&
      provider.methods.contains('project.delete');
  final roots = project.roots.map((root) => root.path).join(' · ');
  final action = await showModalBottomSheet<_ProjectAction>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final colors = theme.colorScheme;
      return SafeArea(
        child: Padding(
          key: const Key('project-actions-sheet'),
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      project.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    if (roots.isNotEmpty) ...[
                      const SizedBox(height: AppLayout.space4),
                      HeadTailPath(roots),
                    ],
                  ],
                ),
              ),
              if (canCreate)
                ListTile(
                  key: const Key('project-action-create'),
                  leading: const Icon(Icons.add_comment_outlined),
                  title: const Text('新建会话'),
                  onTap: () => Navigator.of(
                    sheetContext,
                  ).pop(_ProjectAction.createConversation),
                ),
              ListTile(
                key: const Key('project-action-edit'),
                enabled: canUpdate,
                leading: const Icon(Icons.edit_outlined),
                title: const Text('编辑项目'),
                subtitle: canUpdate
                    ? null
                    : const Text('当前 Host / Provider 暂不支持编辑项目'),
                onTap: canUpdate
                    ? () => Navigator.of(sheetContext).pop(_ProjectAction.edit)
                    : null,
              ),
              ListTile(
                key: const Key('project-action-delete'),
                enabled: canDelete,
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: canDelete ? colors.error : null,
                ),
                title: Text(
                  '删除项目',
                  style: canDelete
                      ? theme.textTheme.bodyLarge?.copyWith(color: colors.error)
                      : null,
                ),
                subtitle: canDelete
                    ? null
                    : const Text('当前 Host / Provider 暂不支持删除项目'),
                onTap: canDelete
                    ? () =>
                        Navigator.of(sheetContext).pop(_ProjectAction.delete)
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
    case _ProjectAction.createConversation:
      await _startConversation(
        context,
        session: session,
        provider: provider,
        project: project,
      );
    case _ProjectAction.edit:
      await _showProjectEditor(
        context,
        session: session,
        provider: provider,
        project: project,
      );
    case _ProjectAction.delete:
      await _confirmDeleteProject(
        context,
        session: session,
        provider: provider,
        project: project,
      );
  }
}


class _PaginationControl extends StatelessWidget {
  const _PaginationControl({
    required this.buttonKey,
    required this.label,
    required this.loading,
    required this.error,
    required this.onPressed,
  });

  final Key buttonKey;
  final String label;
  final bool loading;
  final String? error;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error != null) ...[
              const SizedBox(height: AppLayout.space4),
              Text(
                '加载失败：$error',
                textAlign: TextAlign.center,
                style: Theme.of(context).errorText,
              ),
            ],
            TextButton.icon(
              key: buttonKey,
              onPressed: loading ? null : onPressed,
              icon: loading
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.expand_more),
              label: Text(loading ? '加载中…' : label),
            ),
          ],
        ),
      );
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({required this.icon, required this.title, required this.message,
  });
  final IconData icon;
  final String title;
  final String message;
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    elevation: 0,
    child: Padding(
      padding: const EdgeInsets.all(AppLayout.space16),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon), const SizedBox(width: AppLayout.space12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).bodyEmphasis,
                ),
          const SizedBox(height: AppLayout.space4), Text(message),
        ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _EmptyDevices extends StatelessWidget {
  const _EmptyDevices({required this.onAddDevice});
  final VoidCallback onAddDevice;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppLayout.space24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppIconBadge(
              icon: Icons.devices_other_outlined,
              size: 56,
              iconSize: 28,
              radius: AppLayout.cardRadius,
            ),
            const SizedBox(height: AppLayout.space16),
            Text('还没有设备', style: theme.textTheme.titleMedium),
            const SizedBox(height: AppLayout.space8),
            Text(
              '扫描 CodePet Host 显示的二维码，安全配对这台设备。',
              textAlign: TextAlign.center,
              style: theme.mutedText,
            ),
            const SizedBox(height: AppLayout.space20),
            FilledButton.icon(
              onPressed: onAddDevice,
              icon: const Icon(Icons.add_rounded, size: 19),
              label: const Text('连接设备'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatProjectCard extends StatelessWidget {
  const _ChatProjectCard({required this.session});

  final DeviceSession session;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final standalone = session.selectedProviderStandaloneConversations;
    final count =
        '${standalone.length}${session.canLoadMoreSelectedProviderConversations ? '+' : ''}';
    return InkWell(
      key: const Key('chat-project-card'),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _ProjectConversationsScreen(session: session),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppLayout.space16,
          AppLayout.space12,
          AppLayout.space8,
          AppLayout.space12,
        ),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      '聊天',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.titleRegular,
                    ),
                  ),
                  const SizedBox(width: AppLayout.space8),
                  Text(count, style: theme.badgeText),
                  ConversationIndicators(
                    running: standalone.any(conversationIsInProgress),
                    unread: standalone.any((item) => item.readState.unread),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 36,
              height: 36,
              child: Icon(
                Icons.chevron_right_rounded,
                size: 19,
                color: theme.secondaryActionIcon,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProjectConversationsScreen extends StatefulWidget {
  const _ProjectConversationsScreen({this.project, required this.session});

  final GatewayProject? project;
  final DeviceSession session;

  @override
  State<_ProjectConversationsScreen> createState() =>
      _ProjectConversationsScreenState();
}

class _ProjectConversationsScreenState
    extends State<_ProjectConversationsScreen> {
  int _pages = 1;

  GatewayProject? get _project {
    for (final project in widget.session.selectedProviderProjects) {
      if (project.resource == widget.project?.resource) return project;
    }
    return widget.project;
  }

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.project != null) {
        unawaited(widget.session.ensureProjectConversations(widget.project!));
      }
    });
  }

  @override
  void didUpdateWidget(_ProjectConversationsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == widget.session) return;
    oldWidget.session.removeListener(_changed);
    widget.session.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    super.dispose();
  }

  Future<void> _showMore({required bool hasLocalMore}) async {
    if (widget.session.isLoadingMoreConversations) return;
    if (_canLoadMore) {
      if (widget.project == null) {
        await widget.session.loadMoreSelectedProviderConversations();
      } else {
        await widget.session.loadMoreProjectConversations(widget.project!);
      }
      if (!mounted ||
          widget.session.connectionState != DeviceConnectionState.online ||
          widget.session.loadMoreError != null) {
        return;
      }
    } else if (!hasLocalMore) {
      return;
    }
    setState(() {
      _pages++;
    });
  }

  bool get _canLoadMore => _project == null
      ? widget.session.canLoadMoreSelectedProviderConversations
      : widget.session.canLoadMoreProjectConversations(_project!);

  List<ConversationSummary> _projectConversations() => _project == null
      ? sortRecentConversations(
          widget.session.selectedProviderStandaloneConversations,
        )
      : widget.session.conversationsForProject(_project!);

  @override
  Widget build(BuildContext context) {
    final conversations = _projectConversations();
    final requestedCount = _pages * _conversationPageSize;
    final visibleCount = requestedCount < conversations.length
        ? requestedCount
        : conversations.length;
    final hasLocalMore = visibleCount < conversations.length;
    final hasMore =
        hasLocalMore ||
        _canLoadMore ||
        widget.session.isLoadingMoreConversations;
    final selectedProvider = widget.session.selectedProvider;
    final loadError = _project == null
        ? widget.session.loadMoreError
        : widget.session.projectConversationError(_project!) ??
            widget.session.loadMoreError;
    return AppScaffold(
      appBar: AppBar(
        leadingWidth: 48,
        titleSpacing: 0,
        toolbarHeight: 64,
        title: _project == null
            ? const Text('聊天')
            : _ProjectConversationTitle(
                project: _project!,
                session: widget.session,
                provider: selectedProvider,
              ),
      ),
      body: ConversationList(
        key: const Key('project-conversation-list'),
        conversations: conversations.take(visibleCount).toList(growable: false),
        itemKey: (conversation) => Key('project-screen-conversation-${conversationRoutingKey(conversation)}',
        ),
        onTap: (current) => _openConversation(context, widget.session, current),
        onLongPress: (current) => unawaited(
          showConversationActionsSheet(
            context,
            session: widget.session,
            conversation: current,
          ),
        ),
        leading: [
          if (conversations.isEmpty && !hasMore && loadError != null)
            Card(
              key: const Key('project-conversations-error'),
              margin: EdgeInsets.zero,
              elevation: 0,
              child: Padding(
                padding: const EdgeInsets.all(AppLayout.space16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.error_outline,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        const SizedBox(width: AppLayout.space8),
                        Expanded(
                          child: Text(
                            '加载失败',
                            style: Theme.of(context).bodyEmphasis,
                          ),
                        ),
                        TextButton(
                          key: const Key('retry-project-conversations'),
                          onPressed: () {
                            final project = _project;
                            if (project != null) {
                              unawaited(
                                widget.session.ensureProjectConversations(
                                  project,
                                ),
                              );
                            } else if (selectedProvider != null) {
                              unawaited(
                                widget.session.retryProviderData(
                                  selectedProvider.id,
                                  ProviderDataKind.conversations,
                                ),
                              );
                            }
                          },
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppLayout.space4),
                    Text(loadError, style: Theme.of(context).errorText),
                  ],
                ),
              ),
            )
          else if (conversations.isEmpty && !hasMore)
            const _MessageCard(icon: Icons.forum_outlined, title: '还没有会话', message: '点击新建开始聊天。',
            ),
        ],
        trailing: [
          if (hasMore) _PaginationControl(
            buttonKey: const Key('show-more-project-screen-conversations'),
            label: '显示更多对话',
            loading: widget.session.isLoadingMoreConversations,
            error: hasLocalMore ? null : widget.session.loadMoreError,
            onPressed: () => unawaited(_showMore(hasLocalMore: hasLocalMore)),
          ),
        ],
      ),
      bottomNavigationBar: _ConversationActionsBar(
        searchKey: const Key('project-search'),
        createKey: const Key('project-new'),
        canSearch: selectedProvider != null,
        canCreate:
            selectedProvider?.isAvailable == true &&
            selectedProvider?.methods.contains('conversation.create') == true,
        onSearch: () =>
            _openSearch(context, widget.session, project: _project?.resource, standaloneOnly: _project == null,
        ),
        onCreate: selectedProvider == null
            ? null
            : () => _startConversation(
                context,
                session: widget.session,
                provider: selectedProvider,
                project: _project,
              ),
      ),
    );
  }
}

class _ProjectConversationTitle extends StatelessWidget {
  const _ProjectConversationTitle({
    required this.project,
    required this.session,
    required this.provider,
  });

  final GatewayProject project;
  final DeviceSession session;
  final GatewayProvider? provider;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: Theme.of(context).badgeSurface,
              borderRadius: BorderRadius.circular(AppLayout.subtleRadius),
            ),
            clipBehavior: Clip.antiAlias,
            alignment: Alignment.center,
            child: ProviderIcon(
              key: const Key('project-provider-icon'),
              icon: provider?.icon,
              providerIdentity: provider?.id ?? project.resource.providerId,
              size: 19,
              color: Theme.of(context).brandAccent,
              semanticLabel: provider?.displayName ?? 'Provider',
            ),
          ),
          const SizedBox(width: AppLayout.space10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  project.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
                const SizedBox(height: 1),
                Text(
                  '${session.displayDeviceName} · ${session.displaySystemLabel}',
                  key: const Key('project-device-context'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
        ],
      );
}

class _ConversationActionsBar extends StatelessWidget {
  const _ConversationActionsBar({
    required this.searchKey,
    required this.createKey,
    required this.canSearch,
    required this.canCreate,
    required this.onSearch,
    required this.onCreate,
  });

  final Key searchKey;
  final Key createKey;
  final bool canSearch;
  final bool canCreate;
  final VoidCallback onSearch;
  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = canSearch
        ? colors.onSurfaceVariant
        : colors.onSurfaceVariant.withValues(alpha: .45);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(
        AppLayout.space16,
        AppLayout.space10,
        AppLayout.space16,
        AppLayout.space12,
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              enabled: canSearch,
              label: '搜索对话',
              child: Material(
                color: theme.elevatedSurface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppLayout.fullRadius),
                  side: BorderSide(color: theme.subtleBorder),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: searchKey,
                  onTap: canSearch ? onSearch : null,
                  child: SizedBox(
                    height: AppLayout.controlHeight,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppLayout.space16,
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.search_rounded, size: 19, color: muted),
                          const SizedBox(width: AppLayout.space8),
                          Expanded(
                            child: Text(
                              '搜索对话',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: AppLayout.space10),
          FilledButton.icon(
            key: createKey,
            onPressed: canCreate ? onCreate : null,
            icon: const Icon(Icons.add_rounded, size: 19),
            label: const Text('新建'),
          ),
        ],
      ),
    );
  }
}

class _ProjectEditorDialog extends StatefulWidget {
  const _ProjectEditorDialog({
    required this.session,
    required this.provider,
    this.project,
  });

  final DeviceSession session;
  final GatewayProvider provider;
  final GatewayProject? project;

  @override
  State<_ProjectEditorDialog> createState() => _ProjectEditorDialogState();
}

class _ProjectEditorDialogState extends State<_ProjectEditorDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _rootsController;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.project?.name);
    _rootsController = TextEditingController(
      text: widget.project?.roots.map((root) => root.path).join('\n'),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _rootsController.dispose();
    super.dispose();
  }

  List<ProjectRoot> get _roots => _rootsController.text
      .split('\n')
      .map((path) => path.trim())
      .where((path) => path.isNotEmpty)
      .map((path) => ProjectRoot(path: path))
      .toList(growable: false);

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final current = widget.project;
      final result = current == null
          ? await widget.session.createProject(
              provider: widget.provider,
              name: _nameController.text,
              roots: _roots,
            )
          : await widget.session.updateProject(
              provider: widget.provider,
              project: current,
              name: _nameController.text,
              roots: _roots,
            );
      if (mounted) Navigator.of(context).pop(result);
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
        title: Text(widget.project == null ? '新建项目' : '编辑项目'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('project-name'),
                controller: _nameController,
                enabled: !_saving,
                decoration: const InputDecoration(labelText: '项目名称'),
              ),
              const SizedBox(height: AppLayout.space12),
              TextField(
                key: const Key('project-roots'),
                controller: _rootsController,
                enabled: !_saving,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: '目录（每行一个，可留空）',
                  prefixIcon: Icon(Icons.folder_outlined),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppLayout.space12),
                Text(
                  _error!,
                  style: Theme.of(context).errorText,
                ),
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
            key: const Key('confirm-project-save'),
            onPressed: _saving ? null : _save,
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

class _NewConversationDialog extends StatefulWidget {
  const _NewConversationDialog({
    required this.session,
    required this.provider,
    this.workspaceRoot,
    this.project,
  });

  final DeviceSession session;
  final GatewayProvider provider;
  final String? workspaceRoot;
  final GatewayProject? project;

  @override
  State<_NewConversationDialog> createState() =>
      _NewConversationDialogState();
}

class _NewConversationDialogState extends State<_NewConversationDialog> {
  static const _standaloneProjectKey = '';

  late final TextEditingController _titleController;
  late final TextEditingController _workspaceController;
  late String _selectedProjectKey;
  String? _permissionLevel;
  String? _reasoningEffort;
  String? _model;
  String? _workspaceMode;
  bool _creating = false;
  String? _error;

  ConversationCreateCapabilities? get _createCapabilities =>
      widget.provider.capabilities.conversationCreate;

  TurnSendCapabilities? get _selectionCapabilities =>
      _createCapabilities?.selection ?? widget.provider.capabilities.turnSend;

  bool get _supportsProjects =>
      widget.provider.methods.contains('project.list');

  List<GatewayProject> get _projects => widget.session.projects
      .where((project) => project.resource.providerId == widget.provider.id)
      .toList(growable: false);

  GatewayProject? get _selectedProject {
    if (_selectedProjectKey == _standaloneProjectKey) return null;
    for (final project in _projects) {
      if (project.key == _selectedProjectKey) return project;
    }
    return widget.project;
  }

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController();
    _workspaceController = TextEditingController(
      text: widget.workspaceRoot ??
          _newStandaloneWorkspace(widget.provider.defaultWorkspaceRoot),
    );
    _selectedProjectKey = widget.project?.key ?? _standaloneProjectKey;
    final selection = _selectionCapabilities;
    _permissionLevel = _initialChoice(selection?.accessMode);
    _reasoningEffort = _initialChoice(selection?.reasoningEffort);
    final catalog = selection?.modelCatalog;
    final modelSelection = catalog?.defaultSelection ??
        (catalog?.availableSelections.isNotEmpty == true
            ? catalog!.availableSelections.first
            : null);
    _model = catalog?.modelFor(modelSelection)?.id;
    _workspaceMode = _initialChoice(_createCapabilities?.workspaceMode);
  }

  String? _initialChoice(ProviderChoiceSet? choices) =>
      choices?.defaultId ??
      (choices?.availableOptions.isNotEmpty == true
          ? choices!.availableOptions.first.id
          : null);

  @override
  void dispose() {
    _titleController.dispose();
    _workspaceController.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_creating) return;
    final project = _selectedProject;
    if (project == null && _workspaceController.text.trim().isEmpty) {
      setState(() {
        _error = '无项目会话需要填写工作区路径';
      });
      return;
    }
    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      final conversation = await widget.session.createConversation(
        provider: widget.provider,
        title: _titleController.text,
        workspaceRoot: project == null ? _workspaceController.text : null,
        permissionLevel: _permissionLevel,
        reasoningEffort: _reasoningEffort,
        model: _model,
        workspaceMode: _workspaceMode,
        project: project,
      );
      if (mounted) Navigator.of(context).pop(conversation);
    } catch (error) {
      if (mounted) {
        setState(() {
          _creating = false;
          _error = error.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('在 ${widget.provider.displayName} 中新建会话'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_createCapabilities?.supportsTitle != false) ...[
                TextField(
                  key: const Key('new-conversation-title'),
                  controller: _titleController,
                  enabled: !_creating,
                  decoration: const InputDecoration(
                    labelText: '标题（可选）'),
                ),
                const SizedBox(height: AppLayout.space12),
              ],
              if (_supportsProjects) ...[
                DropdownButtonFormField<String>(
                  key: const Key('new-conversation-project'),
                  initialValue: _selectedProjectKey,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: '项目',
                    prefixIcon: Icon(Icons.folder_copy_outlined),
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: _standaloneProjectKey,
                      child: Text('聊天'),
                    ),
                    for (final project in _projects)
                      DropdownMenuItem(
                        value: project.key,
                        child: Text(
                          project.name,
                          overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: _creating
                      ? null
                      : (value) => setState(() {
                            _selectedProjectKey =
                                value ?? _standaloneProjectKey;
                            _error = null;
                          }),
                ),
                const SizedBox(height: AppLayout.space12),
              ],
              if (_selectedProject == null)
                TextField(
                  key: const Key('new-conversation-workspace'),
                  controller: _workspaceController,
                  enabled: !_creating,
                  decoration: const InputDecoration(
                    labelText: '工作区路径',
                    prefixIcon: Icon(Icons.folder_outlined),
                  ),
                ),
              if (_createCapabilities?.workspaceMode != null) ...[
                const SizedBox(height: AppLayout.space12),
                _choiceField(
                  key: const Key('new-conversation-workspace-mode'),
                  label: '工作区模式',
                  choices: _createCapabilities!.workspaceMode!,
                  value: _workspaceMode,
                  onChanged: (value) => setState(() {
                    _workspaceMode = value;
                  }),
                ),
              ],
              if (_selectionCapabilities?.accessMode != null) ...[
                const SizedBox(height: AppLayout.space12),
                _choiceField(
                  key: const Key('new-conversation-access-mode'),
                  label: '访问模式',
                  choices: _selectionCapabilities!.accessMode!,
                  value: _permissionLevel,
                  onChanged: (value) => setState(() {
                    _permissionLevel = value;
                  }),
                ),
              ],
              if (_selectionCapabilities?.reasoningEffort != null) ...[
                const SizedBox(height: AppLayout.space12),
                _choiceField(
                  key: const Key('new-conversation-reasoning-effort'),
                  label: '推理强度',
                  choices: _selectionCapabilities!.reasoningEffort!,
                  value: _reasoningEffort,
                  onChanged: (value) => setState(() {
                    _reasoningEffort = value;
                  }),
                ),
              ],
              if (_selectionCapabilities?.modelCatalog != null) ...[
                const SizedBox(height: AppLayout.space12),
                DropdownButtonFormField<String>(
                  key: const Key('new-conversation-model'),
                  initialValue: _model,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '模型'),
                  items: [
                    for (final selection in _selectionCapabilities!
                        .modelCatalog!
                        .availableSelections)
                      DropdownMenuItem(
                        value: _selectionCapabilities!.modelCatalog!
                            .modelFor(selection)!
                            .id,
                        child: Text(
                          _selectionCapabilities!.modelCatalog!
                              .modelFor(selection)!
                              .displayName,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _creating
                      ? null
                      : (value) => setState(() {
                            _model = value;
                          }),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: AppLayout.space12),
                Text(
                  _error!,
                  style: Theme.of(context).errorText,
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _creating ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirm-new-conversation'),
            onPressed: _creating ? null : _create,
            child: _creating
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('创建'),
          ),
        ],
      );

  Widget _choiceField({
    required Key key,
    required String label,
    required ProviderChoiceSet choices,
    required String? value,
    required ValueChanged<String?> onChanged,
  }) {
    final options = choices.availableOptions;
    return DropdownButtonFormField<String>(
      key: key,
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final option in options)
          DropdownMenuItem(
            value: option.id,
            child: Text(option.displayName, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _creating || options.length < 2 ? null : onChanged,
    );
  }
}

Future<void> _showProjectEditor(
  BuildContext context, {
  required DeviceSession session,
  required GatewayProvider provider,
  GatewayProject? project,
}) => showDialog<GatewayProject>(
  context: context,
  builder: (_) => _ProjectEditorDialog(
    session: session,
    provider: provider,
    project: project,
  ),
);

Future<void> _confirmDeleteProject(
  BuildContext context, {
  required DeviceSession session,
  required GatewayProvider provider,
  required GatewayProject project,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('删除项目？'),
      content: Text('将删除“${project.name}”的项目记录，不会删除目录中的文件。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('confirm-project-delete'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await session.deleteProject(provider: provider, project: project);
    if (context.mounted) {
      AppToast.show(
        type: AppToastType.success,
        duration: const Duration(seconds: 2),
        content: const TextSpan(text: '项目已删除'),
      );
    }
  } catch (error) {
    if (context.mounted) {
      AppToast.show(
        type: AppToastType.error,
        content: TextSpan(text: '删除项目失败：$error'),
      );
    }
  }
}

void _openSearch(
  BuildContext context,
  DeviceSession session, {
  RoutedResourceId? project,
  bool standaloneOnly = false,
}) {
  Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) =>
          ConversationSearchScreen(session: session, project: project, standaloneOnly: standaloneOnly,
      ),
    ),
  );
}

Future<void> _startConversation(
  BuildContext context, {
  required DeviceSession session,
  required GatewayProvider provider,
  String? workspaceRoot,
  GatewayProject? project,
}) async {
  final conversation = await showDialog<ConversationSummary>(
    context: context,
    builder: (_) => _NewConversationDialog(
      session: session,
      provider: provider,
      workspaceRoot: workspaceRoot,
      project: project,
    ),
  );
  if (conversation != null && context.mounted) {
    _openConversation(context, session, conversation);
  }
}

String? _newStandaloneWorkspace(String? parent) {
  final trimmed = parent?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final separator = trimmed.contains('\\') && !trimmed.contains('/') ? '\\' : '/';
  final needsSeparator = !trimmed.endsWith('/') && !trimmed.endsWith('\\');
  final sequence = _standaloneWorkspaceSequence++;
  final taskName =
      '${DateTime.now().toUtc().microsecondsSinceEpoch}-$sequence';
  return '$trimmed${needsSeparator ? separator : ''}task$separator$taskName';
}

void _openConversation(BuildContext context, DeviceSession session, ConversationSummary conversation,
) {
  Navigator.of(context).push<void>(MaterialPageRoute(settings: ConversationDetailScreen.routeSettings(session, conversation), builder: (_) => ConversationDetailScreen(session: session, conversation: conversation,
      ),
    ),
  );
}

Color _deviceStateColor(BuildContext context, DeviceSession session) {
  final theme = Theme.of(context);
  if (session.isReconnecting) return theme.semantics.warning;
  return switch (session.connectionState) {
    DeviceConnectionState.online => theme.semantics.success,
    DeviceConnectionState.connecting => theme.semantics.warning,
    DeviceConnectionState.failed => theme.colorScheme.error,
    DeviceConnectionState.offline => theme.colorScheme.outline,
  };
}

String _deviceStateLabel(DeviceConnectionState state) => switch (state) {
  DeviceConnectionState.offline => '离线',
  DeviceConnectionState.connecting => '连接中',
  DeviceConnectionState.online => '在线',
  DeviceConnectionState.failed => '连接失败',
};

String _providerStateLabel(GatewayProvider provider, DeviceConnectionState state,
) {
  if (state == DeviceConnectionState.connecting) return '连接中';
  if (state != DeviceConnectionState.online || provider.connectionStatus == 'offline') {
    return '不可用';
  }
  if (provider.connectionStatus == 'connecting' || provider.status == ProviderStatus.connecting) {
    return '连接中';
  }
  return provider.isAvailable ? '在线' : '不可用';
}
