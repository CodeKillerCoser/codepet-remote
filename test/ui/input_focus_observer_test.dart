import 'package:codepet_remote/ui/input_focus_observer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('leaving the app ends editing, transient inactivity does not', (
    tester,
  ) async {
    final observer = InputFocusObserver();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    tester.binding.addObserver(observer);
    addTearDown(() => tester.binding.removeObserver(observer));
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: Scaffold(body: TextField(focusNode: focus)),
      ),
    );
    await tester.enterText(find.byType(TextField), 'unfinished');
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    tester.testTextInput.log.clear();
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }
    expect(focus.hasFocus, isFalse);
    expect(find.text('unfinished'), findsOneWidget);
    expect(
      tester.testTextInput.log.map((m) => m.method),
      isNot(contains('TextInput.show')),
    );
  });
}
