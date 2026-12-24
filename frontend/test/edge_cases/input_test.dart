// Odd text: emoji, right-to-left, control characters, and far too much of it.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/monkey.dart';
import 'support.dart';

void main() {
  final names = [
    for (final text in kNastyText)
      if (text.trim().isNotEmpty) text,
    'W' * 200,
  ];

  // One test each, so that a name can only be found on the screen it breaks.
  for (final path in ['/accounts', '/budget', '/goals', '/transactions']) {
    for (final size in [phone, desktop]) {
      testApp('$path shows any name at ${size.width}', size: size, (
        tester,
        api,
        app,
      ) async {
        for (final name in names) {
          api.addNamed(name);
        }
        app.go(path);
        await tester.settle();
        final list = find.byType(Scrollable).hitTestable().last;
        for (var i = 0; i < 12; i++) {
          await tester.drag(list, const Offset(0, -500));
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull);
        }
      });
    }
  }

  testApp('every name can be typed in, saved and opened', path: '/accounts', (
    tester,
    api,
    app,
  ) async {
    for (final name in names) {
      await tester.tapAndSettle(find.byType(FloatingActionButton));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Account Name'),
        name,
      );
      await tester.tapAndSettle(button('Save'));
      expect(tester.takeException(), isNull, reason: name);
      // A single-line field drops the line break.
      expect(api.accounts.last['name'], name.replaceAll('\n', ''));
    }
    expect(api.rejected, isEmpty);
  });

  testApp('a name that is too long is refused, not lost', path: '/goals', (
    tester,
    api,
    app,
  ) async {
    await tester.tapAndSettle(find.byType(FloatingActionButton));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Goal Name'),
      kVeryLongText,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Target Amount'),
      '10',
    );
    await tester.ensureVisible(button('Save Goal'));
    await tester.tapAndSettle(button('Save Goal'));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Could not add goal'), findsOneWidget);
    expect(find.text('Emergency fund'), findsOneWidget);
  });

  // Regression: only some of these were caught before being sent. "NaN" and
  // "Infinity" can't be sent at all.
  for (final amount in ['NaN', 'Infinity', '1e400', '-5', '1,000', '']) {
    testApp('the dialogs refuse the amount "$amount"', path: '/goals', (
      tester,
      api,
      app,
    ) async {
      await tester.tapAndSettle(find.text('Emergency fund'));
      api.requests.clear();

      await tester.tapAndSettle(find.byIcon(Icons.add_circle_outline));
      await tester.enterText(find.byType(TextField).first, 'Rent buffer');
      await tester.enterText(find.byType(TextField).last, amount);
      await tester.tapAndSettle(button('Add'));
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tapAndSettle(button('Cancel'));

      await tester.tapAndSettle(find.text('Fund Goal'));
      await tester.enterText(find.byType(TextField).last, amount);
      await tester.tapAndSettle(button('Next'));
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tapAndSettle(button('Cancel'));

      app.go('/');
      await tester.settle();
      await tester.enterText(find.byType(TextField).first, amount);
      await tester.tapAndSettle(find.byType(ElevatedButton).first);
      expect(find.text('Please enter a valid amount'), findsOneWidget);

      expect(api.count('POST'), 0);
      expect(tester.takeException(), isNull);
    });
  }
}
