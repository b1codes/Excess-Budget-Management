import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:widgetbook_workspace/fakes/fake_backend.dart';

import '../../test/helpers/accessibility/audit.dart';
import '../../test/helpers/accessibility/contrast.dart';
import '../../test/helpers/accessibility/known_gaps.dart';
import '../../test/helpers/app_fonts.dart';
import 'helpers/use_cases.dart';

const _phone = Size(390, 844);
const _desktop = Size(1440, 900);

// Tall enough to show whole screens, because the checks at normal text size
// only see what is on screen.
const _tallPhone = Size(390, 2400);
const _tallDesktop = Size(1440, 1600);

/// Checks every use case in the catalog, so a new one is covered as soon as
/// it's added.
///
/// Problems that need a design decision are listed in known_gaps.dart.
void main() {
  setUpAll(loadAppFonts);

  // The Auth0 mock is about to be removed, so isn't worth fixing.
  final useCases = collectUseCases()
      .where((useCase) => !useCase.path.contains('auth0'))
      .toList();

  test('catalog is not empty', () => expect(useCases, isNotEmpty));

  // The lowest contrast seen for each gap, and how many runs contributed.
  final worstOfGap = <ContrastGap, double>{};
  var measuredRuns = 0;

  const runs = [
    (BackendScenario.populated, Brightness.dark, _tallPhone),
    (BackendScenario.populated, Brightness.light, _tallPhone),
    (BackendScenario.populated, Brightness.dark, _tallDesktop),
    (BackendScenario.populated, Brightness.light, _tallDesktop),
    (BackendScenario.empty, Brightness.light, _tallPhone),
    (BackendScenario.error, Brightness.dark, _tallPhone),
    (BackendScenario.error, Brightness.light, _tallPhone),
    (BackendScenario.loading, Brightness.light, _tallPhone),
  ];
  for (final (scenario, brightness, size) in runs) {
    group('${scenario.label} · ${brightness.name} · ${size.width.toInt()}', () {
      for (final useCase in useCases) {
        testWidgets(useCase.path, (tester) async {
          await pumpUseCase(
            tester,
            useCase.path,
            scenario: scenario,
            brightness: brightness,
            size: size,
          );

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          expect(findSmallTapTargets(tester), isEmpty);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          expect(findTapTargetsWithoutFocus(tester), isEmpty);
          expect(findFieldsWithoutLabel(tester), isEmpty);
          expect(findProgressWithoutLabel(tester), isEmpty);
          expect(findImagesWithoutLabel(tester), isEmpty);

          final tooLow = <TextContrast>[];
          for (final text in await measureTextContrast(tester)) {
            if (text.passes) continue;
            final gap = contrastGaps
                .where(
                  (gap) =>
                      gap.brightness == brightness &&
                      gap.foreground == text.foreground,
                )
                .firstOrNull;
            if (gap == null ||
                text.ratio < gap.worstRatio - ContrastGap.tolerance) {
              tooLow.add(text);
            } else if (text.ratio < (worstOfGap[gap] ?? 21)) {
              worstOfGap[gap] = text.ratio;
            }
          }
          expect(tooLow, isEmpty, reason: 'text is too hard to read');
          measuredRuns++;

          await unmountUseCase(tester);
        });
      }
    });
  }

  test('every known contrast gap is still there', () {
    if (measuredRuns < runs.length * useCases.length) {
      markTestSkipped('needs every use case to have been measured');
      return;
    }
    for (final gap in contrastGaps) {
      final worst = worstOfGap[gap];
      final name = '${gap.brightness.name} ${gap.foreground}';
      expect(
        worst,
        isNotNull,
        reason: '$name is fixed: remove it from known_gaps.dart',
      );
      expect(
        worst,
        closeTo(gap.worstRatio, ContrastGap.tolerance),
        reason: '$name has changed: update its worstRatio in known_gaps.dart',
      );
    }
  });

  final cutOff = <String>{};
  var largeTextRuns = 0;
  const largeTextSizes = [_phone, _desktop];
  for (final size in largeTextSizes) {
    group('text at 200% · ${size.width.toInt()}', () {
      for (final useCase in useCases) {
        testWidgets(useCase.path, (tester) async {
          // Also fails if a Row or Column overflows, as that's an exception.
          await pumpUseCase(
            tester,
            useCase.path,
            scenario: BackendScenario.populated,
            brightness: Brightness.light,
            size: size,
            textScale: 2,
          );
          final found = findCutOffText(tester);
          cutOff.addAll(found);
          expect(
            found.where((text) => !cutOffLabelGaps.contains(text)),
            isEmpty,
            reason: 'text does not fit',
          );
          largeTextRuns++;
          await unmountUseCase(tester);
        });
      }
    });
  }

  test('every known cut-off label is still cut off', () {
    if (largeTextRuns < largeTextSizes.length * useCases.length) {
      markTestSkipped('needs every use case to have been measured');
      return;
    }
    expect(
      cutOffLabelGaps.difference(cutOff),
      isEmpty,
      reason: 'fixed: remove from known_gaps.dart',
    );
  });
}
