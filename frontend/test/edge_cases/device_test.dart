// What the device does to the app: rotation, window size, text size, and going
// to the background. Overflows are ignored here (see ignoringOverflows).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _paths = [
  '/',
  '/transactions',
  '/accounts',
  '/budget',
  '/goals',
  '/goals/overtime',
  '/history',
  '/bulk-entry',
  '/profile',
];

void main() {
  for (final path in _paths) {
    testApp('$path survives rotation and resizing', path: path, size: phone, (
      tester,
      api,
      app,
    ) async {
      for (final size in [phoneLandscape, tablet, phone, desktop, phone]) {
        tester.view.physicalSize = size;
        await tester.settle();
        expect(tester.takeException(), isNull, reason: '$size');
      }
    });

    for (final size in [phone, desktop]) {
      testApp(
        '$path works at three times the text size at ${size.width}',
        path: path,
        size: size,
        (tester, api, app) async {
          tester.platformDispatcher.textScaleFactorTestValue = 3;
          await tester.settle();
          expect(tester.takeException(), isNull);
          expect(find.byType(AppBar), findsWidgets);
        },
      );
    }
  }

  testApp('an open account survives rotating to two panes and back', (
    tester,
    api,
    app,
  ) async {
    tester.view.physicalSize = phone;
    app.go('/accounts');
    await tester.settle();
    await tester.tapAndSettle(find.text('Checking'));
    await tester.tapAndSettle(find.byTooltip('Edit Account'));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Account Name'),
      'Half-typed',
    );
    for (final size in [phoneLandscape, phone]) {
      tester.view.physicalSize = size;
      await tester.settle();
      expect(tester.takeException(), isNull);
    }
    expect(find.text('Half-typed'), findsOneWidget);
  });

  testApp('a half-filled form survives the background', path: '/accounts', (
    tester,
    api,
    app,
  ) async {
    await tester.tapAndSettle(find.byType(FloatingActionButton));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Account Name'),
      'Half-typed',
    );
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(minutes: 30));
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.settle();

    expect(find.text('Half-typed'), findsOneWidget);
    await tester.tapAndSettle(button('Save'));
    expect(find.text('Half-typed'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  // Regression: a swipe between the tabs that was cut short by going to
  // another section threw while rebuilding. Found by the monkey test.
  for (final path in ['/transactions', '/bulk-entry']) {
    testApp('$path can be left in the middle of a swipe', path: path, (
      tester,
      api,
      app,
    ) async {
      final swipe = await tester.startGesture(const Offset(1000, 600));
      await swipe.moveBy(const Offset(-300, 0));
      await tester.pump();
      await swipe.moveBy(const Offset(-300, 0));
      await tester.pump(const Duration(milliseconds: 50));
      app.go('/goals');
      await tester.pump();
      await swipe.up();
      await tester.settle();
      expect(tester.takeException(), isNull);
      expect(find.text('Emergency fund'), findsOneWidget);
    });
  }
}
