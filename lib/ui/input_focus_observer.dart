import 'package:flutter/widgets.dart';

/// Leave the outgoing route without a remembered text input. Hiding the IME
/// alone leaves a focused child that Navigator can restore on pop.
class InputFocusObserver extends NavigatorObserver with WidgetsBindingObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) _endEditing();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A system picker or external viewer can cover the app without a route.
    if (state == AppLifecycleState.hidden) _endEditing();
  }

  void _endEditing() {
    final focus = FocusManager.instance.primaryFocus;
    final context = focus?.context;
    if (context != null &&
        context.mounted &&
        context.findAncestorWidgetOfExactType<EditableText>() != null) {
      focus!.unfocus();
    }
  }
}
