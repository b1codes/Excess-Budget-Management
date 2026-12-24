// Whole-app tests: BudgetApp from main.dart, wired by bootstrap() to a fake
// backend. They cover the startup auth check, the auth redirects and session
// expiry end to end through the real router.

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/accounts/bloc/account_bloc.dart';
import 'package:frontend/features/budget/bloc/budget_bloc.dart';
import 'package:frontend/features/dashboard/bloc/dashboard_bloc.dart';
import 'package:frontend/features/dashboard/bloc/dashboard_state.dart';
import 'package:frontend/core/api/api_exceptions.dart';
import 'package:frontend/core/router.dart';
import 'package:frontend/features/auth/bloc/auth_bloc.dart';
import 'package:frontend/features/auth/bloc/auth_event.dart';
import 'package:frontend/features/auth/bloc/auth_state.dart';
import 'package:frontend/features/auth/presentation/screens/login_screen.dart';
import 'package:frontend/features/auth/presentation/screens/signup_screen.dart';
import 'package:frontend/features/dashboard/presentation/screens/overview_tab.dart';
import 'package:frontend/features/goals/presentation/screens/goal_list_screen.dart';
import 'package:frontend/main.dart';
import 'package:mocktail/mocktail.dart';

import 'helpers/api_fixtures.dart';
import 'helpers/fake_api.dart';
import 'helpers/mocks.dart' show kProfile;

void main() {
  late ScriptedAdapter adapter;
  late MockTokenStore tokens;
  late bool signedIn;

  setUp(() {
    signedIn = false;
    adapter = ScriptedAdapter()
      ..fallback = (options) {
        final path = options.path;
        if (path == '/auth/me') {
          return signedIn ? (200, userJson()) : (401, {'detail': 'no'});
        }
        if (path == '/auth/login' || path == '/auth/signup') {
          final body = options.data as Map<String, dynamic>;
          if (body['password'] != 'correct horse') {
            return (401, {'detail': 'Invalid credentials'});
          }
          signedIn = true;
          return (path == '/auth/login' ? 200 : 201, authResultJson());
        }
        if (!signedIn) return (401, {'detail': 'expired'});
        return switch (path) {
          '/allocations/summary' => (
            200,
            {'totalSavings': 0, 'totalPurchases': 0},
          ),
          '/income/overtime/settings' => (200, overtimeSettingsJson()),
          '/income/overtime/projections' => (200, overtimeProjectionJson()),
          _ => (200, <dynamic>[]),
        };
      };
    tokens = MockTokenStore();
    when(() => tokens.readAccess()).thenAnswer((_) async => 'access');
    when(() => tokens.readRefresh()).thenAnswer((_) async => null);
    when(() => tokens.clear()).thenAnswer((_) async {});
    when(() => tokens.write(any(), any())).thenAnswer((_) async {});
  });

  Future<({BudgetApp app, AuthBloc authBloc})> pumpApp(
    WidgetTester tester, {
    Size size = const Size(1200, 900),
    bool settle = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dio = Dio(BaseOptions(baseUrl: 'http://test'))
      ..httpClientAdapter = adapter;
    final deps = bootstrap(dio: dio, tokenStore: tokens);
    final app = BudgetApp(apiClient: deps.apiClient, authBloc: deps.authBloc);
    await tester.pumpWidget(app);
    if (settle) await tester.pumpAndSettle();
    addTearDown(() async {
      // Unmount so polling timers are cancelled before the test ends.
      await tester.pumpWidget(const SizedBox.shrink());
      await deps.authBloc.close();
    });
    return (app: app, authBloc: deps.authBloc);
  }

  testWidgets('shows the login screen when there is no session', (
    tester,
  ) async {
    final (:app, :authBloc) = await pumpApp(tester);

    expect(authBloc.state, isA<AuthUnauthenticated>());
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(app.apiClient.tokenStore, same(tokens));
  });

  testWidgets('goes to the dashboard when the session is valid', (
    tester,
  ) async {
    signedIn = true;
    final (app: _, :authBloc) = await pumpApp(tester);

    expect(authBloc.state, isA<AuthAuthenticated>());
    expect(find.byType(OverviewTab), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
  });

  // Regression: until /auth/me answered, the router took the user for signed
  // out. Every launch flashed the login screen, and a deep link or a browser
  // refresh ended up on the overview.
  testWidgets('waits for the session check before showing a page', (
    tester,
  ) async {
    signedIn = true;
    tester.platformDispatcher.defaultRouteNameTestValue = '/goals';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    final token = Completer<String?>();
    when(() => tokens.readAccess()).thenAnswer((_) => token.future);
    final (app: _, :authBloc) = await pumpApp(tester, settle: false);
    // If this test fails early, closing the bloc would wait for the token.
    addTearDown(() {
      if (!token.isCompleted) token.complete('access');
    });
    await tester.pump(const Duration(seconds: 1));

    expect(authBloc.state, isA<AuthInitial>());
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);

    token.complete('access');
    // One frame at a time, to see any page that only shows for a moment.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(LoginScreen), findsNothing);
    }
    await tester.pumpAndSettle();
    expect(find.byType(GoalListScreen), findsOneWidget);
  });

  // Regression: the router didn't listen to AuthBloc, so signing out left
  // the user where they were.
  testWidgets('signing out returns to the login screen', (tester) async {
    signedIn = true;
    final (app: _, :authBloc) = await pumpApp(tester);
    expect(find.byType(OverviewTab), findsOneWidget);

    authBloc.add(AuthLogoutRequested());
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
    verify(() => tokens.clear()).called(greaterThanOrEqualTo(1));
  });

  // Regression: main.dart's onUnauthenticated was a no-op, so an expired
  // session left the app "signed in" with every request failing.
  testWidgets('an expired session signs the user out', (tester) async {
    signedIn = true;
    final (app: app, :authBloc) = await pumpApp(tester);
    expect(find.byType(OverviewTab), findsOneWidget);

    signedIn = false; // access token now rejected, and there's no refresh
    // Don't await the request directly: inside testWidgets it only completes
    // as the fake clock is pumped.
    Object? error;
    app.apiClient.get<dynamic>('/accounts').catchError((Object e) {
      error = e;
      return Response<dynamic>(requestOptions: RequestOptions());
    });
    await tester.pumpAndSettle();

    expect(error, isA<ApiAuthException>());
    expect(authBloc.state, isA<AuthUnauthenticated>());
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  Finder navTo(String label) => find.descendant(
    of: find.byType(NavigationRail),
    matching: find.text(label),
  );

  // Regression: the app-wide blocs outlived the session, so the next user to
  // sign in saw the previous user's overview, and the old polls kept going
  // (found by the E2E suite).
  testWidgets('signing out clears the app-wide blocs', (tester) async {
    signedIn = true;
    final (app: _, :authBloc) = await pumpApp(tester);
    BuildContext ctx() => tester.element(find.byType(Navigator).first);
    expect(ctx().read<DashboardBloc>().state, isA<DashboardDataLoaded>());

    await tester.tap(navTo('Accounts'));
    await tester.pumpAndSettle();
    expect(ctx().read<AccountBloc>().state, isA<AccountLoaded>());

    authBloc.add(AuthLogoutRequested());
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(ctx().read<DashboardBloc>().state, isA<DashboardInitial>());
    expect(ctx().read<AccountBloc>().state, isA<AccountInitial>());
    expect(ctx().read<BudgetBloc>().state, isA<BudgetInitial>());

    // No poll is left running: nothing is requested while signed out.
    final before = adapter.requests.length;
    await tester.pump(const Duration(minutes: 2));
    expect(adapter.requests.length, before);
  });

  // Regression: the overview loaded its metrics once and stayed mounted, so
  // changes made in other tabs never showed (found by the E2E suite).
  testWidgets('going back to the overview reloads its metrics', (tester) async {
    signedIn = true;
    await pumpApp(tester);
    int allocationLoads() =>
        adapter.requests.where((r) => r.path == '/allocations').length;
    final loads = allocationLoads();

    await tester.tap(navTo('Overview'));
    await tester.pumpAndSettle();
    expect(allocationLoads(), loads, reason: 'already on the overview');

    await tester.tap(navTo('Accounts'));
    await tester.pumpAndSettle();
    await tester.tap(navTo('Overview'));
    await tester.pumpAndSettle();
    expect(allocationLoads(), loads + 1);
  });

  group('authRedirect', () {
    const authed = AuthAuthenticated(kProfile);

    test('sends signed-out users to /login from any app page', () {
      for (final s in [AuthInitial(), AuthLoading(), AuthUnauthenticated()]) {
        expect(authRedirect(s, Uri.parse('/')), '/login');
        expect(authRedirect(s, Uri.parse('/goals/overtime')), '/login');
      }
    });

    test('lets signed-out users stay on /login and /signup', () {
      expect(authRedirect(AuthUnauthenticated(), Uri.parse('/login')), isNull);
      expect(
        authRedirect(AuthUnauthenticated(), Uri.parse('/signup?ref=x')),
        isNull,
      );
    });

    test('bounces signed-in users off /login and /signup', () {
      expect(authRedirect(authed, Uri.parse('/login')), '/');
      expect(authRedirect(authed, Uri.parse('/signup')), '/');
    });

    test('lets everyone reset a password', () {
      for (final s in [AuthUnauthenticated(), authed]) {
        expect(authRedirect(s, Uri.parse('/forgot-password')), isNull);
        expect(authRedirect(s, Uri.parse('/reset?token=x')), isNull);
      }
    });

    test('leaves signed-in users on app pages', () {
      expect(authRedirect(authed, Uri.parse('/accounts')), isNull);
      expect(authRedirect(authed, Uri.parse('/profile')), isNull);
    });
  });

  testWidgets('the signup link opens the signup screen', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Sign up'));
    await tester.pumpAndSettle();
    expect(find.byType(SignupScreen), findsOneWidget);
  });

  group('signing in', () {
    testWidgets('a wrong password shows the error and stays on login', (
      tester,
    ) async {
      await pumpApp(tester);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'user@example.com');
      await tester.enterText(fields.at(1), 'wrong');
      await tester.tap(find.text('Login'));
      await tester.pumpAndSettle();
      expect(find.text('Invalid credentials'), findsOneWidget);
      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('the right password opens the dashboard', (tester) async {
      await pumpApp(tester);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'user@example.com');
      await tester.enterText(fields.at(1), 'correct horse');
      await tester.tap(find.text('Login'));
      await tester.pumpAndSettle();
      expect(find.byType(OverviewTab), findsOneWidget);
      verify(() => tokens.write('access-token', 'refresh-token')).called(1);
    });

    testWidgets('signing up opens the dashboard', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('Sign up'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Email'),
        'new@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Password'),
        'wrong',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign Up'));
      await tester.pumpAndSettle();
      expect(find.text('Invalid credentials'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Password'),
        'correct horse',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign Up'));
      await tester.pumpAndSettle();
      expect(find.byType(OverviewTab), findsOneWidget);
    });

    testWidgets('the signup screen links back to login', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('Sign up'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Already have an account? Login'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
    });
  });

  group('navigation', () {
    // Regression: the list loaded once, so transactions added on another tab
    // were missing from it until the app was restarted.
    testWidgets('the ledger reloads when it is shown again', (tester) async {
      signedIn = true;
      var expenses = [expenseJson(description: 'Groceries')];
      var income = [extraIncomeJson(description: 'Bonus')];
      final answer = adapter.fallback!;
      adapter.fallback = (o) => switch (o.path) {
        '/expenses' => (200, expenses),
        '/income/extra' => (200, income),
        _ => answer(o),
      };
      await pumpApp(tester, size: const Size(1400, 1000));
      Future<void> open(String label) async {
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      await open('Transactions');
      await open('Income');
      expect(find.text('Bonus'), findsOneWidget);

      await open('Accounts');
      expenses = [expenseJson(description: 'Cinema')];
      income = [extraIncomeJson(description: 'Refund')];
      await open('Transactions');
      expect(find.text('Refund'), findsOneWidget);
      await open('Expenses');
      expect(find.text('Cinema'), findsOneWidget);
      expect(find.text('Groceries'), findsNothing);
    });

    Future<void> visitEveryTab(WidgetTester tester) async {
      for (final (label, marker) in [
        ('Transactions', 'Transactions Ledger'),
        ('Accounts', 'No accounts found. Add one!'),
        ('Budget', 'No categories yet'),
        ('Goals', 'No goals yet. Add one to start saving!'),
        ('Overview', 'Financial Overview'),
      ]) {
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
        expect(find.text(marker), findsOneWidget, reason: label);
      }
    }

    // Regression: every tab's FAB used the default hero tag. The shell keeps
    // visited tabs mounted, so opening Profile after visiting several tabs
    // failed with "multiple heroes that share the same tag".
    testWidgets('wide: the side rail reaches every section and the profile', (
      tester,
    ) async {
      signedIn = true;
      await pumpApp(tester, size: const Size(1400, 1000));
      await visitEveryTab(tester);

      await tester.tap(find.byTooltip('Profile Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Profile Settings'), findsWidgets);
    });

    testWidgets('compact: the bottom bar reaches every section', (
      tester,
    ) async {
      signedIn = true;
      await pumpApp(tester, size: const Size(400, 900));
      await visitEveryTab(tester);
      await tester.tap(find.byTooltip('Profile Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Logout'), findsOneWidget);
    });

    testWidgets('opens overtime, history and bulk entry', (tester) async {
      signedIn = true;
      await pumpApp(tester, size: const Size(1400, 1400));

      await tester.tap(find.byTooltip('Allocation History'));
      await tester.pumpAndSettle();
      expect(find.text('No allocations yet'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Bulk Entry').last);
      await tester.pumpAndSettle();
      expect(find.text('Save All Expenses'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Goals').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overtime Accelerator'));
      await tester.pumpAndSettle();
      expect(find.text('Earnings Profile'), findsOneWidget);
    });
  });
}
