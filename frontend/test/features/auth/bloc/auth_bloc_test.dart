import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api/api_exceptions.dart';
import 'package:frontend/features/auth/bloc/auth_bloc.dart';
import 'package:frontend/features/auth/bloc/auth_event.dart';
import 'package:frontend/features/auth/bloc/auth_state.dart';
import 'package:mocktail/mocktail.dart';

import '../../../helpers/mocks.dart';

void main() {
  late MockAuthService auth;

  setUp(() => auth = MockAuthService());

  AuthBloc build() => AuthBloc(authService: auth);

  test('starts in AuthInitial', () {
    expect(build().state, isA<AuthInitial>());
  });

  group('AuthCheckRequested', () {
    blocTest<AuthBloc, AuthState>(
      'emits AuthAuthenticated when a session exists',
      setUp: () =>
          when(() => auth.currentUser()).thenAnswer((_) async => kProfile),
      build: build,
      act: (b) => b.add(AuthCheckRequested()),
      expect: () => [const AuthAuthenticated(kProfile)],
    );

    blocTest<AuthBloc, AuthState>(
      'emits AuthUnauthenticated when there is no session',
      setUp: () => when(() => auth.currentUser()).thenAnswer((_) async => null),
      build: build,
      act: (b) => b.add(AuthCheckRequested()),
      expect: () => [AuthUnauthenticated()],
    );

    // Regression: a network error used to escape the handler and leave the
    // bloc in AuthInitial.
    blocTest<AuthBloc, AuthState>(
      'emits AuthUnauthenticated when the check fails, e.g. offline',
      setUp: () => when(
        () => auth.currentUser(),
      ).thenThrow(const ApiNetworkException('offline')),
      build: build,
      act: (b) => b.add(AuthCheckRequested()),
      expect: () => [AuthUnauthenticated()],
    );

    // The app shows a spinner until the check is over, so it has to end.
    blocTest<AuthBloc, AuthState>(
      'emits AuthUnauthenticated, and reports it, on an unexpected error',
      setUp: () =>
          when(() => auth.currentUser()).thenThrow(StateError('bad storage')),
      build: build,
      act: (b) => b.add(AuthCheckRequested()),
      expect: () => [AuthUnauthenticated()],
      errors: () => [isA<StateError>()],
    );
  });

  group('AuthLoginRequested', () {
    blocTest<AuthBloc, AuthState>(
      'emits loading, then authenticated',
      setUp: () => when(
        () => auth.signIn('a@b.com', 'pw'),
      ).thenAnswer((_) async => kProfile),
      build: build,
      act: (b) => b.add(const AuthLoginRequested('a@b.com', 'pw')),
      expect: () => [AuthLoading(), const AuthAuthenticated(kProfile)],
    );

    blocTest<AuthBloc, AuthState>(
      'emits the server message on failure',
      setUp: () => when(
        () => auth.signIn(any(), any()),
      ).thenThrow(const ApiAuthException('Invalid credentials')),
      build: build,
      act: (b) => b.add(const AuthLoginRequested('a@b.com', 'bad')),
      expect: () => [AuthLoading(), const AuthError('Invalid credentials')],
    );
  });

  group('AuthSignupRequested', () {
    blocTest<AuthBloc, AuthState>(
      'emits loading, then authenticated',
      setUp: () => when(
        () => auth.signUp('new@b.com', 'longpassword'),
      ).thenAnswer((_) async => kProfile),
      build: build,
      act: (b) => b.add(const AuthSignupRequested('new@b.com', 'longpassword')),
      expect: () => [AuthLoading(), const AuthAuthenticated(kProfile)],
    );

    blocTest<AuthBloc, AuthState>(
      'emits the server message on a conflict',
      setUp: () => when(
        () => auth.signUp(any(), any()),
      ).thenThrow(const ApiConflictException('Email already registered')),
      build: build,
      act: (b) => b.add(const AuthSignupRequested('dup@b.com', 'x')),
      expect: () => [
        AuthLoading(),
        const AuthError('Email already registered'),
      ],
    );

    blocTest<AuthBloc, AuthState>(
      'can be tried again after a failure',
      setUp: () {
        final answers = [
          () async => throw const ApiNetworkException('Connection failed'),
          () async => kProfile,
        ];
        when(
          () => auth.signUp(any(), any()),
        ).thenAnswer((_) => answers.removeAt(0)());
      },
      build: build,
      act: (b) async {
        b.add(const AuthSignupRequested('new@b.com', 'longpassword'));
        await b.stream.firstWhere((state) => state is AuthError);
        b.add(const AuthSignupRequested('new@b.com', 'longpassword'));
      },
      expect: () => [
        AuthLoading(),
        const AuthError('Connection failed'),
        AuthLoading(),
        const AuthAuthenticated(kProfile),
      ],
    );
  });

  blocTest<AuthBloc, AuthState>(
    'AuthLogoutRequested clears the session and emits unauthenticated',
    setUp: () => when(() => auth.signOut()).thenAnswer((_) async {}),
    build: build,
    seed: () => const AuthAuthenticated(kProfile),
    act: (b) => b.add(AuthLogoutRequested()),
    expect: () => [AuthLoading(), AuthUnauthenticated()],
    verify: (_) => verify(() => auth.signOut()).called(1),
  );

  test('event and state equality', () {
    expect(
      const AuthLoginRequested('a', 'b'),
      const AuthLoginRequested('a', 'b'),
    );
    expect(const AuthLoginRequested('a', 'b').props, ['a', 'b']);
    expect(const AuthSignupRequested('a', 'b').props, ['a', 'b']);
    expect(AuthCheckRequested().props, isEmpty);
    expect(const AuthError('m').props, ['m']);
    expect(const AuthAuthenticated(kProfile).props, ['42']);
  });
}
