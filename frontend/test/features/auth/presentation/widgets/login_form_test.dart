import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/auth/bloc/auth_bloc.dart';
import 'package:frontend/features/auth/bloc/auth_event.dart';
import 'package:frontend/features/auth/bloc/auth_state.dart';
import 'package:frontend/features/auth/presentation/widgets/login_form.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../helpers/widget_harness.dart';

void main() {
  group('LoginForm', () {
    late MockAuthBloc auth;

    setUpAll(() => registerFallbackValue(AuthLogoutRequested()));

    setUp(() {
      auth = MockAuthBloc();
      whenListen(
        auth,
        const Stream<AuthState>.empty(),
        initialState: AuthUnauthenticated(),
      );
    });

    Future<void> pumpForm(WidgetTester tester) => pumpHarness(
      tester,
      const SingleChildScrollView(child: LoginForm()),
      blocs: [BlocProvider<AuthBloc>.value(value: auth)],
      size: const Size(800, 1400),
    );

    testWidgets('requires both fields', (tester) async {
      await pumpForm(tester);
      await tester.tap(find.text('Login'));
      await tester.pump();
      expect(find.text('Please fill in all fields'), findsOneWidget);
      verifyNever(() => auth.add(any()));
    });

    testWidgets('submits email and password', (tester) async {
      await pumpForm(tester);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'a@b.com');
      await tester.enterText(fields.at(1), 'secret');
      await tester.tap(find.text('Login'));
      await tester.pump();
      verify(
        () => auth.add(const AuthLoginRequested('a@b.com', 'secret')),
      ).called(1);
    });

    testWidgets('forgot password explains it is not available yet', (
      tester,
    ) async {
      await pumpForm(tester);
      await tester.tap(find.text('Forgot Password?'));
      await tester.pump();
      expect(find.text('Forgot password not implemented yet'), findsOneWidget);
    });

    testWidgets('renders and toggles password visibility', (tester) async {
      await pumpForm(tester);
      expect(find.byType(TextField), findsNWidgets(2));
      expect(find.text('Login'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.visibility));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.visibility_off), findsOneWidget);
    });

    testWidgets('disables input while signing in', (tester) async {
      whenListen(
        auth,
        const Stream<AuthState>.empty(),
        initialState: AuthLoading(),
      );
      await pumpForm(tester);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final fields = tester.widgetList<TextField>(find.byType(TextField));
      expect(fields.every((f) => f.enabled == false), isTrue);
    });
  });
}
