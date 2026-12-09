import 'package:flutter/material.dart';

/// Shared dimensions. Text scaling remains controlled by the operating system.
abstract final class AppLayout {
  // Shared spacing scale (4px / 8px grid).
  static const double space2 = 2;
  static const double space4 = 4;
  static const double space6 = 6;
  static const double space8 = 8;
  static const double space9 = 9;
  static const double space10 = 10;
  static const double space12 = 12;
  static const double space14 = 14;
  static const double space16 = 16;
  static const double space20 = 20;
  static const double space24 = 24;
  static const double space28 = 28;
  static const double space32 = 32;
  static const double space48 = 48;

  // Concentric radius scale (outerRadius >= innerRadius + padding).
  static const double subtleRadius = 8;
  static const double bubbleTailRadius = 6;
  static const double compactRadius = 10;
  static const double radius = 12;
  static const double cardRadius = 16;
  static const double bubbleRadius = 18;
  static const double composerRadius = 24;
  static const double pillRadius = 24;
  static const double fullRadius = 999;

  static const double overlayElevation = 4;
  static const double toastElevation = 6;

  static const double controlHeight = 44;
  static const double compactControlHeight = 32;
  static const double switchVisualScale = .82;
  static const double maxContentWidth = 960;
  static const double gap = 8;
  static const double compactGap = 4;
  static const double iconSize = 21;
  static const double iconBadgeSize = 36;
  static const double heroIconBadgeSize = 48;
  static const double listDividerIndent = 64;
  static const double drawerMaxWidth = 340;
  static const double drawerWidthFraction = .84;

  static double drawerWidth(BuildContext context) =>
      (MediaQuery.sizeOf(context).width * drawerWidthFraction)
          .clamp(0.0, drawerMaxWidth);
  static const double sectionGap = 24;

  // Insets surround the whole option surface, including selected backgrounds.
  static const double selectionDialogWidth = 360;
  static const selectionDialogTitlePadding = EdgeInsets.fromLTRB(
    space24,
    space24,
    space24,
    0,
  );
  static const selectionDialogContentPadding = EdgeInsets.fromLTRB(
    space24,
    space16,
    space24,
    space24,
  );
  static const selectionSheetPadding = EdgeInsets.fromLTRB(
    space16,
    0,
    space16,
    space16,
  );

  static double pageInset(BuildContext context) =>
      MediaQuery.sizeOf(context).width < 600 ? 16 : 24;

  static double cardGap(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return width < 600
        ? 8
        : width < 1000
        ? 12
        : 16;
  }
}
