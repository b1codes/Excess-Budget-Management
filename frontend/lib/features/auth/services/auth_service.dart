import 'package:frontend/core/api/api_client.dart';
import 'package:frontend/core/api/api_exceptions.dart';
import '../models/profile.dart';

class AuthService {
  AuthService(this._client);
  final ApiClient _client;

  Future<UserProfile> signUp(String email, String password) async {
    final r = await _client.post<Map<String, dynamic>>(
      '/auth/signup',
      body: {'email': email, 'password': password},
    );
    await _client.tokenStore.write(
      r.data!['access'] as String,
      r.data!['refresh'] as String,
    );
    return UserProfile.fromJson(r.data!['user'] as Map<String, dynamic>);
  }

  Future<UserProfile> signIn(String email, String password) async {
    final r = await _client.post<Map<String, dynamic>>(
      '/auth/login',
      body: {'email': email, 'password': password},
    );
    await _client.tokenStore.write(
      r.data!['access'] as String,
      r.data!['refresh'] as String,
    );
    return UserProfile.fromJson(r.data!['user'] as Map<String, dynamic>);
  }

  /// Has a reset link emailed to [email]. Succeeds whether or not there is an
  /// account, so that nobody can find out who has one.
  Future<void> requestPasswordReset(String email) => _client.post<void>(
    '/auth/password-reset/request',
    body: {'email': email},
  );

  /// Sets a new password with the [token] from a reset link. Throws an
  /// [ApiAuthException] if the link is invalid, expired or already used.
  Future<void> confirmPasswordReset(String token, String newPassword) =>
      _client.post<void>(
        '/auth/password-reset/confirm',
        body: {'token': token, 'new_password': newPassword},
      );

  Future<void> signOut() => _client.tokenStore.clear();

  Future<UserProfile?> currentUser() async {
    try {
      final r = await _client.get<Map<String, dynamic>>('/auth/me');
      return UserProfile.fromJson(r.data!);
    } on ApiAuthException {
      return null;
    }
  }
}
