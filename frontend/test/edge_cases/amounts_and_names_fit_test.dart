// Regressions seen in the golden pictures: on a phone, a goal's progress read
// "$9800.0" with the last 0 on the next line, and the name on a suggestion was
// broken inside a word, or cut off beside empty space on a wide screen.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/accounts/bloc/account_bloc.dart';
import 'package:frontend/features/dashboard/bloc/dashboard_bloc.dart';
import 'package:frontend/features/dashboard/models/allocation.dart';
import 'package:frontend/features/dashboard/presentation/widgets/allocation_card.dart';
import 'package:frontend/features/goals/models/goal.dart';
import 'package:frontend/features/goals/presentation/widgets/goal_detail_view.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/api_fixtures.dart';
import '../helpers/app_fonts.dart';
import '../helpers/fake_api.dart';
import '../helpers/mocks.dart';
import '../helpers/widget_harness.dart';

const _phone = Size(390, 844);
const _desktop = Size(1440, 900);

void main() {
  setUpAll(loadAppFonts);

  /// Fails if [text] is cut off or takes more than one line.
  void expectOnOneLine(WidgetTester tester, String text) {
    final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
    expect(paragraph.didExceedMaxLines, isFalse, reason: '"$text" is cut off');
    expect(
      paragraph.size.height,
      lessThan(paragraph.text.style!.fontSize! * 2),
      reason: '"$text" is on several lines',
    );
  }

  testWidgets("a goal's progress stays on one line on a phone", (tester) async {
    final json = goalJson(targetAmount: '15000.00', currentAmount: '9800.00');
    final api = FakeApi()..route('GET /goals', [json]);
    final accounts = MockAccountBloc();
    when(() => accounts.state).thenReturn(AccountInitial());
    await pumpHarness(
      tester,
      GoalDetailView(goal: Goal.fromJson(json)),
      client: api.client,
      blocs: [BlocProvider<AccountBloc>.value(value: accounts)],
      size: _phone,
    );
    await tester.pumpAndSettle();

    expectOnOneLine(tester, r'$9800.00');
    expectOnOneLine(tester, r'Target: $15000.00');
  });

  for (final (screen, size) in [('phone', _phone), ('desktop', _desktop)]) {
    testWidgets('a suggestion shows its whole name on a $screen', (
      tester,
    ) async {
      await pumpHarness(
        tester,
        SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: SizedBox(
            width: 432,
            child: AllocationCard(
              allocation: Allocation(
                type: 'goal',
                id: 'goal-1',
                name: 'Emergency Fund',
                amount: 600,
                reason: 'Closest to its target',
              ),
              goals: [goal()],
              index: 0,
            ),
          ),
        ),
        blocs: [BlocProvider<DashboardBloc>.value(value: MockDashboardBloc())],
        size: size,
      );
      await tester.pumpAndSettle();

      expectOnOneLine(tester, 'Emergency Fund');
      expectOnOneLine(tester, r'$600.00');
    });
  }
}
