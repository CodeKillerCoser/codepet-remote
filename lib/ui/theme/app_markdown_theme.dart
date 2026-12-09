import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../layout/app_layout.dart';
import 'app_semantics.dart';

/// Shared rich-message typography, code and quote surfaces.
abstract final class AppMarkdownTheme {
  static MarkdownStyleSheet style(ThemeData theme, TextStyle body) {
    final colors = theme.colorScheme;
    return MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: body,
      pPadding: EdgeInsets.zero,
      blockSpacing: 10,
      listBullet: body,
      h1: theme.textTheme.titleLarge?.copyWith(height: 1.35),
      h2: theme.textTheme.titleMedium?.copyWith(height: 1.35),
      h3: theme.textTheme.titleSmall?.copyWith(height: 1.35),
      code: theme.codeText.copyWith(
        backgroundColor: colors.surfaceContainerLow,
        color: colors.onSurface,
      ),
      codeblockPadding: const EdgeInsets.all(AppLayout.space14),
      codeblockDecoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppLayout.radius),
        border: Border.all(color: theme.subtleBorder),
      ),
      blockquotePadding: const EdgeInsets.fromLTRB(
        AppLayout.space12,
        AppLayout.space8,
        AppLayout.space12,
        AppLayout.space8,
      ),
      blockquoteDecoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: const BorderRadius.horizontal(
          right: Radius.circular(AppLayout.subtleRadius),
        ),
        border: Border(left: BorderSide(color: theme.brandAccent, width: 3)),
      ),
      tableBorder: TableBorder.all(color: theme.subtleBorder),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.subtleBorder, width: .8)),
      ),
    );
  }
}
