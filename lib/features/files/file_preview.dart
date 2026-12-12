import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../../application/files/file_download.dart';
import '../../application/files/file_links.dart';
import '../../application/ports/workspace_files.dart';
import '../../ui/theme/app_markdown_theme.dart';
import '../../ui/theme/app_semantics.dart';
import 'file_actions.dart';
import 'workspace_access.dart';

enum _Intent { preview, save, share, open }

class WorkspacePreview extends StatefulWidget {
  const WorkspacePreview({
    super.key,
    required this.access,
    required this.path,
    this.actions = const FileActions(),
  });
  final WorkspaceAccess access;
  final String path;
  final FileActions actions;
  @override
  State<WorkspacePreview> createState() => _PreviewState();
}

const _textLimit = 128 * 1024;
String _size(int n) => n < 1024
    ? '$n B'
    : n < 1024 * 1024
    ? '${(n / 1024).toStringAsFixed(1)} KiB'
    : '${(n / 1048576).toStringAsFixed(1)} MiB';

Future<void> _remove(Directory dir) async {
  try {
    await dir.delete(recursive: true);
  } on FileSystemException {
    // A system viewer or the OS cache manager may still own this path.
  }
}

class _PreviewState extends State<WorkspacePreview> {
  FileDownload? _download;
  File? _complete;
  FileGrant? _info;
  String? _text;
  String? _error;
  int _received = 0;
  bool _exported = false;
  bool _performingAction = false;
  bool _cancelled = false;
  String get _name => _info?.name ?? widget.path.split('/').last;
  String get _ext => _name.split('.').last.toLowerCase();
  bool get _image => imageExtensions.contains(_ext);
  bool get _document => documentExtensions.contains(_ext);
  bool get _truncated => _text != null && _info!.size > _textLimit;
  bool get _busy => _download != null || _performingAction;

  @override
  void initState() {
    super.initState();
    _run(_Intent.preview);
  }

  @override
  void dispose() {
    _download?.cancel();
    final file = _complete;
    if (file != null) {
      if (_exported || _performingAction) {
        // The external app can open the content URI after the route is gone.
        Timer(const Duration(minutes: 30), () => _remove(file.parent));
      } else {
        unawaited(_remove(file.parent));
      }
    }
    super.dispose();
  }

  Future<Directory> _newCache() async {
    final base = await widget.actions.temporaryDirectory();
    final cache = await Directory('${base.path}/workspace-preview')
        .create(recursive: true);
    await for (final dir in cache.list(followLinks: false)) {
      if (dir is Directory &&
          DateTime.now().difference((await dir.stat()).modified) >
              const Duration(days: 1)) {
        await _remove(dir);
      }
    }
    return cache.createTemp('read-');
  }

  void _check() {
    if (!mounted || _cancelled) throw const DownloadCancelled();
    widget.access.check();
  }

  Future<void> _fetch(_Intent intent) async {
    final access = widget.access;
    final transfer = FileDownload();
    setState(() {
      _download = transfer;
      _received = 0;
    });
    FileGrant? grant;
    Directory? partial;
    try {
      await access.requireSupport();
      _check();
      final info = grant = await access.files.stat(
        access.conversation,
        widget.path,
      );
      _check();
      if (info.name.isEmpty ||
          info.name.startsWith('.') ||
          info.name.contains(RegExp(r'[/\\:\x00-\x1f]')) ||
          info.name != widget.path.split('/').last) {
        throw const FormatException('文件名不匹配');
      }
      setState(() => _info = info);
      final preview = intent == _Intent.preview;
      final text = textExtensions.contains(_ext);
      if (preview && !text && (!_image || info.size > 20 * 1024 * 1024)) return;
      final prefixOnly = preview && text && info.size > _textLimit;
      final buffer = BytesBuilder(copy: false);
      File? file;
      RandomAccessFile? sink;
      if (!prefixOnly) {
        partial = await _newCache();
        _check();
        file = File('${partial.path}/${info.name}');
        sink = await file.open(mode: FileMode.write);
      }
      try {
        await transfer.run(
          files: access.files,
          grant: info,
          prefix: prefixOnly ? _textLimit : null,
          append: (bytes) async {
            _check();
            if (preview && text) buffer.add(bytes);
            if (sink != null) await sink.writeFrom(bytes);
          },
          progress: (n) {
            if (mounted) setState(() => _received = n);
          },
        );
      } finally {
        await sink?.close();
      }
      _check();
      if (preview && text) {
        _text = utf8.decode(buffer.takeBytes(), allowMalformed: true);
      }
      _complete = file;
      partial = null;
    } finally {
      if (grant != null) {
        unawaited(
          access.files.close(grant.id).catchError((Object _) {
            // A disconnected grant also expires on the Host.
          }),
        );
      }
      if (partial != null) await _remove(partial);
      if (mounted) setState(() => _download = null);
    }
  }

  Future<void> _run(_Intent intent) async {
    if (_busy) return;
    setState(() {
      _cancelled = false;
      _error = null;
    });
    try {
      if (_complete == null) await _fetch(intent);
      _check();
      final file = _complete;
      if (file == null || intent == _Intent.preview) return;
      setState(() => _performingAction = true);
      switch (intent) {
        case _Intent.preview:
          break;
        case _Intent.save:
          final saved = await widget.actions.save(file, _name);
          if (saved && mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('已保存到手机')));
          }
        case _Intent.open:
          _exported = true;
          await widget.actions.open(file);
        case _Intent.share:
          if (!mounted) return;
          final box = context.findRenderObject() as RenderBox?;
          _exported = true;
          await widget.actions.share(
            file,
            box == null ? null : box.localToGlobal(Offset.zero) & box.size,
          );
      }
    } on DownloadCancelled {
      _error = '已取消下载';
    } catch (e) {
      _error = _performingAction && e is! FormatException
          ? '操作未完成，请重试'
          : fileError(e);
    } finally {
      if (mounted) setState(() => _performingAction = false);
    }
  }

  Widget _body() {
    final file = _complete;
    if (_download != null) {
      final size = _info?.size ?? 0;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(
                value: size == 0 ? null : _received / size,
              ),
              const SizedBox(height: 12),
              Text(
                _info == null
                    ? '正在获取文件信息'
                    : '${_size(_received)} / ${_size(size)}',
              ),
              TextButton(
                onPressed: () {
                  _cancelled = true;
                  _download?.cancel();
                },
                child: const Text('取消下载'),
              ),
            ],
          ),
        ),
      );
    }
    final text = _text;
    if (text != null) {
      final markdown = const {'md', 'markdown', 'mdx'}.contains(_ext);
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_truncated)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('仅预览前 128 KiB，可保存完整文件'),
              ),
            if (text.isEmpty)
              const Text('空文件')
            else if (markdown)
              SelectionArea(
                child: MarkdownBody(
                  data: text,
                  styleSheet: AppMarkdownTheme.style(
                    Theme.of(context),
                    Theme.of(context).textTheme.bodyMedium!,
                  ),
                  imageBuilder: (_, title, alt) => Text(alt ?? '[图片]'),
                ),
              )
            else
              SelectableText(text, style: Theme.of(context).codeText),
          ],
        ),
      );
    }
    if (file != null && _image) {
      return InteractiveViewer(
        maxScale: 5,
        child: Center(
          child: Image(
            image: ResizeImage(
              FileImage(file),
              width: 2048,
              height: 2048,
              policy: ResizeImagePolicy.fit,
            ),
            fit: BoxFit.contain,
            errorBuilder: (_, error, stack) => const Text('无法显示此图片，可保存原文件'),
          ),
        ),
      );
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _document
                  ? Icons.description_outlined
                  : Icons.insert_drive_file_outlined,
              size: 48,
            ),
            const SizedBox(height: 12),
            Text(_name, textAlign: TextAlign.center),
            if (_info != null) Text(_size(_info!.size)),
            const SizedBox(height: 16),
            if (_document && _info != null)
              FilledButton.icon(
                onPressed: _busy ? null : () => _run(_Intent.open),
                icon: const Icon(Icons.open_in_new),
                label: const Text('用系统阅读器打开'),
              ),
            if (_image && _info != null && _info!.size > 20 * 1024 * 1024)
              const Text('图片超过 20 MiB，请保存后查看'),
            if (_error != null && file == null)
              OutlinedButton(
                onPressed: () => _run(_Intent.preview),
                child: const Text('重试'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_name, overflow: TextOverflow.ellipsis),
      actions: [
        IconButton(
          tooltip: '复制电脑路径',
          onPressed: () => Clipboard.setData(ClipboardData(text: widget.path)),
          icon: const Icon(Icons.copy_outlined),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Expanded(child: _body()),
        ],
      ),
    ),
    bottomNavigationBar: _info == null || _download != null
        ? null
        : SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Wrap(
                    spacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _run(_Intent.share),
                        icon: const Icon(Icons.share_outlined),
                        label: const Text('分享'),
                      ),
                      FilledButton.icon(
                        onPressed: _busy ? null : () => _run(_Intent.save),
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('保存到手机'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
  );
}
