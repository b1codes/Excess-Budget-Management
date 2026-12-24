import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:widgetbook_workspace/fakes/fixtures.dart';

import '../../test/helpers/app_fonts.dart';
import 'helpers/goldens.dart';
import 'helpers/use_cases.dart';

const _sizes = {'phone': Size(390, 844), 'desktop': Size(1440, 900)};

/// Compares every use case in the catalog with its picture in test/goldens/,
/// so a new one is covered as soon as it's added.
///
/// Update the pictures with `make goldens-update`. See the README.
void main() {
  setUpAll(loadAppFonts);

  final comparator = CatalogGoldenComparator('test/goldens');
  final useCases = collectUseCases();
  final names = <String>{};

  // Text looks different on macOS and Windows, so nothing would match there.
  final canDraw = Platform.isLinux;
  if (!canDraw) {
    test(
      'use cases match their goldens',
      () {},
      skip: 'goldens are drawn on Linux: run `make goldens`',
    );
  }

  setUpAll(() {
    final previous = goldenFileComparator;
    goldenFileComparator = comparator;
    addTearDown(() => goldenFileComparator = previous);
  });

  for (final MapEntry(key: device, value: size) in _sizes.entries) {
    for (final brightness in Brightness.values.reversed) {
      group('$device · ${brightness.name}', () {
        for (final useCase in useCases) {
          final name =
              '${useCase.path.toLowerCase().replaceAll(RegExp('[^a-z0-9/]+'), '-')}'
              '.$device-${brightness.name}.png';
          if (!names.add(name)) throw StateError('Two use cases save $name');
          if (!canDraw) continue;

          testWidgets(useCase.path, (tester) async {
            // flutter_test draws shadows as solid blocks by default.
            debugDisableShadows = false;
            try {
              await withClock(Clock.fixed(Fixtures.fixtureNow), () async {
                await pumpUseCase(
                  tester,
                  useCase.path,
                  brightness: brightness,
                  size: size,
                  plainBackdrop: !useCase.path.contains('/refractiveglass/'),
                );
                await _growToFit(tester);
              });
              expect(
                tester.hasRunningAnimations,
                isFalse,
                reason: 'the picture would show a moment of an animation',
              );
              await expectLater(
                find.byType(MaterialApp).first,
                matchesGoldenFile(name),
              );
              await unmountUseCase(tester);
            } finally {
              debugDisableShadows = true;
            }
          });
        }
      });
    }
  }

  // Needs no pictures to be drawn, so it runs on every platform.
  test('each use case has its goldens, and there are no others', () {
    final orphans = comparator.orphans(names);
    if (autoUpdateGoldenFiles) {
      for (final file in orphans) {
        file.deleteSync();
      }
      return;
    }
    const remedy = 'Run `make goldens-update` and commit the result.';
    expect(
      comparator.missing(names),
      isEmpty,
      reason: 'New or renamed use cases without a golden. $remedy',
    );
    expect(
      orphans.map((file) => file.path),
      isEmpty,
      reason: 'Goldens whose use case was removed or renamed. $remedy',
    );
  });
}

/// Makes the window tall enough to show a scrolling screen to its end.
Future<void> _growToFit(WidgetTester tester) async {
  // More than once, as a lazy list only estimates how long it is.
  for (var i = 0; i < 5; i++) {
    var hidden = 0.0;
    for (final state in tester.stateList<ScrollableState>(
      find.byType(Scrollable),
    )) {
      if (state.position.axis == Axis.vertical) {
        hidden = math.max(hidden, state.position.maxScrollExtent);
      }
    }
    if (hidden == 0) return;
    final size = tester.view.physicalSize;
    tester.view.physicalSize = Size(
      size.width,
      size.height + hidden.ceilToDouble(),
    );
    await settleUseCase(tester);
  }
  fail('still scrolls after growing to ${tester.view.physicalSize}');
}
