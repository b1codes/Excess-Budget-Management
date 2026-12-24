// The monkey in a real browser, against the real backend: slower than
// test/monkey, but with the real engine, plugins, fonts and API.
//
// The actions are saved to build/e2e/report.json.
//
// Run with `make monkey-e2e` from the repo root. Replay a failure with the
// seed it prints:
//   make monkey-e2e ARGS="--dart-define=SEED=123"
//
//   SEED            the seed (default: fixed). The real network's timing varies,
//                   so the actions repeat only roughly.
//   MONKEY_SECONDS  how long to go on for

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/auth/bloc/auth_event.dart';
import 'package:frontend/features/auth/bloc/auth_state.dart';

import 'support/e2e.dart';
import 'support/flows.dart';
import 'support/monkey.dart';

const _seed = int.fromEnvironment('SEED', defaultValue: 20260115);
const _seconds = int.fromEnvironment('MONKEY_SECONDS', defaultValue: 60);

void main() {
  initE2e();

  e2eTest('monkey seed $_seed', (tester) async {
    final app = await E2eApp.launch(tester);
    final email = uniqueEmail('monkey');
    await signUpThroughUi(tester, email);
    await _seedData(email);

    var stepsSignedOut = 0;
    final monkey = Monkey(
      tester,
      seed: _seed,
      sizes: const [kPhonePortrait, kPhoneLandscape, kTablet, kDesktop],
      textScales: const [1, 1.3, 2],
      beforeEachStep: () async {
        if (app.authBloc.state is AuthAuthenticated) stepsSignedOut = 0;
        if (stepsSignedOut++ < 15) return null;
        stepsSignedOut = 0;
        app.authBloc.add(AuthLoginRequested(email, kPassword));
        return 'signed back in';
      },
    );
    reportToDriver({
      'seed': _seed,
      'actions': monkey.log,
      'overflows': monkey.overflows,
      'flutterBugs': monkey.flutterBugs,
    });
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    await monkey.watch(() async {
      await monkey.run(duration: const Duration(seconds: _seconds));

      // Still usable afterwards: sign in and open every tab.
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      tester.view.reset();
      await app.close();
      await E2eApp.launch(tester);
      await submitLogin(tester, email, kPassword);
      for (final tab in ['Transactions', 'Accounts', 'Budget', 'Goals']) {
        await openTab(tester, tab);
        await tester.waitForGone(
          find
              .byWidgetPredicate(
                (w) => w is ProgressIndicator && w.value == null,
              )
              .hitTestable(),
        );
      }
    });
  }, timeout: const Duration(seconds: _seconds + 180));
}

/// Something on every tab to tap on.
Future<void> _seedData(String email) async {
  final api = await BackendProbe.signIn(email, kPassword);
  final account = await api.post('/accounts', {
    'name': 'Checking 🏦',
    'balance': '1500.00',
  });
  final category = await api.post('/budget/categories', {
    'name': 'Groceries',
    'limit_amount': '400.00',
  });
  await api.post('/expenses', {
    'budget_category_id': category['id'],
    'account_id': account['id'],
    'amount': '42.50',
    'description': 'Weekly shop',
    'date': '2026-01-14',
  });
  final goal = await api.post('/goals', {
    'name': 'A new laptop',
    'target_amount': '3000.00',
    'type': 'long_term',
  });
  await api.post('/goals/${goal['id']}/subgoals', {
    'name': 'Monitor',
    'target_amount': '500.00',
  });
}
