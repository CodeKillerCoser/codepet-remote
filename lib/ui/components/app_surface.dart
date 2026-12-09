import 'package:flutter/material.dart';

import '../layout/app_layout.dart';
import '../theme/app_semantics.dart';

/// Grouped content surface used by settings, summaries and transient panels.
class AppSurface extends StatelessWidget {
  const AppSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppLayout.space14),
    this.color,
    this.border = true,
    this.borderColor,
    this.radius,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final bool border;
  final Color? borderColor;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? theme.elevatedSurface,
        borderRadius: BorderRadius.circular(radius ?? AppLayout.cardRadius),
        border: border
            ? Border.all(color: borderColor ?? theme.subtleBorder)
            : null,
      ),
      child: child,
    );
  }
}

/// De-boxed inset grouped container: one outer surface with hairline dividers
/// instead of wrapping every list row in its own bordered card.
class AppGroupedList extends StatelessWidget {
  const AppGroupedList({
    super.key,
    required this.children,
    this.dividerIndent = AppLayout.space16,
  });

  final List<Widget> children;
  final double dividerIndent;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Padding(
                padding: EdgeInsets.only(left: dividerIndent),
                child: const Divider(),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}
