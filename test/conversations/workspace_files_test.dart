import 'dart:async';

import 'package:codepet_remote/application/conversations/conversation_timeline.dart';
import 'package:codepet_remote/application/files/file_download.dart';
import 'package:codepet_remote/application/files/file_links.dart';
import 'package:codepet_remote/application/ports/workspace_files.dart';
import 'package:codepet_remote/core/domain/models.dart';
import 'package:codepet_remote/features/conversations/widgets/conversation_timeline_view.dart';
import 'package:codepet_remote/features/files/workspace_browser.dart';
import 'package:codepet_remote/features/files/file_preview.dart';
import 'package:codepet_remote/ui/input_focus_observer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const route = RoutedResourceId(providerId: 'codex', nativeResourceId: 'chat');

class Files implements WorkspaceFiles {
  int size = 10 * 1024 * 1024;
  bool support = true;
  bool corrupt = false;
  final reads = <(int, int)>[];
  final stats = <String>[];
  final closed = <String>[];
  Completer<void>? gate;
  @override
  Future<bool> supported() async => support;
  @override
  Future<void> close(String id) async {
    closed.add(id);
  }

  @override
  Future<FileGrant> stat(RoutedResourceId conversation, String path) async {
    expect(conversation, route);
    stats.add(path);
    return (name: path.split('/').last, id: 'grant', size: size);
  }

  @override
  Future<DirectoryPage> list(
    RoutedResourceId conversation,
    String path,
    int offset,
  ) async => (entries: [(name: '报告.pdf', directory: false)], hasMore: false);
  @override
  Future<FileChunk> read(String id, int offset, int length) async {
    reads.add((offset, length));
    await gate?.future;
    final n = (size - offset).clamp(0, length);
    return (
      bytes: Uint8List(n),
      bytesRead: n,
      eof: corrupt || offset + n == size,
    );
  }
}

void main() {
  late Files files;
  late WorkspaceAccess access;
  setUp(() {
    files = Files();
    access = WorkspaceAccess(files, route, () => true);
  });
  test(
    'recognizes Orca-style candidates, file URIs and source locations only',
    () {
      expect(
        workspaceLink('file:///C:/Project/a%20b.pdf'),
        'C:/Project/a b.pdf',
      );
      expect(
        workspaceLink(r'C:\Project\main.dart:42:3'),
        'C:/Project/main.dart',
      );
      expect(workspaceLink('/work/demo.dart#L42'), '/work/demo.dart');
      for (final bad in [
        'https://example.com/a.md',
        'data:image/png;base64,AAAA',
        'file://server/a',
        'javascript:foo',
        '//server/file',
        '../key',
        'a/%2e%2e/x',
      ]) {
        expect(workspaceLink(bad), isNull, reason: bad);
      }
      expect(
        messageFilePaths(
          '输出：`reports/a b.pdf` 和 ./build/app.apk。 [网页](https://example.com/report.pdf) https://a.com/x.txt v2.1',
        ).toList(),
        ['reports/a b.pdf', './build/app.apk'],
      );
    },
  );
  test(
    '10 MiB is sequential, validates EOF and reports exact progress',
    () async {
      var count = 0;
      await FileDownload().run(
        files: files,
        grant: await files.stat(route, 'a'),
        append: (bytes) async {
          count += bytes.length;
        },
        progress: (n) => expect(n, count),
      );
      expect(count, files.size);
      expect(files.reads.length, 27);
      expect(files.reads.last, (26 * 384 * 1024, 256 * 1024));
    },
  );
  test('validates empty files, short prefixes and early EOF', () async {
    Future<void> run() async => FileDownload().run(
      files: files,
      grant: await files.stat(route, 'a'),
      append: (_) async {},
      progress: (_) {},
      prefix: 128 * 1024,
    );
    await run();
    expect(files.reads.single, (0, 128 * 1024));
    files.corrupt = true;
    await expectLater(run(), throwsFormatException);
    files.size = 0;
    await run();
    expect(files.reads.last, (0, 1));
  });
  test('cancel during network read discards late bytes', () async {
    final d = FileDownload();
    files.gate = Completer();
    final pending = d.run(
      files: files,
      grant: await files.stat(route, 'a'),
      append: (_) async => fail('wrote late bytes'),
      progress: (_) => fail('late progress'),
    );
    d.cancel();
    files.gate!.complete();
    await expectLater(pending, throwsA(isA<DownloadCancelled>()));
    expect(files.reads, hasLength(1));
  });
  testWidgets('return from a linked image never reopens the keyboard', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [InputFocusObserver()],
        home: Scaffold(
          body: Column(children: [
            WorkspaceScope(
              access: access,
              child: const ConversationTimelineBlockView(
                block: AssistantMessageBlock(
                  id: 'image',
                  turnId: 't',
                  sourceItemIds: ['image'],
                  isStreaming: false,
                  text: '[查看图片](docs/image.png)',
                ),
              ),
            ),
            TextField(focusNode: focus),
          ]),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'draft');
    await tester.pumpAndSettle();
    tester.testTextInput.hide();
    tester.testTextInput.log.clear();
    await tester.tap(find.text('查看图片', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.byType(WorkspacePreview), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('draft'), findsOneWidget);
    expect(focus.hasFocus, isFalse);
    expect(tester.testTextInput.log.map((m) => m.method), isNot(contains('TextInput.show')));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets(
    'file candidates do not fetch until tapped and PDF stays lazy on narrow screens',
    (tester) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkspaceScope(
              access: access,
              child: const ConversationTimelineBlockView(
                block: AssistantMessageBlock(
                  id: 'a',
                  turnId: 't',
                  sourceItemIds: ['a'],
                  isStreaming: false,
                  text: '[查看报告](docs/report.pdf)\n\n`docs/other.xlsx`',
                  attachments: [
                    GatewayMessageContent(
                      id: 'file',
                      kind: 'resource-link',
                      name: '图表',
                      uri: 'file:///work/a.png',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(files.stats, isEmpty);
      expect(find.text('other.xlsx'), findsOneWidget);
      expect(find.text('图表'), findsOneWidget);
      await tester.tap(find.text('查看报告', findRichText: true));
      await tester.pumpAndSettle();
      expect(files.stats, ['docs/report.pdf']);
      expect(files.reads, isEmpty);
      expect(files.closed, ['grant']);
      expect(find.text('保存到手机').hitTestable(), findsOneWidget);
      final messenger = ScaffoldMessenger.of(
        tester.element(find.byType(WorkspacePreview)),
      );
      messenger.showSnackBar(const SnackBar(content: Text('已保存到手机')));
      await tester.pumpAndSettle();
      expect(find.text('已保存到手机'), findsOneWidget);
      expect(find.text('分享').hitTestable(), findsOneWidget);
      messenger.hideCurrentSnackBar();
      await tester.pumpAndSettle();
      expect(find.text('用系统阅读器打开').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.context, isNotNull);
      tester.view.physicalSize = const Size(640, 320);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('other.xlsx'), findsOneWidget);
    },
  );
  testWidgets('browser opens a file and older host retains copy action', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: WorkspaceBrowser(access: access)),
    );
    await tester.pumpAndSettle();
    files.support = false;
    await tester.tap(find.text('报告.pdf'));
    await tester.pumpAndSettle();
    expect(find.textContaining('请更新电脑端'), findsOneWidget);
    expect(find.byTooltip('复制电脑路径'), findsOneWidget);
    expect(files.stats, isEmpty);
  });
  testWidgets('cancel while reading large text cleans up grant', (
    tester,
  ) async {
    files.gate = Completer();
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspacePreview(access: access, path: 'log.txt'),
      ),
    );
    await tester.pump();
    expect(files.reads.single, (0, 128 * 1024));
    await tester.tap(find.text('取消下载'));
    files.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('已取消下载'), findsOneWidget);
    expect(files.closed, ['grant']);
  });
}
