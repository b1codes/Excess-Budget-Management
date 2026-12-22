// Accessibility problems that can't be fixed without a design decision.
//
// This list may only shrink. The checks that use it fail when something gets
// worse than recorded here, and also when an entry is no longer needed, so
// that a fixed problem can't quietly come back.

import 'package:flutter/material.dart';
import 'package:frontend/core/theme/llc_theme.dart';

/// Text in a brand color that doesn't stand out enough from the surfaces it is
/// used on.
class ContrastGap {
  const ContrastGap(
    this.brightness,
    this.foreground, {
    required this.worstRatio,
    required this.reason,
  });

  final Brightness brightness;
  final Color foreground;

  /// The lowest ratio measured anywhere in the catalog. WCAG AA asks for 4.5,
  /// or 3 for large text.
  final double worstRatio;
  final String reason;

  /// Where on the background gradient a text falls changes a ratio slightly
  /// with every change to a screen's layout.
  static const tolerance = 0.2;
}

const contrastGaps = <ContrastGap>[
  ContrastGap(
    Brightness.light,
    LLCColors.instrumentCyanDeep,
    worstRatio: 2.31,
    reason: 'The primary color as text: links, text buttons, amounts.',
  ),
  ContrastGap(
    Brightness.light,
    LLCColors.mist,
    worstRatio: 3.72,
    reason: 'Text on buttons filled with the primary color.',
  ),
  ContrastGap(
    Brightness.light,
    LLCColors.affirmMintDeep,
    worstRatio: 2.87,
    reason: 'Income and completed amounts on glass.',
  ),
  ContrastGap(
    Brightness.light,
    LLCColors.thermalCore,
    worstRatio: 2.25,
    reason: 'Expenses and error messages.',
  ),
  ContrastGap(
    Brightness.light,
    LLCColors.chromeWhite,
    worstRatio: 3.27,
    reason: 'Text on the error color, the same in both themes.',
  ),
  ContrastGap(
    Brightness.light,
    LLCColors.graphiteSoft,
    worstRatio: 4.01,
    reason: 'Secondary text and field labels on glass.',
  ),
  ContrastGap(
    Brightness.dark,
    LLCColors.thermalCore,
    worstRatio: 3.20,
    reason: 'Expenses and error messages on glass.',
  ),
  ContrastGap(
    Brightness.dark,
    LLCColors.chromeWhite,
    worstRatio: 3.27,
    reason: 'Text on the error color, the same in both themes.',
  ),
  ContrastGap(
    Brightness.dark,
    LLCColors.steelGray,
    worstRatio: 4.25,
    reason: 'Field labels on glass.',
  ),
];

/// Field labels that are shortened on a phone with text at 200%. Material
/// shows a label on a single line inside its field. Screen readers still read
/// all of it. Fixing this takes shorter wording, or labels above the fields.
const cutOffLabelGaps = <String>{
  '"Budget Category (Optional)" is shortened',
  '"Estimated Marginal Tax Rate (0.00 to 1.00)" is shortened',
  '"Source/Description" is shortened',
  '"Standard Monthly Savings Contribution" is shortened',
};

/// Pairs of theme colors that don't meet WCAG AA for normal text even on a
/// flat surface, with the ratio they reach. Checked by
/// test/core/theme/llc_theme_contrast_test.dart.
const themeContrastGaps = <(Brightness, String), double>{
  (Brightness.dark, 'onError on error'): 3.27,
  (Brightness.light, 'primary on surface'): 3.72,
  (Brightness.light, 'tertiary on surface'): 3.99,
  (Brightness.light, 'error on surface'): 3.13,
  (Brightness.light, 'onPrimary on primary'): 3.72,
  (Brightness.light, 'onPrimaryContainer on primaryContainer'): 3.8,
  (Brightness.light, 'onTertiary on tertiary'): 3.99,
  (Brightness.light, 'onTertiaryContainer on tertiaryContainer'): 4.15,
  (Brightness.light, 'onError on error'): 3.27,
  (Brightness.light, 'onErrorContainer on errorContainer'): 3.11,
};
