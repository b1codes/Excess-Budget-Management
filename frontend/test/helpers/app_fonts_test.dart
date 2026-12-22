import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/theme/llc_theme.dart';

import 'app_fonts.dart';

void main() {
  setUpAll(loadAppFonts);

  double widthOf(String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    addTearDown(painter.dispose);
    return painter.width;
  }

  // In flutter_test's default font every glyph is as wide as the font size.
  testWidgets('every theme text style uses a real font', (tester) async {
    for (final theme in [LLCTheme.light(), LLCTheme.dark()]) {
      final text = theme.textTheme;
      for (final style in [
        text.displayLarge,
        text.displayMedium,
        text.displaySmall,
        text.headlineLarge,
        text.headlineMedium,
        text.headlineSmall,
        text.titleLarge,
        text.titleMedium,
        text.titleSmall,
        text.bodyLarge,
        text.bodyMedium,
        text.bodySmall,
        text.labelLarge,
        text.labelMedium,
        text.labelSmall,
      ]) {
        final sized = style!.copyWith(fontSize: 100, letterSpacing: 0);
        expect(
          widthOf('iiii', sized),
          lessThan(widthOf('MMMM', sized) / 2),
          reason: '${style.fontFamily} is not loaded',
        );
      }
    }
  });
}
