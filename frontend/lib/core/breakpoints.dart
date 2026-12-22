import 'dart:math' as math;

import 'package:flutter/material.dart';

enum ScreenType { compact, medium, expanded }

abstract class Breakpoints {
  static const double compact = 600;
  static const double expanded = 1200;

  static ScreenType getScreenType(BuildContext context) {
    double width = MediaQuery.sizeOf(context).width;
    if (width < compact) return ScreenType.compact;
    if (width < expanded) return ScreenType.medium;
    return ScreenType.expanded;
  }
}

extension BreakpointsExtension on BuildContext {
  ScreenType get screenType => Breakpoints.getScreenType(this);
  bool get isCompact => screenType == ScreenType.compact;
  bool get isMedium => screenType == ScreenType.medium;
  bool get isExpanded => screenType == ScreenType.expanded;

  /// How much larger than designed the user has asked for text to be, never
  /// less than 1. Multiply by it any fixed height that holds text.
  double get textScale =>
      math.max(1, MediaQuery.textScalerOf(this).scale(14) / 14);

  /// Whether text is so large that things designed to share a line, such as
  /// two form fields, need a line each.
  bool get hasLargeText => textScale > 1.3;
}
