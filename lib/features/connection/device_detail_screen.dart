import '../../ui/components/app_status_pill.dart';
import '../../ui/layout/app_layout.dart';
import '../../ui/layout/app_scaffold.dart';
import '../../ui/theme/app_semantics.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../application/sessions/device_session.dart';
import '../../core/domain/models.dart';
import '../../core/domain/paired_device.dart';
import '../common/identity_icons.dart';
import 'connection_traffic_view.dart';
import 'device_connection_notice.dart';

class DeviceDetailScreen extends StatefulWidget {
  const DeviceDetailScreen({
    super.key,
    required this.session,
    this.onForgetDevice,
  });

  final DeviceSession session;
  final Future<void> Function(DeviceSession session)? onForgetDevice;

  @override
  State<DeviceDetailScreen> createState() => _DeviceDetailScreenState();
}

class _DeviceDetailScreenState extends State<DeviceDetailScreen> {
  bool _forgetting = false;

  Future<void> _forget() async {
    if (_forgetting) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('忘记设备？'),
        content: const Text(
          '将删除本机保存的配对信息并断开连接，再次连接需要重新配对。Host 不可达时，请在 Host 端撤销访问权限。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirm-forget-device'),
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: const Text('忘记设备'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _forgetting = true);
    try {
      await widget.onForgetDevice!(widget.session);
      if (!mounted) return;
      Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('忘记设备失败，请重试')),
      );
    } finally {
      if (mounted) setState(() => _forgetting = false);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_changed);
  }

  @override
  void didUpdateWidget(DeviceDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == widget.session) return;
    oldWidget.session.removeListener(_changed);
    widget.session.addListener(_changed);
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = widget.session;
    final descriptor = session.device.descriptor;
    final providers = session.handshake?.providers ?? const <GatewayProvider>[];
    final connecting =
        session.connectionState == DeviceConnectionState.connecting;
    final online = session.connectionState == DeviceConnectionState.online;
    final osName = descriptor?.operatingSystem ?? '未知';
    final osVersion = descriptor?.systemVersion ?? '未知';
    final stateColor = _connectionColor(context, session.connectionState);
    return AppScaffold(
      appBar: AppBar(title: const Text('设备详情')),
      body: ListView(
        key: const Key('device-detail'),
        padding: const EdgeInsets.all(AppLayout.space16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppLayout.space16),
              child: Row(
                children: [
                  AppIconBadge(
                    icon: operatingSystemIconData(osName),
                    size: AppLayout.heroIconBadgeSize,
                    iconSize: 24,
                    radius: AppLayout.radius,
                  ),
                  const SizedBox(width: AppLayout.space14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          session.device.effectiveName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.titleStrong,
                        ),
                        const SizedBox(height: AppLayout.space4),
                        Text(
                          '$osName · $osVersion',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.mutedCaption,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppLayout.space10),
                  AppStatusPill(
                    label: _connectionLabel(session.connectionState),
                    color: stateColor,
                  ),
                ],
              ),
            ),
          ),
          if (DeviceConnectionNotice.shouldShow(session)) ...[
            const SizedBox(height: AppLayout.space12),
            DeviceConnectionNotice(
              session: session,
              showReconnectAction: false,
            ),
          ],
          const SizedBox(height: AppLayout.space12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const Key('device-reconnect'),
                  onPressed: connecting || _forgetting
                      ? null
                      : () => unawaited(session.connect()),
                  icon: connecting
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(connecting ? '连接中' : '重新连接'),
                ),
              ),
              const SizedBox(width: AppLayout.space10),
              OutlinedButton.icon(
                key: const Key('device-disconnect'),
                onPressed: online && !_forgetting
                    ? () => unawaited(session.disconnect())
                    : null,
                icon: const Icon(Icons.link_off_rounded, size: 18),
                label: const Text('断开连接'),
              ),
            ],
          ),
          if (widget.onForgetDevice != null &&
              session.device.connectionKind ==
                  DeviceConnectionKind.pairedGateway) ...[
            const SizedBox(height: AppLayout.space8),
            Align(
              alignment: Alignment.center,
              child: TextButton.icon(
                key: const Key('forget-device'),
                onPressed: _forgetting ? null : _forget,
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: Text(_forgetting ? '正在忘记设备…' : '忘记设备'),
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.error,
                ),
              ),
            ),
          ],
          const SizedBox(height: AppLayout.space20),
          Padding(
            padding: const EdgeInsets.only(left: AppLayout.space4),
            child: Text('设备信息', style: theme.sectionHeader),
          ),
          const SizedBox(height: AppLayout.space8),
          _DetailCard(
            children: [
              _DetailRow(
                label: '名称',
                value: descriptor?.deviceName ?? session.device.displayName,
              ),
              _DetailRow(label: '系统', value: osName),
              _DetailRow(label: '系统版本', value: osVersion),
              _DetailRow(
                label: '连接状态',
                value: _connectionLabel(session.connectionState),
              ),
              ConnectionTrafficView(read: () => session.connectionTraffic),
            ],
          ),
          const SizedBox(height: AppLayout.space24),
          Padding(
            padding: const EdgeInsets.only(left: AppLayout.space4),
            child: Text('Provider', style: theme.sectionHeader),
          ),
          const SizedBox(height: AppLayout.space8),
          if (providers.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppLayout.space16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('暂无 Provider 信息', style: theme.bodyEmphasis),
                    const SizedBox(height: AppLayout.space4),
                    Text(
                      '连接设备后，握手返回的 Provider 信息会显示在这里。',
                      style: theme.mutedCaption,
                    ),
                  ],
                ),
              ),
            )
          else
            for (final provider in providers) ...[
              _ProviderDetailCard(provider: provider),
              const SizedBox(height: AppLayout.space10),
            ],
          const SizedBox(height: AppLayout.space24),
        ],
      ),
    );
  }
}

class _ProviderDetailCard extends StatelessWidget {
  const _ProviderDetailCard({required this.provider});

  final GatewayProvider provider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusColor = switch (provider.status) {
      ProviderStatus.ready => theme.semantics.success,
      ProviderStatus.connecting => theme.semantics.warning,
      ProviderStatus.unknown || ProviderStatus.stopped => theme.colorScheme.outline,
      ProviderStatus.unavailable || ProviderStatus.error => theme.colorScheme.error,
    };
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppLayout.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: AppLayout.iconBadgeSize,
                  height: AppLayout.iconBadgeSize,
                  decoration: BoxDecoration(
                    color: theme.badgeSurface,
                    borderRadius: BorderRadius.circular(
                      AppLayout.compactRadius,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: ProviderIcon(
                    icon: provider.icon,
                    providerIdentity: provider.id,
                    size: 20,
                    semanticLabel: provider.displayName,
                  ),
                ),
                const SizedBox(width: AppLayout.space12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(provider.displayName, style: theme.titleRegular),
                      const SizedBox(height: AppLayout.space2),
                      Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: statusColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: AppLayout.space6),
                          Flexible(
                            child: Text(
                              '${provider.connectionLabel} · ${_providerStatusLabel(provider.status)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.mutedCaption,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            ProviderDetails(provider: provider),
          ],
        ),
      ),
    );
  }
}

/// Shared provider fields for device settings and the home disclosure.
class ProviderDetails extends StatelessWidget {
  const ProviderDetails({super.key, required this.provider});

  final GatewayProvider provider;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _DetailRow(label: '版本', value: provider.runtimeVersion ?? '未提供'),
      _DetailRow(
        label: '路径',
        value: provider.executablePath ?? '未提供',
        monospace: provider.executablePath != null,
      ),
      _DetailRow(
        label: '登录状态',
        value: provider.authenticationDisplayText ??
            provider.authenticationStatus ??
            '未提供',
      ),
      _DetailRow(label: '用量', value: provider.usageDisplayText ?? '未提供'),
      if (provider.usageDetails.isNotEmpty)
        ExpansionTile(
          key: Key('provider-usage-details-${provider.id}'),
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          title: const Text('原始用量数据'),
          subtitle: const Text('协议透传，Remote 不解析其含义'),
          children: [
            for (final detail in provider.usageDetails)
              SelectableText(
                const JsonEncoder.withIndent('  ').convert(detail),
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
    ],
  );
}

class _DetailCard extends StatelessWidget {
  const _DetailCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(
        AppLayout.space16,
        AppLayout.space14,
        AppLayout.space16,
        AppLayout.space6,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    ),
  );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
    this.monospace = false,
  });

  final String label;
  final String value;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppLayout.space10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(label, style: theme.mutedText),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: monospace ? theme.codeText : null,
            ),
          ),
        ],
      ),
    );
  }
}

Color _connectionColor(BuildContext context, DeviceConnectionState state) {
  final theme = Theme.of(context);
  return switch (state) {
    DeviceConnectionState.online => theme.semantics.success,
    DeviceConnectionState.connecting => theme.semantics.warning,
    DeviceConnectionState.failed => theme.colorScheme.error,
    DeviceConnectionState.offline => theme.colorScheme.outline,
  };
}

String _connectionLabel(DeviceConnectionState state) => switch (state) {
  DeviceConnectionState.online => '在线',
  DeviceConnectionState.connecting => '连接中',
  DeviceConnectionState.offline => '离线',
  DeviceConnectionState.failed => '连接失败',
};

String _providerStatusLabel(ProviderStatus status) => switch (status) {
  ProviderStatus.unknown => '状态未知',
  ProviderStatus.connecting => '连接中',
  ProviderStatus.ready => '可用',
  ProviderStatus.stopped => '已停止',
  ProviderStatus.unavailable => '不可用',
  ProviderStatus.error => '错误',
};
