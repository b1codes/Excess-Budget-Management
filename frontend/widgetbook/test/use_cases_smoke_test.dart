import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:widgetbook/widgetbook.dart';
import 'package:widgetbook_workspace/catalog/catalog_addons.dart';
import 'package:widgetbook_workspace/fakes/fake_backend.dart';
import 'package:widgetbook_workspace/main.directories.g.dart';

import '../../test/helpers/app_fonts.dart';
import 'helpers/use_cases.dart';

/// Renders every generated use case inside the real Widgetbook shell and
/// fails on any thrown exception or layout overflow.
///
/// This is the catalog's safety net: a use case that breaks (renamed
/// constructor, new required provider, overflowing layout) fails CI instead
/// of silently rendering an error box in the catalog.
void main() {
  setUpAll(loadAppFonts);

  final useCases = collectUseCases();

  test('catalog is not empty', () => expect(useCases, isNotEmpty));

  const runs = [
    (BackendScenario.populated, IosViewports.iPhone13),
    (BackendScenario.populated, MacosViewports.macbookPro),
    (BackendScenario.empty, IosViewports.iPhone13),
    (BackendScenario.error, IosViewports.iPhone13),
    (BackendScenario.loading, IosViewports.iPhone13),
  ];

  for (final (scenario, viewport) in runs) {
    group('${scenario.label} · ${viewport.name}', () {
      for (final useCase in useCases) {
        testWidgets(useCase.path, (tester) async {
          // Large enough for Widgetbook's desktop layout to host the
          // viewport frame alongside its navigation and settings panels.
          tester.view.physicalSize = const Size(3200, 2200);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            Widgetbook.material(
              initialRoute: '/?path=${useCase.path}',
              directories: directories,
              addons: catalogAddons(
                initialScenario: scenario,
                viewports: [viewport],
              ),
            ),
          );
          await settleUseCase(tester);

          expect(tester.takeException(), isNull);

          await unmountUseCase(tester);
        });
      }
    });
  }
}
