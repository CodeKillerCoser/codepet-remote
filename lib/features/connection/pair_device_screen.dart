import '../../ui/components/app_status_pill.dart';
import '../../ui/layout/app_layout.dart';
import '../../ui/theme/app_semantics.dart';
import '../../ui/layout/app_scaffold.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../application/pairing/pair_device.dart';
import '../../application/ports/application_log.dart';
import '../../application/ports/pairing_gateway.dart';
import '../../application/sessions/device_session.dart';
import '../../core/domain/paired_device.dart';
import '../common/identity_icons.dart';
import 'device_detail_screen.dart';

class PairDeviceScreen extends StatefulWidget {
  const PairDeviceScreen({
    super.key,
    required this.pairingService,
    required this.onPaired,
    this.discoveryService,
    this.connectedSessions = const [],
    this.onForgetDevice,
    this.initialCandidates = const [],
    this.candidateUpdates,
    this.onRefreshDiscovery,
    this.logger = const NoopApplicationLog(),
    this.onAddDemo,
  });
  final DevicePairer pairingService;
  final DiscoveredDevicePairer? discoveryService;
  final List<DeviceSession> connectedSessions;
  final Future<void> Function(DeviceSession session)? onForgetDevice;
  final List<PairingCandidate> initialCandidates;
  final Stream<PairingCandidate>? candidateUpdates;
  final Future<void> Function()? onRefreshDiscovery;
  final ApplicationLog logger;
  final Future<void> Function(PairedDevice device) onPaired;
  final Future<void> Function()? onAddDemo;
  @override State<PairDeviceScreen> createState() => _PairDeviceScreenState();
}

class _PairDeviceScreenState extends State<PairDeviceScreen> {
  bool _busy = false;
  String? _error;
  String? _qrConfirmationCode;
  bool _qrPairing = false;
  final Map<String, PairingCandidate> _hosts = {};
  final Set<DeviceSession> _listenedSessions = {};
  final Set<DeviceSession> _forgottenSessions = {};
  List<DeviceSession> get _sessions => widget.connectedSessions
      .where((session) => !_forgottenSessions.contains(session)).toList();

  Future<void> _forgetDevice(DeviceSession session) async {
    await widget.onForgetDevice!(session);
    if (!mounted) return;
    setState(() => _forgottenSessions.add(session));
    _syncSessionListeners();
  }
  StreamSubscription<PairingCandidate>? _hostSubscription;
  Timer? _pairingPoll;
  PairingAttempt? _attempt;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    for (final host in widget.initialCandidates) {
      _rememberHost(host);
    }
    _syncSessionListeners();
    _hostSubscription = widget.candidateUpdates?.listen((host) {
      if (!mounted) return;
      setState(() => _rememberHost(host));
    });
  }

  @override
  void didUpdateWidget(PairDeviceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSessionListeners();
  }

  void _syncSessionListeners() {
    final desired = _sessions.toSet();
    for (final session in _listenedSessions.difference(desired)) {
      session.removeListener(_sessionChanged);
    }
    for (final session in desired.difference(_listenedSessions)) {
      session.addListener(_sessionChanged);
    }
    _listenedSessions
      ..clear()
      ..addAll(desired);
  }

  void _sessionChanged() {
    if (mounted) setState(() {});
  }

  void _rememberHost(PairingCandidate host) {
    _hosts[host.deviceId] = host;
  }

  Future<void> _pair(String value) async {
    if (_busy || value.trim().isEmpty) return;
    setState(() { _busy = true; _error = null; _qrConfirmationCode = null; _attempt = null; _qrPairing = true; });
    try {
      final service = widget.pairingService;
      final device = service is ConfirmingDevicePairer
          ? await (service as ConfirmingDevicePairer).pairWithConfirmation(value.trim(), (code) {
              if (mounted) setState(() => _qrConfirmationCode = code);
            })
          : await service.pair(value.trim());
      await widget.onPaired(device);
    } catch (error) {
      if (mounted) setState(() { _error = error.toString(); _busy = false; });
    }
  }

  Future<void> _requestHost(
    PairingCandidate host, {
    bool enterHostCode = false,
  }) async {
    final service = widget.discoveryService;
    if (_busy || service == null) {
      return;
    }
    setState(() {
      _busy = true;
      _qrPairing = false;
      _error = null;
      _attempt = null;
    });
    try {
      final exchange = await service.request(host);
      if (!mounted) return;
      if (exchange.registration != null) {
        await widget.onPaired(exchange.registration!.device);
        return;
      }
      if (enterHostCode) {
        final enteredCode = await showDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (context) => _PairingCodeDialog(hostName: host.displayName),
        );
        if (!mounted) return;
        if (enteredCode == null) {
          setState(() => _busy = false);
          return;
        }
        if (enteredCode != exchange.attempt.confirmationCode) {
          widget.logger.warning(
            'Pairing confirmation code mismatch for device ${host.deviceId}',
          );
          setState(() {
            _busy = false;
            _error = '配对口令不匹配，请核对 Host 上显示的 6 位数字。';
          });
          return;
        }
      }
      setState(() => _attempt = exchange.attempt);
      _schedulePairingPoll();
    } catch (error) {
      if (mounted) setState(() { _error = error.toString(); _busy = false; });
    }
  }

  Future<void> _openManualPairing(
    List<PairingCandidate> discoveredHosts,
  ) async {
    if (_busy) return;
    final method = await showModalBottomSheet<_ManualPairingMethod>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => const _ManualPairingSheet(),
    );
    if (!mounted || method == null) return;
    switch (method) {
      case _ManualPairingMethod.scanQr:
        final payload = await Navigator.of(context).push<String>(
          MaterialPageRoute(builder: (context) => const _QrScannerScreen()),
        );
        if (mounted && payload != null) await _pair(payload);
      case _ManualPairingMethod.pasteQr:
        final payload = await showDialog<String>(
          context: context,
          builder: (context) => const _QrPayloadDialog(),
        );
        if (mounted && payload != null) await _pair(payload);
      case _ManualPairingMethod.enterCode:
        if (discoveredHosts.isEmpty) {
          setState(() {
            _error = '填写口令前需要先发现 Host，请确认两台设备位于同一局域网后刷新。';
          });
          return;
        }
        final host = await showModalBottomSheet<PairingCandidate>(
          context: context,
          showDragHandle: true,
          builder: (context) => _PasscodeHostPicker(hosts: discoveredHosts),
        );
        if (mounted && host != null) {
          await _requestHost(host, enterHostCode: true);
        }
    }
  }

  Future<void> _refreshDiscovery() async {
    final refresh = widget.onRefreshDiscovery;
    if (_refreshing || refresh == null) return;
    setState(() {
      _refreshing = true;
      _error = null;
      _hosts.clear();
    });
    try {
      await refresh();
    } catch (error) {
      if (mounted) setState(() => _error = '刷新失败：$error');
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  void _schedulePairingPoll() {
    _pairingPoll?.cancel();
    _pairingPoll = Timer(const Duration(seconds: 1), _pollPairingRequest);
  }

  Future<void> _pollPairingRequest() async {
    final attempt = _attempt;
    final service = widget.discoveryService;
    if (!mounted || attempt == null || service == null) return;
    try {
      final exchange = await service.refresh(attempt);
      if (!mounted) return;
      setState(() => _attempt = exchange.attempt);
      if (exchange.registration != null) {
        await widget.onPaired(exchange.registration!.device);
        return;
      }
      if (exchange.attempt.state == PairingRequestState.pending &&
          exchange.attempt.localPollDeadline.isAfter(DateTime.now().toUtc())) {
        _schedulePairingPoll();
      } else {
        widget.logger.info(
          'Pairing request ended for device ${attempt.candidate.deviceId} '
          'state=${exchange.attempt.state.name}',
        );
        setState(() {
          _busy = false;
          _error = exchange.attempt.state == PairingRequestState.rejected
              ? 'Host 已拒绝配对请求。'
              : '配对请求已过期。';
        });
      }
    } catch (error) {
      if (!mounted) return;
      if (attempt.localPollDeadline.isAfter(DateTime.now().toUtc())) {
        setState(() => _error = error.toString());
        _schedulePairingPoll();
      } else {
        setState(() {
          _busy = false;
          _error = '配对请求已过期：$error';
        });
      }
    }
  }

  @override
  void dispose() {
    for (final session in _listenedSessions) {
      session.removeListener(_sessionChanged);
    }
    _listenedSessions.clear();
    _pairingPoll?.cancel();
    unawaited(_hostSubscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeDeviceIds = _sessions
        .where((session) =>
            session.connectionState == DeviceConnectionState.online ||
            session.connectionState == DeviceConnectionState.connecting)
        .map((session) => session.device.deviceId)
        .toSet();
    final discoveredHosts = _hosts.values
        .where((host) => !activeDeviceIds.contains(host.deviceId))
        .toList(growable: false);
    return AppScaffold(
      constrainContent: false,
      appBar: AppBar(title: const Text('配对 CodePet Host')),
      body: ListView(padding: const EdgeInsets.all(AppLayout.space16), children: [
      if (_busy && _qrPairing) Padding(
        padding: const EdgeInsets.symmetric(vertical: AppLayout.space16),
        child: Column(children: [
          const CircularProgressIndicator(),
          const SizedBox(height: AppLayout.space12),
          const Text('正在配对，请在 Host 上确认此设备。'),
          if (_qrConfirmationCode != null) ...[
            const SizedBox(height: AppLayout.space8),
            Text(_qrConfirmationCode!, style: Theme.of(context).textTheme.headlineMedium),
          ],
        ]),
      ),
      if (_attempt != null) ...[
        Card(
          color: Theme.of(context).colorScheme.secondaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(AppLayout.space16),
            child: Column(children: [
              const Text('请在 Host 上确认以下配对码'),
              const SizedBox(height: AppLayout.space8),
              Text(
                _attempt!.confirmationCode,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: AppLayout.space4),
              Text(_attempt!.candidate.displayName),
            ]),
          ),
        ),
        const SizedBox(height: AppLayout.space12),
      ],
      if (_error != null) Padding(padding: const EdgeInsets.only(top: AppLayout.space12), child: Text(_error!, style: Theme.of(context).errorText)),
      const SizedBox(height: AppLayout.space4),
      Padding(
        padding: const EdgeInsets.only(left: AppLayout.space4),
        child: Text(
          '已连接设备',
          key: const Key('connected-devices-title'),
          style: Theme.of(context).sectionHeader,
        ),
      ),
      const SizedBox(height: AppLayout.space8),
      _ConnectedDevicesCard(
        sessions: _sessions,
        onForgetDevice: widget.onForgetDevice == null ? null : _forgetDevice,
      ),
      const SizedBox(height: AppLayout.space24),
      Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: AppLayout.space4),
              child: Text(
                '发现的设备',
                key: const Key('discovered-devices-title'),
                style: Theme.of(context).sectionHeader,
              ),
            ),
          ),
          IconButton(
            key: const Key('refresh-discovered-devices'),
            tooltip: '刷新局域网设备',
            onPressed: widget.onRefreshDiscovery == null || _refreshing
                ? null
                : _refreshDiscovery,
            icon: _refreshing
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 20),
          ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.only(left: AppLayout.space4),
        child: Text(
          '同一局域网内的 Host 会自动出现在这里',
          style: Theme.of(context).mutedCaption,
        ),
      ),
      const SizedBox(height: AppLayout.space10),
      if (discoveredHosts.isEmpty)
        const _EmptyDiscovery()
      else
        for (final host in discoveredHosts)
          Padding(
            padding: const EdgeInsets.only(bottom: AppLayout.space8),
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppLayout.space14,
                  vertical: AppLayout.space12,
                ),
                child: Row(
                  children: [
                    const AppIconBadge(icon: Icons.computer_outlined),
                    const SizedBox(width: AppLayout.space12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            host.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).titleRegular,
                          ),
                          const SizedBox(height: AppLayout.space2),
                          Text(
                            host.hostInitiated
                                ? 'Host 正在请求配对'
                                : '${host.host}:${host.port}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: host.hostInitiated
                                ? Theme.of(context).mutedCaption
                                : Theme.of(context).pathText,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppLayout.space12),
                    FilledButton(
                      onPressed: _busy ? null : () => _requestHost(host),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 38),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppLayout.space16,
                          vertical: AppLayout.space8,
                        ),
                      ),
                      child: Text(
                        _sessions.any(
                          (session) =>
                              session.device.deviceId == host.deviceId,
                        )
                            ? '重新配对'
                            : '连接',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      const SizedBox(height: AppLayout.space20),
      OutlinedButton.icon(
        key: const Key('manual-add-device'),
        onPressed: _busy ? null : () => _openManualPairing(discoveredHosts),
        icon: const Icon(Icons.add_link_rounded, size: 19),
        label: const Text('手动添加设备'),
      ),
      const SizedBox(height: AppLayout.space8),
      Text(
        '扫码、粘贴二维码内容或输入 Host 配对口令',
        textAlign: TextAlign.center,
        style: Theme.of(context).mutedCaption,
      ),
      const SizedBox(height: AppLayout.space24),
    ]),
    );
  }
}

enum _ManualPairingMethod { scanQr, pasteQr, enterCode }

class _ManualPairingSheet extends StatelessWidget {
  const _ManualPairingSheet();

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: AppLayout.selectionSheetPadding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('手动添加设备', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppLayout.space6),
              Text(
                '选择一种配对方式。相机只会在扫码页面中启用。',
                style: Theme.of(context).mutedText,
              ),
              const SizedBox(height: AppLayout.space12),
              ListTile(
                key: const Key('manual-scan-qr'),
                leading: const AppIconBadge(icon: Icons.qr_code_scanner_rounded),
                title: const Text('扫描二维码'),
                subtitle: const Text('扫描 Host 显示的配对二维码'),
                trailing: const Icon(Icons.chevron_right_rounded, size: 19),
                onTap: () => Navigator.pop(context, _ManualPairingMethod.scanQr),
              ),
              ListTile(
                key: const Key('manual-paste-qr'),
                leading: const AppIconBadge(icon: Icons.content_paste_rounded),
                title: const Text('粘贴二维码内容'),
                subtitle: const Text('适用于已复制的完整配对 JSON'),
                trailing: const Icon(Icons.chevron_right_rounded, size: 19),
                onTap: () => Navigator.pop(context, _ManualPairingMethod.pasteQr),
              ),
              ListTile(
                key: const Key('manual-enter-code'),
                leading: const AppIconBadge(icon: Icons.pin_outlined),
                title: const Text('填写配对口令'),
                subtitle: const Text('选择发现到的 Host，再输入其显示的 6 位数字'),
                trailing: const Icon(Icons.chevron_right_rounded, size: 19),
                onTap: () => Navigator.pop(context, _ManualPairingMethod.enterCode),
              ),
            ],
          ),
        ),
      );
}

class _QrScannerScreen extends StatefulWidget {
  const _QrScannerScreen();

  @override
  State<_QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<_QrScannerScreen> {
  final MobileScannerController _scanner = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  bool _resolved = false;

  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
      constrainContent: false,
        appBar: AppBar(title: const Text('扫描配对二维码')),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AppLayout.space16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('将 Host 显示的配对二维码放入取景框'),
                const SizedBox(height: AppLayout.space16),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppLayout.bubbleRadius),
                    child: MobileScanner(
                      key: const Key('manual-qr-scanner'),
                      controller: _scanner,
                      onDetect: (capture) {
                        final value = capture.barcodes.firstOrNull?.rawValue;
                        if (_resolved || value == null) return;
                        _resolved = true;
                        Navigator.pop(context, value);
                      },
                      errorBuilder: (context, error) => Center(
                        child: Text(
                          '无法使用相机：$error',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class _QrPayloadDialog extends StatefulWidget {
  const _QrPayloadDialog();

  @override
  State<_QrPayloadDialog> createState() => _QrPayloadDialogState();
}

class _QrPayloadDialogState extends State<_QrPayloadDialog> {
  final TextEditingController _payload = TextEditingController();

  @override
  void dispose() {
    _payload.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('粘贴二维码内容'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('内容仍会经过证书 pin、身份和 endpoint 校验。'),
              const SizedBox(height: AppLayout.space12),
              TextField(
                key: const Key('qr-json-field'),
                controller: _payload,
                minLines: 4,
                maxLines: 8,
                autocorrect: false,
                decoration: const InputDecoration(
                  hintText: '{"version":1,...}',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('pair-json-button'),
            onPressed: () {
              final value = _payload.text.trim();
              if (value.isNotEmpty) Navigator.pop(context, value);
            },
            child: const Text('验证并配对'),
          ),
        ],
      );
}

class _PasscodeHostPicker extends StatelessWidget {
  const _PasscodeHostPicker({required this.hosts});

  final List<PairingCandidate> hosts;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: AppLayout.selectionSheetPadding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('选择 Host', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppLayout.space8),
              const Text('选择后，Host 会弹出本次配对使用的 6 位口令。'),
              const SizedBox(height: AppLayout.space12),
              for (final host in hosts)
                ListTile(
                  key: Key('manual-passcode-host-${host.deviceId}'),
                  leading: const Icon(Icons.computer_outlined),
                  title: Text(host.displayName),
                  subtitle: Text('${host.host}:${host.port}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(context, host),
                ),
            ],
          ),
        ),
      );
}

class _PairingCodeDialog extends StatefulWidget {
  const _PairingCodeDialog({required this.hostName});

  final String hostName;

  @override
  State<_PairingCodeDialog> createState() => _PairingCodeDialogState();
}

class _PairingCodeDialogState extends State<_PairingCodeDialog> {
  final TextEditingController _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('填写配对口令'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('请输入 ${widget.hostName} 上显示的 6 位数字。'),
            const SizedBox(height: AppLayout.space12),
            TextField(
              key: const Key('pairing-code-field'),
              controller: _code,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: '配对口令',
                hintText: '000000',
                border: OutlineInputBorder(),
              ),
            ),
            const Text('输入后仍需在 Host 上确认接受。'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirm-pairing-code'),
            onPressed: () {
              final value = _code.text;
              if (value.length == 6) Navigator.pop(context, value);
            },
            child: const Text('确认'),
          ),
        ],
      );
}

class _ConnectedDevicesCard extends StatelessWidget {
  const _ConnectedDevicesCard({required this.sessions, this.onForgetDevice});

  final List<DeviceSession> sessions;
  final Future<void> Function(DeviceSession session)? onForgetDevice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: sessions.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppLayout.space16,
                vertical: AppLayout.space24,
              ),
              child: Center(
                child: Text('暂无已连接设备', style: theme.mutedText),
              ),
            )
          : Column(
              children: [
                for (var index = 0; index < sessions.length; index++) ...[
                  if (index > 0)
                    const Padding(
                      padding: EdgeInsets.only(left: AppLayout.space16),
                      child: Divider(),
                    ),
                  _ConnectedDeviceRow(
                    session: sessions[index],
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => DeviceDetailScreen(
                          session: sessions[index],
                          onForgetDevice: onForgetDevice,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

class _ConnectedDeviceRow extends StatelessWidget {
  const _ConnectedDeviceRow({required this.session, required this.onTap});

  final DeviceSession session;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final descriptor = session.device.descriptor;
    final system = descriptor == null
        ? '未知'
        : '${descriptor.operatingSystem} ${descriptor.systemVersion}'.trim();
    final state = session.connectionState;
    final statusColor = _connectionColor(context, state);
    return InkWell(
      key: Key('connected-device-${session.device.deviceId}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppLayout.space14,
          vertical: AppLayout.space12,
        ),
        child: Row(
          children: [
            AppIconBadge(icon: operatingSystemIconData(system)),
            const SizedBox(width: AppLayout.space12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    session.device.effectiveName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.titleRegular,
                  ),
                  const SizedBox(height: AppLayout.space2),
                  Text(
                    system,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.mutedCaption,
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppLayout.space10),
            AppStatusPill(
              label: _connectionLabel(state),
              color: statusColor,
              compact: true,
            ),
            const SizedBox(width: AppLayout.space4),
            Icon(
              Icons.chevron_right_rounded,
              size: 19,
              color: theme.secondaryActionIcon,
            ),
          ],
        ),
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

class _EmptyDiscovery extends StatelessWidget {
  const _EmptyDiscovery();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppLayout.space16,
        vertical: AppLayout.space24,
      ),
      child: Column(
        children: [
          const AppIconBadge(
            icon: Icons.radar_rounded,
            size: 44,
            iconSize: 22,
            radius: AppLayout.radius,
          ),
          const SizedBox(height: AppLayout.space10),
          Text('暂未发现可配对设备', style: theme.bodyEmphasis),
          const SizedBox(height: AppLayout.space4),
          Text(
            '请确认 Host 与此设备位于同一局域网',
            textAlign: TextAlign.center,
            style: theme.mutedCaption,
          ),
        ],
      ),
    );
  }
}

String _connectionLabel(DeviceConnectionState state) => switch (state) {
      DeviceConnectionState.online => '在线',
      DeviceConnectionState.connecting => '连接中',
      DeviceConnectionState.failed => '连接失败',
      DeviceConnectionState.offline => '离线',
    };
