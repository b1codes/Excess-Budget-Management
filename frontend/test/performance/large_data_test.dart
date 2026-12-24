// The heaviest screens with a lot of data: what a screen builds, requests and
// rebuilds must not depend on how much there is, only on what fits on screen.
//
// This counts work instead of timing it. The counts are the same on every
// machine, so one extra widget per row is enough to fail. They don't say how
// many milliseconds a frame takes: tests run unoptimized debug code without a
// GPU. For that, profile a real device (`flutter run --profile`).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../contract/openapi_contract.dart';
import '../edge_cases/support.dart';
import '../helpers/app_fonts.dart';
import '../helpers/stateful_api.dart';
import '../helpers/stateful_app.dart';

/// Both are more than fits on any of the screens.
const _some = 30;
const _many = 300;

/// A screen, and how to get there: a path, then something to tap.
///
/// [perItem] is for screens that do build widgets for data that is out of
/// sight: at most how many, for each item more. Known and accepted for now.
/// Lower it when one improves, and don't add new ones: use a lazy list
/// (ListView.builder, SliverList) without `shrinkWrap`.
typedef _Screen = ({String path, String? tap, int perItem});

const Map<String, _Screen> _screens = {
  'overview': (path: '/', tap: null, perItem: 0),
  'allocation history': (path: '/history', tap: null, perItem: 0),
  'expenses': (path: '/transactions', tap: null, perItem: 0),
  'income': (path: '/transactions', tap: 'Income', perItem: 0),
  'accounts': (path: '/accounts', tap: null, perItem: 0),
  'account detail': (path: '/accounts', tap: 'Account 0', perItem: 0),
  'budget': (path: '/budget', tap: null, perItem: 0),
  // Regression: built a row for every transaction the category ever had.
  'category detail': (path: '/budget', tap: 'Category 0', perItem: 0),
  'goals': (path: '/goals', tap: null, perItem: 0),
  // Every subgoal. A goal rarely has more than a handful.
  'goal detail': (path: '/goals', tap: 'Goal 0', perItem: 150),
  // Flutter's dropdowns build every choice even while closed: goals here,
  // accounts and categories in bulk entry.
  'overtime': (path: '/goals/overtime', tap: null, perItem: 30),
  'bulk entry': (path: '/bulk-entry', tap: null, perItem: 30),
};

typedef _Work = ({int widgets, List<String> requests, int rebuilds});

void main() {
  setUpAll(loadAppFonts);
  final contract = OpenApiContract.load();

  Future<StatefulApi> open(
    WidgetTester tester,
    _Screen screen,
    int items,
    Size size,
  ) async {
    final api = StatefulApi(contract)..seedMany(items);
    final app = await pumpStatefulApp(tester, api, size: size);
    app.go(screen.path);
    await tester.settle();
    if (screen.tap case final label?) {
      await tester.tap(find.text(label).first);
      await tester.settle();
    }
    return api;
  }

  Future<_Work> measure(
    WidgetTester tester,
    _Screen screen,
    int items,
    Size size,
  ) async {
    final api = await open(tester, screen, items, size);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final widgets = tester.allElements.length;
    final requests = [...api.requests];
    final rebuilds = await tester.countRebuilds(() async {
      await tester.pump(const Duration(seconds: 31)); // lists poll every 30
      await tester.settle();
    });
    await tester.pumpWidget(const SizedBox.shrink());
    return (widgets: widgets, requests: requests, rebuilds: rebuilds);
  }

  for (final (layout, size) in [('phone', phone), ('desktop', desktop)]) {
    for (final MapEntry(key: name, value: screen) in _screens.entries) {
      testWidgets('$name ($layout) does no more work for more data', (
        tester,
      ) async {
        final some = await measure(tester, screen, _some, size);
        final many = await measure(tester, screen, _many, size);

        final perItem = (many.widgets - some.widgets) / (_many - _some);
        expect(
          perItem,
          screen.perItem == 0 ? 0 : lessThanOrEqualTo(screen.perItem),
          reason:
              '${some.widgets} widgets with $_some items, ${many.widgets} with '
              '$_many. Is a list building rows that are out of sight?',
        );
        expect(
          many.requests,
          some.requests,
          reason: 'More data takes more requests. Is there one per row?',
        );
        expect(
          many.rebuilds,
          0,
          reason: 'Rebuilt by a poll that brought nothing new.',
        );
      });
    }
  }

  // Known: a keystroke rebuilds every row on screen, with every choice in its
  // dropdowns. As with perItem, this may only go down.
  testWidgets('typing in bulk entry', (tester) async {
    Future<int> typing(int items) async {
      await open(tester, _screens['bulk entry']!, items, phone);
      final rebuilds = await tester.countRebuilds(() async {
        await tester.enterText(find.byType(TextField).first, '7');
        await tester.pump();
      });
      await tester.pumpWidget(const SizedBox.shrink());
      return rebuilds;
    }

    final some = await typing(_some);
    final many = await typing(_many);

    expect((many - some) / (_many - _some), lessThanOrEqualTo(15));
  });
}

extension on WidgetTester {
  /// How many widgets rebuild during [action].
  Future<int> countRebuilds(Future<void> Function() action) async {
    var count = 0;
    debugOnRebuildDirtyWidget = (_, _) => count++;
    try {
      await action();
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    return count;
  }
}
