import 'package:flutter/material.dart';

import '../layout/app_layout.dart';
import '../theme/app_semantics.dart';

/// Compact tinted status pill with a leading dot for live states.
class AppStatusPill extends StatelessWidget {
  const AppStatusPill({
    super.key,
    required this.label,
    required this.color,
    this.compact = false,
  });

  final String label;
  final Color color;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? AppLayout.space8 : AppLayout.space10,
        vertical: compact ? 3 : AppLayout.space4,
      ),
      decoration: BoxDecoration(
        color: theme.statusPillBackground(color),
        borderRadius: BorderRadius.circular(AppLayout.fullRadius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: compact ? 6 : 7,
            height: compact ? 6 : 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppLayout.space6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: (compact ? theme.textTheme.labelSmall : theme.statusLabel)
                  ?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// Rounded icon container used by device rows, project cards, and sheets.
class AppIconBadge extends StatelessWidget {
  const AppIconBadge({
    super.key,
    required this.icon,
    this.size = AppLayout.iconBadgeSize,
    this.iconSize = 19,
    this.color,
    this.backgroundColor,
    this.radius,
  });

  final IconData icon;
  final double size;
  final double iconSize;
  final Color? color;
  final Color? backgroundColor;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: backgroundColor ?? theme.badgeSurface,
        borderRadius: BorderRadius.circular(radius ?? AppLayout.subtleRadius),
      ),
      child: Icon(
        icon,
        size: iconSize,
        color: color ?? theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// Compact pill count badge for section headers and card counters.
class AppCountBadge extends StatelessWidget {
  const AppCountBadge({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppLayout.space8,
        vertical: AppLayout.space2,
      ),
      decoration: BoxDecoration(
        color: theme.badgeSurface,
        borderRadius: BorderRadius.circular(AppLayout.fullRadius),
      ),
      child: Text(label, style: theme.badgeText),
    );
  }
}
