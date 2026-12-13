import 'dart:convert';

import 'package:codepet_remote/features/conversations/widgets/conversation_images.dart';
import 'package:codepet_remote/ui/input_focus_observer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'compact image strip supports preview, removal and cancelling upload',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 560);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final pixel = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      final images = List.filled(4, pixel, growable: true);
      var cancelled = false;
      final focus = FocusNode();
      addTearDown(focus.dispose);
      Widget composer(double? progress) => MaterialApp(
        navigatorObservers: [InputFocusObserver()],
        home: Scaffold(
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConversationImages(
                images: images,
                progress: progress,
                onRemove: progress == null ? images.removeAt : null,
                onCancel: () => cancelled = true,
                ready: true,
              ),
              TextField(focusNode: focus),
            ],
          ),
        ),
      );
      await tester.pumpWidget(composer(null));
      await tester.enterText(find.byType(TextField), 'draft');
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      expect(find.byTooltip('移除图片 4'), findsOneWidget);
      await tester.tapAt(
        tester.getBottomLeft(find.bySemanticsLabel('预览图片 1')) +
            const Offset(12, -12),
      );
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(find.text('draft'), findsOneWidget);
      expect(focus.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.byTooltip('移除图片 2'));
      expect(images.length, 3);
      await tester.pumpWidget(composer(.5));
      await tester.tap(find.text('取消上传 50%'));
      expect(cancelled, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
