import '../../ui/theme/app_semantics.dart';
import '../../ui/layout/app_layout.dart';
import 'package:flutter/material.dart';

/// A compact, opaque disclosure surface shared by detail popovers.
class FloatingDetailPanel extends StatelessWidget {
  const FloatingDetailPanel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.floatingSurface,
      surfaceTintColor: Colors.transparent,
      elevation: AppLayout.overlayElevation,
      shadowColor: theme.overlayShadow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppLayout.cardRadius),
        side: BorderSide(color: theme.overlayOutline),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
