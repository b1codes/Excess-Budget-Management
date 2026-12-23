// Regression: the overview can refresh while the sheet that splits a
// suggestion is open, which replaces the card it came from. Confirming then
// threw before the request was sent: no money moved, and nothing said so.

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/dashboard/bloc/dashboard_bloc.dart';
import 'package:frontend/features/dashboard/bloc/dashboard_event.dart';
import 'package:frontend/features/dashboard/models/allocation.dart';
import 'package:frontend/features/dashboard/presentation/widgets/allocation_card.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/mocks.dart';
import '../helpers/widget_harness.dart';

void main() {
  setUpAll(() => registerFallbackValue(DashboardInitialDataRequested()));

  testWidgets('a split is sent even if its card is gone by then', (
    tester,
  ) async {
    final bloc = MockDashboardBloc();
    final showCard = ValueNotifier(true);
    addTearDown(showCard.dispose);
    await pumpHarness(
      tester,
      ValueListenableBuilder(
        valueListenable: showCard,
        builder: (context, show, _) => show
            ? SingleChildScrollView(
                child: AllocationCard(
                  allocation: Allocation(
                    type: 'goal',
                    id: 'goal-1',
                    name: 'Emergency fund',
                    amount: 100,
                    reason: 'Closest to its target',
                  ),
                  goals: [
                    goal(subGoals: [subGoal()]),
                  ],
                  index: 0,
                ),
              )
            : const SizedBox.shrink(),
      ),
      blocs: [BlocProvider<DashboardBloc>.value(value: bloc)],
      size: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accept Suggestion'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quick Fill'));
    await tester.pump();

    showCard.value = false;
    await tester.pump();
    await tester.tap(find.text('Confirm Distribution'));
    await tester.pumpAndSettle();

    final sent = verify(() => bloc.add(captureAny())).captured.single;
    expect((sent as AcceptSuggestionRequested).subGoalDistribution, {
      'sub-1': 100.0,
    });
  });
}
