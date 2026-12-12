import 'package:flutter/material.dart';

import '../../application/ports/workspace_files.dart';
import 'workspace_access.dart';
import 'file_preview.dart';
export 'workspace_access.dart' show WorkspaceAccess;

extension WorkspaceNavigation on WorkspaceAccess {
  void preview(BuildContext context, String path) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WorkspacePreview(access: this, path: path),
      ),
    );
  }
}

class WorkspaceScope extends InheritedWidget {
  const WorkspaceScope({super.key, required this.access, required super.child});
  final WorkspaceAccess? access;
  static WorkspaceAccess? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspaceScope>()?.access;
  @override
  bool updateShouldNotify(WorkspaceScope oldWidget) =>
      access != oldWidget.access;
}

class WorkspaceBrowser extends StatefulWidget {
  const WorkspaceBrowser({super.key, required this.access, this.path = '.'});
  final WorkspaceAccess access;
  final String path;
  @override
  State<WorkspaceBrowser> createState() => _BrowserState();
}

class _BrowserState extends State<WorkspaceBrowser> {
  final _entries = <WorkspaceEntry>[];
  bool _more = true;
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool refresh = false}) async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
      if (refresh) {
        _entries.clear();
        _more = true;
      }
    });
    try {
      final access = widget.access;
      if (_entries.isEmpty) await access.requireSupport();
      access.check();
      final page = await access.files.list(
        access.conversation,
        widget.path,
        _entries.length,
      );
      access.check();
      if (!mounted) return;
      _entries.addAll(page.entries);
      _more = page.hasMore && page.entries.isNotEmpty;
    } catch (e) {
      _error = fileError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final root = widget.path == '.';
    return Scaffold(
      appBar: AppBar(
        title: Text(
          root ? '工作区文件' : widget.path.split('/').last,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: '刷新目录',
            onPressed: _busy ? null : () => _load(refresh: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView.builder(
          itemCount: _entries.length + 1,
          itemBuilder: (context, index) {
            if (index == _entries.length) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: _busy
                      ? const CircularProgressIndicator()
                      : _error != null
                      ? Column(
                          children: [
                            Text(_error!),
                            TextButton(
                              onPressed: _load,
                              child: const Text('重试'),
                            ),
                          ],
                        )
                      : _more
                      ? OutlinedButton(
                          onPressed: _load,
                          child: const Text('加载更多'),
                        )
                      : _entries.isEmpty
                      ? const Text('此目录没有可查看的文件')
                      : const SizedBox.shrink(),
                ),
              );
            }
            final entry = _entries[index];
            final path = root ? entry.name : '${widget.path}/${entry.name}';
            return ListTile(
              leading: Icon(
                entry.directory
                    ? Icons.folder_outlined
                    : Icons.insert_drive_file_outlined,
              ),
              title: Text(
                entry.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: entry.directory
                  ? const Icon(Icons.chevron_right)
                  : null,
              onTap: () {
                if (entry.directory) {
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          WorkspaceBrowser(access: widget.access, path: path),
                    ),
                  );
                } else {
                  widget.access.preview(context, path);
                }
              },
            );
          },
        ),
      ),
    );
  }
}
