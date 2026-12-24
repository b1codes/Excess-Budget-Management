import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:frontend/core/api/api_exceptions.dart';
import '../models/profile.dart';
import '../services/auth_service.dart';
import 'auth_event.dart';
import 'auth_state.dart';

class AuthBloc extends Bloc<AuthEvent, AuthState> {
  final AuthService authService;

  AuthBloc({required this.authService}) : super(AuthInitial()) {
    on<AuthCheckRequested>((event, emit) async {
      try {
        final user = await authService.currentUser();
        emit(user != null ? AuthAuthenticated(user) : AuthUnauthenticated());
      } catch (error, stackTrace) {
        // e.g. offline at launch. Whatever went wrong, show the login screen:
        // in AuthInitial the app only shows a spinner.
        if (error is! ApiException) addError(error, stackTrace);
        emit(AuthUnauthenticated());
      }
    });
    on<AuthLoginRequested>(
      (event, emit) =>
          _signIn(emit, () => authService.signIn(event.email, event.password)),
    );
    on<AuthSignupRequested>(
      (event, emit) =>
          _signIn(emit, () => authService.signUp(event.email, event.password)),
    );
    on<AuthLogoutRequested>((event, emit) async {
      emit(AuthLoading());
      await authService.signOut();
      emit(AuthUnauthenticated());
    });
  }

  bool _signingIn = false;

  /// Logs in or signs up with [request], one at a time.
  ///
  /// Regression: a double tap on Sign Up sent the request twice. The first one
  /// created the account, then the second one's "already exists" error sent the
  /// new user back to the login screen.
  Future<void> _signIn(
    Emitter<AuthState> emit,
    Future<UserProfile> Function() request,
  ) async {
    if (_signingIn) return;
    _signingIn = true;
    emit(AuthLoading());
    try {
      emit(AuthAuthenticated(await request()));
    } on ApiException catch (e) {
      emit(AuthError(e.message));
    } finally {
      _signingIn = false;
    }
  }
}
