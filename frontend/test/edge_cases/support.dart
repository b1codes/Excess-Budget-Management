import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../contract/openapi_contract.dart';
import '../helpers/ignore_overflows.dart';
import '../helpers/stateful_api.dart';
import '../helpers/stateful_app.dart';

const phone = Size(390, 844);
const phoneLandscape = Size(844, 390);
const tablet = Size(820, 1180);
const desktop = Size(1440, 900);

final _contract = OpenApiContract.load();

/// A test of the whole app on [path], with sample data.
void testApp(
  String description,
  Future<void> Function(WidgetTester tester, StatefulApi api, StatefulApp app)
  body, {
  String path = '/',
  Size size = desktop,
  bool signedIn = true,
}) {
  testWidgets(description, (tester) async {
    await ignoringOverflows(() async {
      final api = StatefulApi(_contract)
        ..seedSampleData()
        ..signedIn = signedIn;
      final app = await pumpStatefulApp(tester, api, size: size);
      if (path != '/') {
        app.go(path);
        await tester.settle();
      }
      api.requests.clear();
      await body(tester, api, app);
    });
  });
}

extension EdgeCaseActions on WidgetTester {
  /// Lets requests, transitions and their follow-ups finish. Not
  /// pumpAndSettle, which never returns while a progress indicator spins.
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await pump(const Duration(milliseconds: 250));
    }
  }

  /// Two taps before the app has drawn a frame to show it got the first.
  Future<void> tapTwice(Finder finder) async {
    final at = getCenter(finder);
    await tapAt(at);
    await tapAt(at);
    await settle();
  }

  Future<void> tapAndSettle(Finder finder) async {
    await tap(finder);
    await settle();
  }

  Future<void> back() async {
    await binding.handlePopRoute();
    await settle();
  }
}

/// The button labelled [label], in the dialog or sheet on top.
Finder button(String label) => find
    .ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    )
    .last;

extension CountRequests on StatefulApi {
  int count(String method, [String path = '']) =>
      requests.where((r) => r.startsWith('$method /$path')).length;
}
