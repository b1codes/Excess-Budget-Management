// The widget-test monkey: the whole app, with a fake API that remembers, under
// a seeded stream of random input and bad network. See
// integration_test/support/monkey.dart for what it does.
//
// Replay a failure with the seed and start it prints:
//   tool/monkey.sh --plain-name 'from goals'   (with SEED=123 in front)
//
//   SEED          the seed (default: fixed, so CI runs are repeatable)
//   MONKEY_STEPS  actions per session
@Tags(['monkey'])
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/auth/bloc/auth_event.dart';
import 'package:frontend/features/auth/bloc/auth_state.dart';

import '../../integration_test/support/e2e.dart' show screenText;
import '../../integration_test/support/monkey.dart';
import '../contract/openapi_contract.dart';
import '../helpers/stateful_api.dart';
import '../helpers/stateful_app.dart';

const _seed = int.fromEnvironment('SEED', defaultValue: 20260115);
const _steps = int.fromEnvironment('MONKEY_STEPS', defaultValue: 400);

/// Where a session starts. It wanders off from there.
const _starts = {
  'login': '/login',
  'signup': '/signup',
  'overview': '/',
  'transactions': '/transactions',
  'accounts': '/accounts',
  'budget': '/budget',
  'goals': '/goals',
  'overtime': '/goals/overtime',
  'allocation history': '/history',
  'bulk entry': '/bulk-entry',
  'profile': '/profile',
};

void main() {
  final contract = OpenApiContract.load();

  for (final (index, MapEntry(key: name, value: path))
      in _starts.entries.indexed) {
    // Alternate the first layout; sessions resize as they go.
    final size = (index + _seed).isEven ? kPhonePortrait : kDesktop;
    testWidgets('from $name', (tester) async {
      final seed = _seed * 100 + index;
      final signedIn = path != '/login' && path != '/signup';
      final api = StatefulApi(contract, seed: seed)
        ..seedSampleData()
        ..signedIn = signedIn;
      final app = await pumpStatefulApp(tester, api, size: size);

      // Logging out, or an expired session, would otherwise leave the monkey
      // at the login screen until it guesses its way back in.
      var stepsSignedOut = 0;
      final monkey = Monkey(
        tester,
        seed: seed,
        beforeEachStep: () async {
          if (app.authBloc.state is AuthAuthenticated) stepsSignedOut = 0;
          if (stepsSignedOut++ < 30) return null;
          stepsSignedOut = 0;
          // Close whatever is open over the login form first, as a user
          // would have had to.
          await tester.binding.handlePopRoute();
          await tester.pump(const Duration(seconds: 1));
          api
            ..signedIn = true
            ..weather = Weather.good;
          app.authBloc.add(AuthLoginRequested('user@example.com', 'secret'));
          return 'signed back in';
        },
        sizes: const [kPhonePortrait, kPhoneLandscape, kTablet, kDesktop],
        textScales: const [1, 1, 1.3, 2],
        extraActions: {
          'network': (random) {
            api.weather = Weather.all[random.nextInt(Weather.all.length)];
            return api.weather.name;
          },
          'network back': (_) {
            api.weather = Weather.good;
            return '';
          },
          'session expires': (random) {
            if (random.nextInt(3) > 0) return '(not now)';
            api.signedIn = false;
            return '';
          },
          'go to': (random) {
            final paths = _starts.values.toList();
            final to = paths[random.nextInt(paths.length)];
            app.go(to);
            return to;
          },
        },
      );
      try {
        await monkey.watch(() async {
          app.go(path);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          await monkey.run(steps: _steps);
          await _expectRecovers(tester, api, app);
        });
      } catch (e) {
        _report(name, seed, monkey, '$e');
        rethrow;
      }
      if (monkey.flutterBugs.isNotEmpty) {
        // ignore: avoid_print
        print('Known Flutter bugs hit from $name: ${monkey.flutterBugs}');
      }
      if (monkey.overflows.isNotEmpty) {
        // ignore: avoid_print
        print(
          'Overflows from $name (not failures, see Monkey.overflows):\n'
          '${monkey.overflows.entries.map((e) => '  ${e.value}x ${e.key}').join('\n')}',
        );
      }
    });
  }
}

/// Whatever the monkey did, once the network is fine again the app has to be
/// usable: every tab opens and finishes loading.
Future<void> _expectRecovers(
  WidgetTester tester,
  StatefulApi api,
  StatefulApp app,
) async {
  api
    ..weather = Weather.good
    ..signedIn = true;
  tester.platformDispatcher.clearTextScaleFactorTestValue();
  tester.view.physicalSize = kDesktop;
  // Long enough for the slowest response, and for the polls to run.
  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
  }

  await settle();
  if (app.authBloc.state is! AuthAuthenticated) {
    // Close anything left open over the login form.
    await tester.binding.handlePopRoute();
    app.go('/login');
    await settle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'user@example.com');
    await tester.enterText(fields.at(1), 'correct horse');
    await tester.tap(find.widgetWithText(FilledButton, 'Login'));
    await settle();
  }
  expect(app.authBloc.state, isA<AuthAuthenticated>());
  for (final path in ['/', '/transactions', '/accounts', '/budget', '/goals']) {
    app.go(path);
    await settle();
    expect(
      find
          .byWidgetPredicate((w) => w is ProgressIndicator && w.value == null)
          .hitTestable(),
      findsNothing,
      reason: '$path is still loading 40 seconds after the network came back',
    );
    expect(tester.takeException(), isNull, reason: path);
  }
}

/// Prints how to replay the failure, and saves the full log for CI to upload.
void _report(String name, int seed, Monkey monkey, String error) {
  final file = File('build/monkey/${name.replaceAll(' ', '-')}-seed$_seed.log')
    ..createSync(recursive: true)
    ..writeAsStringSync(
      [
        'SEED=$_seed MONKEY_STEPS=$_steps session "from $name"',
        ...monkey.log,
        error,
        'On screen:',
        screenText(),
      ].join('\n'),
    );
  final tail = monkey.log.skip(
    monkey.log.length > 25 ? monkey.log.length - 25 : 0,
  );
  // ignore: avoid_print
  print(
    'MONKEY FAILED. SEED=$_seed, session "from $name". Replay with:\n'
    '  SEED=$_seed MONKEY_STEPS=$_steps frontend/tool/monkey.sh '
    "--plain-name 'from $name'\n"
    'Full log: ${file.path}\nLast actions:\n  ${tail.join('\n  ')}\n'
    'On screen:\n${screenText()}',
  );
}
