// Leaving a page, opening a dialog and going to another page, all before the
// first page has finished sliding away. Flutter ties a dialog to the page it's
// on top of, which then was the one leaving, so nothing closed the dialog.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/auth/bloc/auth_event.dart';
import 'package:frontend/features/auth/presentation/screens/login_screen.dart';

import '../contract/openapi_contract.dart';
import '../helpers/app_fonts.dart';
import '../helpers/stateful_api.dart';
import '../helpers/stateful_app.dart';

void main() {
  final contract = OpenApiContract.load();

  setUpAll(loadAppFonts);

  Future<StatefulApp> openAddAccount(WidgetTester tester) async {
    final app = await pumpStatefulApp(
      tester,
      StatefulApi(contract, seed: 1)..seedSampleData(),
      size: const Size(390, 844),
    );
    app.go('/accounts');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Profile Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('Add Account'), warnIfMissed: false);
    await tester.pump();
    expect(find.byType(AlertDialog), findsOneWidget);
    return app;
  }

  bool canGoBack(WidgetTester tester) => tester
      .stateList<NavigatorState>(find.byType(Navigator))
      .any((navigator) => navigator.canPop());

  testWidgets('closes when the session ends', (tester) async {
    final app = await openAddAccount(tester);

    app.authBloc.add(AuthLogoutRequested());
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(AlertDialog, skipOffstage: false), findsNothing);
    expect(canGoBack(tester), isFalse);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('closes when the URL changes', (tester) async {
    final app = await openAddAccount(tester);

    app.go('/profile');
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog, skipOffstage: false), findsNothing);
    expect(canGoBack(tester), isFalse);
  });
}
