import 'package:flutter/material.dart';

import '../layout/app_layout.dart';
import '../theme/app_semantics.dart';

/// One settings group, with a shared ink surface and consistent row separators.
class AppSettingsSection extends StatelessWidget {
  const AppSettingsSection({
    super.key,
    required this.title,
    required this.children,
  });
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppLayout.sectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: AppLayout.space4),
            child: Text(title, style: theme.sectionHeader),
          ),
          const SizedBox(height: AppLayout.gap),
          Material(
            color: theme.cardTheme.color,
            shape: theme.cardTheme.shape,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0)
                    const Padding(
                      padding: EdgeInsets.only(left: AppLayout.space16),
                      child: Divider(),
                    ),
                  children[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
