import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/sessions/device_session.dart';
import '../../ui/components/app_status_pill.dart';
import '../../ui/components/app_surface.dart';
import '../../ui/layout/app_layout.dart';
import '../../ui/theme/app_semantics.dart';

class DeviceConnectionNotice extends StatefulWidget {
  const DeviceConnectionNotice({
    super.key,
    required this.session,
    this.showReconnectAction = true,
    this.compact = false,
  });

  final DeviceSession session;
  final bool showReconnectAction;
  final bool compact;

  static bool shouldShow(
    DeviceSession session, {
    bool includeConnecting = false,
  }) =>
      session.connectionState == DeviceConnectionState.offline ||
      session.connectionState == DeviceConnectionState.failed ||
      includeConnecting &&
          session.connectionState == DeviceConnectionState.connecting;

  @override
  State<DeviceConnectionNotice> createState() =>
      _DeviceConnectionNoticeState();
}

class _DeviceConnectionNoticeState extends State<DeviceConnectionNotice> {
  bool _reconnectAttempted = false;

  DeviceSession get session => widget.session;

  @override
  void didUpdateWidget(DeviceConnectionNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      _reconnectAttempted = false;
    }
  }

  Future<void> _reconnect(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _reconnectAttempted = true;
    });
    await session.connect();
    final connected = session.connectionState == DeviceConnectionState.online;
    final error = session.error?.trim();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            connected
                ? '设备已重新连接'
                : error?.isNotEmpty == true
                    ? '重新连接失败：$error'
                    : '重新连接失败，请稍后重试',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final failed = session.connectionState == DeviceConnectionState.failed;
    final connecting =
        session.connectionState == DeviceConnectionState.connecting;
    final reconnecting = session.isReconnecting;

    final title = connecting
        ? reconnecting
            ? '正在重新连接设备'
            : '正在连接设备'
        : failed && _reconnectAttempted
            ? '重新连接失败'
            : '设备连接已断开';
    final detail = connecting
        ? reconnecting
            ? '连接已中断，正在尝试恢复连接，请稍候。'
            : '正在尝试恢复连接，请稍候。'
        : failed && session.error?.trim().isNotEmpty == true
            ? session.error!
            : widget.showReconnectAction
                ? '请重新连接设备后继续。'
                : '请前往设备详情重新连接。';
    final tone = failed
        ? colors.error
        : connecting
            ? theme.semantics.warning
            : colors.onSurfaceVariant;
    final surfaceColor = failed ? theme.errorSurface : theme.elevatedSurface;
    final borderColor = failed ? theme.errorBorder : theme.subtleBorder;

    if (widget.compact) {
      return AppSurface(
        key: const Key('device-connection-notice'),
        color: surfaceColor,
        borderColor: borderColor,
        radius: AppLayout.radius,
        padding: const EdgeInsets.symmetric(
          horizontal: AppLayout.space12,
          vertical: AppLayout.space10,
        ),
        child: Row(
          children: [
            if (connecting)
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                failed ? Icons.cloud_off_outlined : Icons.link_off_outlined,
                size: 18,
                color: tone,
              ),
            const SizedBox(width: AppLayout.space10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: failed ? colors.onErrorContainer : colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: AppLayout.space2),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: failed
                          ? colors.onErrorContainer
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (widget.showReconnectAction) ...[
              const SizedBox(width: AppLayout.space8),
              _ReconnectPill(
                connecting: connecting,
                reconnecting: reconnecting,
                compact: true,
                onPressed: connecting ? null : () => unawaited(_reconnect(context)),
              ),
            ],
          ],
        ),
      );
    }

    return AppSurface(
      key: const Key('device-connection-notice'),
      color: surfaceColor,
      borderColor: borderColor,
      padding: const EdgeInsets.all(AppLayout.space14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (connecting)
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: theme.statusPillBackground(tone),
                    borderRadius: BorderRadius.circular(AppLayout.compactRadius),
                  ),
                  alignment: Alignment.center,
                  child: const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                AppIconBadge(
                  icon: failed
                      ? Icons.cloud_off_outlined
                      : Icons.link_off_outlined,
                  size: 34,
                  iconSize: 18,
                  color: tone,
                  backgroundColor: theme.statusPillBackground(tone),
                ),
              const SizedBox(width: AppLayout.space12),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: failed ? colors.onErrorContainer : colors.onSurface,
                  ),
                ),
              ),
              if (widget.showReconnectAction) ...[
                const SizedBox(width: AppLayout.space8),
                _ReconnectPill(
                  connecting: connecting,
                  reconnecting: reconnecting,
                  compact: false,
                  onPressed:
                      connecting ? null : () => unawaited(_reconnect(context)),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppLayout.space8),
          Text(
            detail,
            style: theme.textTheme.bodySmall?.copyWith(
              color: failed
                  ? colors.onErrorContainer
                  : colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReconnectPill extends StatelessWidget {
  const _ReconnectPill({
    required this.connecting,
    required this.reconnecting,
    required this.compact,
    required this.onPressed,
  });

  final bool connecting;
  final bool reconnecting;
  final bool compact;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = connecting
        ? reconnecting
            ? '重新连接中'
            : '连接中'
        : '重新连接';
    return TextButton.icon(
      key: const Key('device-connection-reconnect'),
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: theme.elevatedSurface,
        foregroundColor: theme.colorScheme.onSurface,
        side: BorderSide(color: theme.subtleBorder),
        minimumSize: Size(0, compact ? 34 : 36),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? AppLayout.space10 : AppLayout.space12,
          vertical: AppLayout.space4,
        ),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: theme.pillLabel,
      ),
      icon: connecting
          ? const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh_rounded, size: 16),
      label: Text(label),
    );
  }
}
