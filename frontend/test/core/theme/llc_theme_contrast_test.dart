import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/theme/llc_theme.dart';

import '../../helpers/accessibility/contrast.dart';
import '../../helpers/accessibility/known_gaps.dart';
import '../../helpers/app_fonts.dart';

/// The colors the theme offers as pairs, whether or not a screen uses them
/// yet. Text on glass is measured on rendered screens instead, by
/// widgetbook/test/accessibility_test.dart.
Map<String, (Color, Color)> _pairs(ColorScheme colors) => {
  'onSurface on surface': (colors.onSurface, colors.surface),
  'onSurface on surfaceContainerHighest': (
    colors.onSurface,
    colors.surfaceContainerHighest,
  ),
  'onSurfaceVariant on surface': (colors.onSurfaceVariant, colors.surface),
  'primary on surface': (colors.primary, colors.surface),
  'tertiary on surface': (colors.tertiary, colors.surface),
  'error on surface': (colors.error, colors.surface),
  'onPrimary on primary': (colors.onPrimary, colors.primary),
  'onPrimaryContainer on primaryContainer': (
    colors.onPrimaryContainer,
    colors.primaryContainer,
  ),
  'onSecondary on secondary': (colors.onSecondary, colors.secondary),
  'onSecondaryContainer on secondaryContainer': (
    colors.onSecondaryContainer,
    colors.secondaryContainer,
  ),
  'onTertiary on tertiary': (colors.onTertiary, colors.tertiary),
  'onTertiaryContainer on tertiaryContainer': (
    colors.onTertiaryContainer,
    colors.tertiaryContainer,
  ),
  'onError on error': (colors.onError, colors.error),
  'onErrorContainer on errorContainer': (
    colors.onErrorContainer,
    colors.errorContainer,
  ),
  'onInverseSurface on inverseSurface': (
    colors.onInverseSurface,
    colors.inverseSurface,
  ),
};

void main() {
  setUpAll(loadAppFonts);

  for (final brightness in Brightness.values) {
    testWidgets('${brightness.name} theme color pairs are readable', (
      tester,
    ) async {
      final theme = brightness == Brightness.dark
          ? LLCTheme.dark()
          : LLCTheme.light();
      final pairs = _pairs(theme.colorScheme);

      final tooLow = <String, double>{};
      for (final MapEntry(key: name, value: (text, background))
          in pairs.entries) {
        final ratio = contrastRatio(text, background);
        if (ratio < requiredTextRatio(14, FontWeight.w400)) {
          tooLow[name] = double.parse(ratio.toStringAsFixed(2));
        }
      }

      // Equal rather than a subset, so a fixed pair has to come off the list.
      expect(tooLow, {
        for (final MapEntry(key: (gapBrightness, name), value: ratio)
            in themeContrastGaps.entries)
          if (gapBrightness == brightness) name: ratio,
      });
    });
  }
}
