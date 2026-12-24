import 'dart:async';
import 'package:dio/dio.dart';
import 'auth_token_store.dart';

class AuthInterceptor extends QueuedInterceptor {
  AuthInterceptor({
    required this.dio,
    required this.tokenStore,
    required this.onUnauthenticated,
  }) : _refreshDio = Dio(
         BaseOptions(
           baseUrl: dio.options.baseUrl,
           connectTimeout: dio.options.connectTimeout,
           receiveTimeout: dio.options.receiveTimeout,
           headers: Map.of(dio.options.headers),
           contentType: dio.options.contentType,
           responseType: dio.options.responseType,
         ),
       ) {
    // Share the same adapter so tests can mock the refresh endpoint too.
    _refreshDio.httpClientAdapter = dio.httpClientAdapter;
  }

  final Dio dio;
  final Dio _refreshDio;
  final AuthTokenStore tokenStore;
  final FutureOr<void> Function() onUnauthenticated;
  Future<void>? _inflightRefresh;

  /// The endpoints that work without a session. Every other request,
  /// including /auth/me, carries the access token and is refreshed on a 401.
  static const publicPaths = {
    '/auth/signup',
    '/auth/login',
    '/auth/refresh',
    '/auth/password-reset/request',
    '/auth/password-reset/confirm',
  };

  static bool _isPublic(RequestOptions options) {
    final path = options.uri.path;
    return publicPaths.any(path.endsWith);
  }

  static bool _isTemporary(DioException e) {
    final status = e.response?.statusCode;
    return status == null || status == 429 || status >= 500;
  }

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    // Regression: this used to skip every path containing /auth/, so
    // /auth/me never had a token. The startup session check always failed,
    // signing the user out on every launch, and the profile screen couldn't
    // load or save.
    if (_isPublic(options)) return handler.next(options);
    final token = await tokenStore.readAccess();
    if (token != null) options.headers['Authorization'] = 'Bearer $token';
    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    if (err.response?.statusCode != 401 || _isPublic(err.requestOptions)) {
      return handler.next(err);
    }
    try {
      await (_inflightRefresh ??= _refresh());
    } catch (e) {
      // Only a refused refresh token ends the session. If the server was
      // unreachable, failing or rate limiting (429), it's still good: keep it
      // and report that error, so the user can try again.
      if (e is DioException && _isTemporary(e)) return handler.next(e);
      await tokenStore.clear();
      await onUnauthenticated();
      return handler.next(err);
    } finally {
      _inflightRefresh = null;
    }
    // Regression: the retry went through [dio], whose error queue waits for
    // this handler. When the retry failed too (offline, a 422, a 500), it hung,
    // and so did every later error: the app loaded forever. The separate
    // instance has no queue, so a failure comes back here to be passed on.
    final options = err.requestOptions;
    options.headers['Authorization'] =
        'Bearer ${await tokenStore.readAccess()}';
    try {
      handler.resolve(await _refreshDio.fetch<dynamic>(options));
    } on DioException catch (retryError) {
      handler.next(retryError);
    }
  }

  Future<void> _refresh() async {
    final refresh = await tokenStore.readRefresh();
    if (refresh == null) throw StateError('no refresh token');
    // Use a separate Dio instance (no interceptors) to avoid deadlocking the
    // QueuedInterceptor error queue when the refresh call itself fails.
    final r = await _refreshDio.post<Map<String, dynamic>>(
      '/auth/refresh',
      data: {'refresh': refresh},
    );
    await tokenStore.write(
      r.data!['access'] as String,
      r.data!['refresh'] as String,
    );
  }
}
