// Double taps and two-finger taps. A button stays tappable until the next
// frame, so its handler can run twice before anything on screen has changed.
//
// All of these found real bugs, most of them through the monkey test.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  group('opening a page', () {
    testApp('profile opens once', (tester, api, app) async {
      await tester.tapTwice(find.byTooltip('Profile Settings'));
      expect(find.text('Full Name'), findsOneWidget);

      await tester.back();
      expect(find.text('Full Name'), findsNothing);
    });

    testApp('a goal opens once', path: '/goals', size: phone, (
      tester,
      api,
      app,
    ) async {
      await tester.tapTwice(find.text('Emergency fund'));
      expect(find.text('Line Items (Subgoals)'), findsOneWidget);

      await tester.back();
      expect(find.text('Line Items (Subgoals)'), findsNothing);
      expect(find.text('Emergency fund'), findsOneWidget);
    });

    testApp('two buttons at once open one page', (tester, api, app) async {
      final bulkEntry = tester.getCenter(find.text('Bulk Entry'));
      final profile = tester.getCenter(find.byTooltip('Profile Settings'));
      await tester.tapAt(bulkEntry);
      await tester.tapAt(profile);
      await tester.settle();

      expect(find.text('Save All Expenses'), findsOneWidget);
      await tester.back();
      expect(find.byTooltip('Allocation History'), findsOneWidget);
    });
  });

  group('deleting', () {
    // Not even a double tap: one tap on Delete closed the dialog and then the
    // whole app shell, instead of the category's sheet.
    testApp('a category goes back to the list', path: '/budget', (
      tester,
      api,
      app,
    ) async {
      await tester.tapAndSettle(find.text('Groceries'));
      await tester.tapAndSettle(find.byIcon(Icons.delete_outline));
      await tester.tapAndSettle(find.text('Delete'));

      expect(find.text('Delete Category'), findsNothing);
      expect(find.text('Budget Spending'), findsNothing);
      expect(find.text('Total Budget Allocation'), findsOneWidget);
      expect(find.text('Groceries'), findsNothing);
    });

    for (final (path, name, icon) in [
      ('/budget', 'Groceries', find.byIcon(Icons.delete_outline)),
      ('/accounts', 'Checking', find.byTooltip('Delete Account')),
      ('/goals', 'Emergency fund', find.byIcon(Icons.delete_outline).last),
    ]) {
      testApp('$name is deleted once', path: path, size: phone, (
        tester,
        api,
        app,
      ) async {
        await tester.tapAndSettle(find.text(name));
        await tester.tapAndSettle(icon);
        await tester.tapTwice(find.text('Delete'));

        expect(api.count('DELETE'), 1);
        expect(find.text(name), findsNothing);
        // Still on the tab, not on a blank page.
        expect(find.byType(FloatingActionButton).hitTestable(), findsOneWidget);
      });
    }
  });

  // Regression: the account was created, then the second request's "already
  // exists" error sent the new user back to the login screen.
  testApp('signing up happens once', path: '/signup', signedIn: false, (
    tester,
    api,
    app,
  ) async {
    await tester.enterText(find.byType(TextField).first, 'new@example.com');
    await tester.enterText(find.byType(TextField).last, 'correct horse');
    api.held = Completer();
    final signUp = button('Sign Up');
    // Within one frame, then again while the request is on its way.
    await tester.tapTwice(signUp);
    await tester.tapAndSettle(signUp);
    api.held!.complete();
    await tester.settle();

    expect(api.count('POST', 'auth/signup'), 1);
    expect(find.byTooltip('Allocation History'), findsOneWidget);
  });

  group('saving', () {
    testApp('adds an account once', path: '/accounts', (
      tester,
      api,
      app,
    ) async {
      await tester.tapAndSettle(find.byType(FloatingActionButton));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Account Name'),
        'Cash',
      );
      await tester.tapTwice(button('Save'));

      expect(api.accounts.where((a) => a['name'] == 'Cash'), hasLength(1));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Cash'), findsOneWidget);
    });

    testApp('adds a category once', path: '/budget', (tester, api, app) async {
      await tester.tapAndSettle(find.byType(FloatingActionButton));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Category Name'),
        'Coffee',
      );
      await tester.enterText(find.byType(TextFormField).last, '30');
      final save = find.byType(ElevatedButton).last;
      await tester.ensureVisible(save);
      await tester.tapTwice(save);

      expect(api.categories.where((c) => c['name'] == 'Coffee'), hasLength(1));
      expect(find.text('Coffee'), findsOneWidget);
    });

    testApp('adds a goal once', path: '/goals', (tester, api, app) async {
      await tester.tapAndSettle(find.byType(FloatingActionButton));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Goal Name'),
        'Bike',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Target Amount'),
        '800',
      );
      final save = button('Save Goal');
      await tester.ensureVisible(save);
      await tester.tapTwice(save);

      expect(api.goals.where((g) => g['name'] == 'Bike'), hasLength(1));
      expect(find.text('Bike'), findsOneWidget);
    });

    // The dialogs used to wait for the request before closing, so even slow
    // taps got through twice.
    testApp('adds a subgoal once', path: '/goals', (tester, api, app) async {
      await tester.tapAndSettle(find.text('Emergency fund'));
      await tester.tapAndSettle(find.byIcon(Icons.add_circle_outline));
      await tester.enterText(find.byType(TextField).first, 'Rent buffer');
      await tester.enterText(find.byType(TextField).last, '900');
      await tester.tapTwice(button('Add'));

      expect(api.count('POST'), 1);
      expect(find.text('Rent buffer'), findsOneWidget);
    });

    testApp('funds a goal once', path: '/goals', (tester, api, app) async {
      final before = api.allocations.length;
      await tester.tapAndSettle(find.text('Emergency fund'));
      await tester.tapAndSettle(find.text('Fund Goal'));
      await tester.enterText(find.byType(TextField).last, '25');
      await tester.tapTwice(button('Next'));

      expect(api.allocations.length, before + 1);
    });

    testApp('saves bulk expenses once', path: '/bulk-entry', (
      tester,
      api,
      app,
    ) async {
      final before = api.expenses.length;
      await _fillInExpense(tester);
      await tester.tapTwice(find.text('Save All Expenses'));

      expect(api.expenses.length, before + 1);
      expect(find.text('Save All Expenses'), findsNothing);
      expect(find.byTooltip('Allocation History'), findsOneWidget);
    });

    testApp('accepts a suggestion once', (tester, api, app) async {
      final before = api.allocations.length;
      await _askForSuggestions(tester);
      final accept = find.text('Accept Suggestion').first;
      await tester.ensureVisible(accept);
      await tester.tapTwice(accept);
      expect(api.allocations.length, before + 1);

      // The card stays, but can't be accepted again.
      await tester.tapAndSettle(find.text('Accepted'));
      expect(api.allocations.length, before + 1);
    });
  });
}

Future<void> _fillInExpense(WidgetTester tester) async {
  await tester.enterText(find.widgetWithText(TextFormField, 'Amount'), '12.50');
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Description'),
    'Milk',
  );
  await tester.tapAndSettle(find.text('Category'));
  await tester.tapAndSettle(find.text('Groceries').last);
}

Future<void> _askForSuggestions(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField).first, '300');
  await tester.tapAndSettle(find.byType(ElevatedButton).first);
}
