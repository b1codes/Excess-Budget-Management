// Slow, failing and expired connections.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/auth/bloc/auth_event.dart';
import 'package:frontend/features/auth/bloc/auth_state.dart';

import '../helpers/stateful_api.dart';
import 'support.dart';

/// Each screen, and something it only shows once it has loaded.
const _screens = {
  '/': 'Net Worth',
  '/transactions': 'Weekly shop',
  '/accounts': 'Checking',
  '/budget': 'Groceries',
  '/goals': 'Emergency fund',
  '/goals/overtime': 'Emergency fund',
  '/history': 'Emergency fund',
  // Its form works offline; see below for its dropdowns.
  '/bulk-entry': null,
  '/profile': 'user@example.com',
};

void main() {
  for (final MapEntry(key: path, value: content) in _screens.entries) {
    // Regression: Accounts, Budget, Transactions and the overview stayed on
    // their error for good. They're kept open in the background, so going away
    // and back didn't load them again.
    if (content != null) {
      testApp('$path opened offline recovers', signedIn: false, (
        tester,
        api,
        app,
      ) async {
        // Lose the connection just after signing in, before anything has loaded.
        api.signedIn = true;
        app.authBloc.add(AuthLoginRequested('user@example.com', 'secret'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        api.weather = Weather.down;
        await tester.settle();
        Future<void> open() async {
          if (path == '/profile') {
            await tester.tapAndSettle(find.byTooltip('Profile Settings'));
          } else {
            app.go(path);
            await tester.settle();
          }
        }

        await open();
        expect(tester.takeException(), isNull);
        expect(find.text(content), findsNothing);

        api.weather = Weather.good;
        final retry = find.text('Retry').hitTestable();
        if (retry.evaluate().isNotEmpty) {
          await tester.tapAndSettle(retry);
        } else if (const ['/profile', '/goals/overtime'].contains(path)) {
          await tester.back();
          await open();
          // Outlast the snackbars about the failure.
          await tester.pump(const Duration(seconds: 10));
          await tester.settle();
        } else {
          // The goals list loads when it's shown, the others every 30 seconds.
          app.go('/transactions');
          await tester.settle();
          await open();
          await tester.pump(const Duration(seconds: 31));
          await tester.settle();
        }
        expect(find.text(content), findsWidgets);
        expect(find.textContaining('Connection failed'), findsNothing);
      });
    }

    testApp('$path can be left while it is still loading', (
      tester,
      api,
      app,
    ) async {
      api.weather = Weather.slow;
      if (path == '/profile') {
        await tester.tap(find.byTooltip('Profile Settings'));
      } else {
        app.go(path);
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.binding.handlePopRoute();
      app.go(path == '/accounts' ? '/goals' : '/accounts');
      await tester.pump();
      // The responses arrive to a screen that's gone.
      await tester.pump(const Duration(seconds: 30));
      expect(tester.takeException(), isNull);
    });
  }

  group('offline', () {
    // Regression: the dialogs awaited their request without a catch, so the
    // button did nothing and the error was lost.
    testApp('adding a subgoal reports the failure', path: '/goals', (
      tester,
      api,
      app,
    ) async {
      await tester.tapAndSettle(find.text('Emergency fund'));
      await tester.tapAndSettle(find.byIcon(Icons.add_circle_outline));
      await tester.enterText(find.byType(TextField).first, 'Rent buffer');
      await tester.enterText(find.byType(TextField).last, '900');
      api.weather = Weather.down;
      await tester.tapAndSettle(button('Add'));

      expect(find.textContaining('Could not add subgoal'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testApp('changing a subgoal reports the failure', path: '/goals', (
      tester,
      api,
      app,
    ) async {
      await tester.tapAndSettle(find.textContaining('A new laptop').first);
      final edit = find.byTooltip('Edit Amount').first;
      await tester.ensureVisible(edit);
      await tester.tapAndSettle(edit);
      await tester.enterText(find.byType(TextField).last, '10');
      api.weather = Weather.down;
      await tester.tapAndSettle(button('Save'));

      expect(find.textContaining('Could not update subgoal'), findsOneWidget);
    });

    testApp('deleting a subgoal reports the failure', path: '/goals', (
      tester,
      api,
      app,
    ) async {
      await tester.tapAndSettle(find.textContaining('A new laptop').first);
      final delete = find.byTooltip('Delete Subgoal').first;
      await tester.ensureVisible(delete);
      api.weather = Weather.down;
      await tester.tapAndSettle(delete);

      expect(find.textContaining('Could not delete subgoal'), findsOneWidget);
    });

    testApp('deleting a goal reports the failure', path: '/goals', (
      tester,
      api,
      app,
    ) async {
      await tester.tapAndSettle(find.text('Emergency fund'));
      await tester.tapAndSettle(find.byIcon(Icons.delete_outline).last);
      api.weather = Weather.down;
      await tester.tapAndSettle(button('Delete'));

      expect(find.textContaining('Could not delete goal'), findsOneWidget);
      expect(find.text('Line Items (Subgoals)'), findsOneWidget);
    });

    // Regression: the dropdowns' lists emptied when a background reload
    // failed, and a dropdown without an entry for its value can't be built.
    testApp('bulk entry keeps the chosen account and category', (
      tester,
      api,
      app,
    ) async {
      app.go('/bulk-entry');
      await tester.settle();
      await tester.tapAndSettle(find.text('Category'));
      await tester.tapAndSettle(find.text('Groceries').last);
      await tester.tapAndSettle(find.text('No Account'));
      await tester.tapAndSettle(find.text('Checking').last);

      api.weather = Weather.down;
      await tester.pump(const Duration(seconds: 31));
      await tester.settle();
      expect(tester.takeException(), isNull);
      expect(find.text('Unavailable'), findsWidgets);

      api.weather = Weather.good;
      app.go('/accounts');
      await tester.settle();
      app.go('/budget');
      await tester.settle();
      app.go('/bulk-entry');
      await tester.settle();
      expect(find.text('Save All Expenses'), findsOneWidget);
    });
  });

  // Regression: the result was handled in the tab, which is disposed once the
  // other one shows. The rows stayed, and could be saved again. Found in an E2E
  // run.
  group('switching tabs while bulk entry is saving', () {
    for (final (tab, other, save, saved) in [
      (
        'Expenses',
        'Income',
        'Save All Expenses',
        'Expenses saved successfully',
      ),
      ('Income', 'Expenses', 'Save All Income', 'Income saved successfully'),
    ]) {
      Future<void> saveAndSwitch(WidgetTester tester, StatefulApi api) async {
        Finder tabNamed(String name) =>
            find.descendant(of: find.byType(TabBar), matching: find.text(name));
        await tester.tapAndSettle(tabNamed(tab));
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Amount'),
          '12.50',
        );
        await tester.enterText(
          find.ancestor(
            of: find.textContaining('Description'),
            matching: find.byType(TextFormField),
          ),
          'Milk',
        );
        if (tab == 'Expenses') {
          await tester.tapAndSettle(find.text('Category'));
          await tester.tapAndSettle(find.text('Groceries').last);
        }
        // As putting the keyboard away does. A focused field keeps its tab alive.
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.settle();
        api.held = Completer();
        await tester.tapAndSettle(find.text(save));
        await tester.tapAndSettle(tabNamed(other));
        expect(find.text(save), findsNothing);
        expect(find.text('Bulk Entry'), findsWidgets);
      }

      testApp('$tab: says so and closes', path: '/bulk-entry', (
        tester,
        api,
        app,
      ) async {
        await saveAndSwitch(tester, api);
        final before = api.expenses.length + api.income.length;
        api.held!.complete();
        await tester.settle();

        expect(api.expenses.length + api.income.length, before + 1);
        expect(find.text(saved), findsOneWidget);
        expect(find.byType(TabBar), findsNothing);
      });

      testApp('$tab: reports a failure and stays', path: '/bulk-entry', (
        tester,
        api,
        app,
      ) async {
        await saveAndSwitch(tester, api);
        api.weather = Weather.down;
        api.held!.complete();
        await tester.settle();

        expect(find.textContaining('Connection failed'), findsOneWidget);
        expect(find.byType(TabBar), findsOneWidget);
      });
    }
  });

  // Regression: when the request that failed with a 401 failed again after the
  // refresh, it never completed, and nor did any later failure.
  testApp('losing the connection right after a token refresh is reported', (
    tester,
    api,
    app,
  ) async {
    api.expireAccessToken(thenGoOffline: true);
    app.go('/profile');
    await tester.settle();
    expect(find.textContaining('Error loading profile'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(app.authBloc.state, isA<AuthAuthenticated>());
  });

  testApp('an ended session goes to login, whatever is open', (
    tester,
    api,
    app,
  ) async {
    app.go('/accounts');
    await tester.settle();
    await tester.tapAndSettle(find.byType(FloatingActionButton));
    expect(find.byType(AlertDialog), findsOneWidget);

    api.signedIn = false;
    await tester.pump(const Duration(seconds: 31));
    await tester.settle();
    expect(app.authBloc.state, isA<AuthUnauthenticated>());
    expect(find.text('Login'), findsWidgets);
    expect(find.byType(AlertDialog), findsNothing);
  });
}
