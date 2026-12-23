// The whole app (BudgetApp, wired by bootstrap()) on top of a StatefulApi.

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/api/auth_token_store.dart';
import 'package:frontend/features/auth/bloc/auth_bloc.dart';
import 'package:frontend/main.dart';
import 'package:go_router/go_router.dart';

import 'stateful_api.dart';

/// Keeps the tokens in memory instead of in the platform's secure storage.
class InMemoryTokenStore extends AuthTokenStore {
  String? _access;
  String? _refresh;

  @override
  Future<String?> readAccess() async => _access;

  @override
  Future<String?> readRefresh() async => _refresh;

  @override
  Future<void> write(String access, String refresh) async {
    _access = access;
    _refresh = refresh;
  }

  @override
  Future<void> clear() async => _access = _refresh = null;
}

class StatefulApp {
  StatefulApp._(this.tester, this.authBloc);

  final WidgetTester tester;
  final AuthBloc authBloc;

  /// Navigates as a link or a typed URL would.
  void go(String path) =>
      GoRouter.of(tester.element(find.byType(Navigator).first)).go(path);
}

/// Pumps the app and waits for the first screen. Signed in if [api] is.
Future<StatefulApp> pumpStatefulApp(
  WidgetTester tester,
  StatefulApi api, {
  Size size = const Size(1440, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);

  final tokens = InMemoryTokenStore();
  if (api.signedIn) await tokens.write('access-1', 'refresh-1');
  final deps = bootstrap(
    dio:
        Dio(
            BaseOptions(
              baseUrl: 'http://test',
              headers: {'Content-Type': 'application/json'},
            ),
          )
          ..httpClientAdapter = api
          // Dio's default decodes large responses in an isolate, which never
          // answers under a widget test's fake clock.
          ..transformer = SyncTransformer(),
    tokenStore: tokens,
  );
  await tester.pumpWidget(
    BudgetApp(apiClient: deps.apiClient, authBloc: deps.authBloc),
  );
  addTearDown(() async {
    // Unmount so polling timers are cancelled before the test ends.
    await tester.pumpWidget(const SizedBox.shrink());
    await deps.authBloc.close();
  });
  // The session check, then the first screen's requests, then its content. Not
  // pumpAndSettle, which never returns while something is loading or polling.
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 500));
  }
  return StatefulApp._(tester, deps.authBloc);
}
