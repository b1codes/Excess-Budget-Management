// The password reset pages in the whole app, from opening them to signing in
// again, with a fake backend.

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/auth/bloc/auth_state.dart';
import 'package:frontend/features/auth/presentation/screens/forgot_password_screen.dart';
import 'package:frontend/features/auth/presentation/screens/login_screen.dart';
import 'package:frontend/main.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/api_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/widget_harness.dart' show setScreenSize;

const _request = '/auth/password-reset/request';
const _confirm = '/auth/password-reset/confirm';

void main() {
  late ScriptedAdapter adapter;
  late MockTokenStore tokens;
  late bool signedIn;

  /// How the reset endpoints answer.
  late (int, Object?) reply;

  setUp(() {
    signedIn = false;
    reply = (204, null);
    adapter = ScriptedAdapter()
      ..fallback = (options) => switch (options.path) {
        _request || _confirm => reply,
        _ when !signedIn => (401, {'detail': 'no'}),
        '/auth/me' => (200, userJson()),
        '/allocations/summary' => (
          200,
          {'totalSavings': 0, 'totalPurchases': 0},
        ),
        _ => (200, <dynamic>[]),
      };
    tokens = MockTokenStore();
    when(() => tokens.readAccess()).thenAnswer((_) async => 'access');
    when(() => tokens.readRefresh()).thenAnswer((_) async => null);
    when(() => tokens.clear()).thenAnswer((_) async {});
  });

  /// Opens the app at [url], as following a link does.
  Future<AuthState Function()> open(WidgetTester tester, String url) async {
    setScreenSize(tester, const Size(390, 844));
    tester.platformDispatcher.defaultRouteNameTestValue = url;
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    final deps = bootstrap(
      dio: Dio(BaseOptions(baseUrl: 'http://test'))
        ..httpClientAdapter = adapter,
      tokenStore: tokens,
    );
    await tester.pumpWidget(
      BudgetApp(apiClient: deps.apiClient, authBloc: deps.authBloc),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await deps.authBloc.close();
    });
    await tester.pumpAndSettle();
    return () => deps.authBloc.state;
  }

  Iterable<Object?> sent(String path) =>
      adapter.requests.where((r) => r.path == path).map((r) => r.body);

  Future<void> submit(WidgetTester tester, String text, String button) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
  }

  group('asking for a link', () {
    testWidgets('is reached from the login page, and leads back', (
      tester,
    ) async {
      await open(tester, '/login');
      await tester.ensureVisible(find.text('Forgot Password?'));
      await tester.tap(find.text('Forgot Password?'));
      await tester.pumpAndSettle();
      expect(find.byType(ForgotPasswordScreen), findsOneWidget);

      await tester.tap(find.text('Back to Login'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('sends the trimmed address, without saying if it is known', (
      tester,
    ) async {
      await open(tester, '/forgot-password');
      await submit(tester, ' ada@example.com ', 'Send Link');

      expect(sent(_request), [
        {'email': 'ada@example.com'},
      ]);
      expect(find.text('Check Your Email'), findsOneWidget);
      expect(
        find.textContaining('If there is an account for ada@example.com'),
        findsOneWidget,
      );

      await tester.tap(find.text('Use another email'));
      await tester.pumpAndSettle();
      expect(find.text('Send Link'), findsOneWidget);
    });

    for (final text in ['', 'ada', 'ada@', 'a da@example.com']) {
      testWidgets('rejects "$text"', (tester) async {
        await open(tester, '/forgot-password');
        await submit(tester, text, 'Send Link');
        expect(find.text('Enter your email address'), findsOneWidget);
        expect(sent(_request), isEmpty);
      });
    }

    testWidgets('shows why it failed, and can be tried again', (tester) async {
      reply = (429, null);
      await open(tester, '/forgot-password');
      await submit(tester, 'ada@example.com', 'Send Link');
      expect(find.textContaining('Too many requests'), findsOneWidget);

      reply = (204, null);
      await tester.tap(find.text('Send Link'));
      await tester.pumpAndSettle();
      expect(find.text('Check Your Email'), findsOneWidget);
    });

    testWidgets('sends once while busy, and can be left', (tester) async {
      await open(tester, '/forgot-password');
      final gate = Completer<void>();
      adapter.hold = gate.future;
      await tester.enterText(find.byType(TextField), 'ada@example.com');
      await tester.tap(find.text('Send Link'));
      await tester.pump();
      expect(find.bySemanticsLabel('Sending the link'), findsOneWidget);
      expect(find.text('Send Link'), findsNothing);

      await tester.tap(find.text('Back to Login'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      gate.complete();
      await tester.pumpAndSettle();
      expect(sent(_request), hasLength(1));
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('opening the link', () {
    testWidgets('sets the password, then leads to the login page', (
      tester,
    ) async {
      await open(tester, '/reset?token=1.ab:cd:e-f_g');
      await submit(tester, 'correct horse', 'Save Password');

      expect(sent(_confirm), [
        {'token': '1.ab:cd:e-f_g', 'new_password': 'correct horse'},
      ]);
      expect(find.text('Password Changed'), findsOneWidget);
      await tester.tap(find.text('Log In'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('while signed in ends that session', (tester) async {
      signedIn = true;
      final state = await open(tester, '/reset?token=t');
      expect(state(), isA<AuthAuthenticated>());

      await submit(tester, 'correct horse', 'Save Password');
      expect(find.text('Password Changed'), findsOneWidget);
      expect(state(), isA<AuthUnauthenticated>());
      verify(() => tokens.clear()).called(1);
    });

    testWidgets('that expired offers a new one, and keeps the session', (
      tester,
    ) async {
      signedIn = true;
      reply = (401, {'detail': 'Invalid or expired reset token.'});
      final state = await open(tester, '/reset?token=old');
      await submit(tester, 'correct horse', 'Save Password');
      expect(find.text('This Link No Longer Works'), findsOneWidget);
      expect(state(), isA<AuthAuthenticated>());

      await tester.tap(find.text('Get a New Link'));
      await tester.pumpAndSettle();
      expect(find.byType(ForgotPasswordScreen), findsOneWidget);
    });

    testWidgets('without a token says so, until a good one is opened', (
      tester,
    ) async {
      await open(tester, '/reset');
      expect(find.text('This Link No Longer Works'), findsOneWidget);

      final context = tester.element(find.byType(Scaffold).first);
      GoRouter.of(context).go('/reset?token=new');
      await tester.pumpAndSettle();
      expect(find.text('Set a New Password'), findsOneWidget);
    });

    testWidgets('explains why a password is refused', (tester) async {
      await open(tester, '/reset?token=t');
      await submit(tester, 'short', 'Save Password');
      expect(find.text('Use at least 8 characters'), findsOneWidget);
      expect(sent(_confirm), isEmpty);

      reply = (
        400,
        {
          'error': {
            'code': 'weak_password',
            'message': 'This password is too common.',
          },
        },
      );
      await submit(tester, 'password', 'Save Password');
      expect(find.text('This password is too common.'), findsOneWidget);
    });

    testWidgets('lets the password be shown', (tester) async {
      await open(tester, '/reset?token=t');
      TextField field() => tester.widget(find.byType(TextField));
      expect(field().obscureText, isTrue);
      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      expect(field().obscureText, isFalse);
    });
  });
}
