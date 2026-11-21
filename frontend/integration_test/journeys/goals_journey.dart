import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/dashboard/presentation/widgets/sub_goal_distribution_sheet.dart';
import 'package:frontend/features/goals/presentation/screens/allocation_history_screen.dart';
import 'package:frontend/features/goals/presentation/widgets/goal_card.dart';
import 'package:frontend/features/goals/presentation/widgets/goal_detail_view.dart';

import '../support/e2e.dart';
import '../support/flows.dart';

Finder _goalCard(String name) =>
    find.ancestor(of: find.text(name), matching: find.byType(GoalCard));

/// Types [amount] into the distribution sheet's field for [subgoal].
Future<void> _distribute(
  WidgetTester tester,
  String subgoal,
  String amount,
) async {
  final row = find.ancestor(
    of: find.descendant(
      of: find.byType(SubGoalDistributionSheet),
      matching: find.text(subgoal),
    ),
    matching: find.byType(ListTile),
  );
  final field = find.descendant(of: row, matching: find.byType(TextField));
  await tester.waitFor(field);
  await tester.enterText(field, amount);
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _createGoal(
  WidgetTester tester, {
  required String name,
  required String target,
  String? category,
  String? syncWith,
}) async {
  await tester.tapOn(
    find.byWidgetPredicate(
      (w) => w is FloatingActionButton && w.heroTag == 'goals_fab',
    ),
  );
  await tester.fillField('Goal Name', name);
  await tester.fillField('Target Amount', target);
  if (category != null) await tester.tapOn(find.text(category));
  if (syncWith != null) {
    await tester.tapOn(
      find.descendant(
        of: find.byType(FilterChip),
        matching: find.text(syncWith),
      ),
    );
  }
  await tester.tapOn(find.text('Save Goal'));
  await tester.waitFor(_goalCard(name));
}

void goalsJourneys() {
  group('Goals', () {
    e2eTest('a goal with subgoals, funded from its page and the overview', (
      tester,
    ) async {
      final email = uniqueEmail('goals');
      final api = await BackendProbe.signUp(email, kPassword);
      await E2eApp.launch(tester);
      await submitLogin(tester, email, kPassword);

      await openTab(tester, 'Goals');
      await _createGoal(
        tester,
        name: 'New laptop',
        target: '1500',
        category: 'Purchase',
      );
      var goals = await eventually(
        tester,
        () => api.list('/goals'),
        (list) => list.length == 1,
      );
      expect(goals.single['category'], 'purchase');
      expect(goals.single['target_amount'], '1500.00');

      // Two line items. The goal's target becomes their sum.
      await tester.tapOn(_goalCard('New laptop'));
      await tester.waitFor(find.byType(GoalDetailView));
      for (final (name, target) in [('Laptop', '1200'), ('Case', '300')]) {
        await tester.tapOn(find.byIcon(Icons.add_circle_outline));
        await tester.fillField('Subgoal Name (e.g., Apple Pencil)', name);
        await tester.fillField(
          'Target Amount',
          target,
          within: find.byType(AlertDialog),
        );
        await tester.tapOn(inDialog(find.text('Add')));
        await tester.waitForGone(find.text('Add Subgoal'));
        await tester.waitFor(
          find.descendant(
            of: find.byType(GoalDetailView),
            matching: find.text(name),
          ),
        );
      }

      // Fund $500 from the goal page, split across the line items.
      await tester.tapOn(find.text('Fund Goal'));
      await tester.fillField('Amount to Add', '500');
      await tester.tapOn(inDialog(find.text('Next')));
      await tester.waitFor(find.byType(SubGoalDistributionSheet));
      await _distribute(tester, 'Laptop', '400');
      await _distribute(tester, 'Case', '100');
      await tester.tapOn(find.text('Confirm Distribution'));
      await tester.waitFor(find.text('Goal successfully funded!'));

      goals = await eventually(
        tester,
        () => api.list('/goals'),
        (list) => list.single['current_amount'] == '500.00',
      );
      final subgoals = {
        for (final s in goals.single['sub_goals'] as List<dynamic>)
          (s as Map<String, dynamic>)['name']: s['current_amount'],
      };
      expect(subgoals, {'Laptop': '400.00', 'Case': '100.00'});
      expect(goals.single['target_amount'], '1500.00');

      // The overview counts it.
      await openTab(tester, 'Overview');
      await tester.waitFor(find.text('\$500 of \$1,500'));

      // Then $200 more from the overview's manual allocation, Quick Fill
      // splitting it.
      await tester.tapOn(find.text('Perform Manual Allocation'));
      await tester.choose('Select Goal', 'New laptop');
      await tester.fillField('Amount', '200', within: find.byType(AlertDialog));
      await tester.tapOn(inDialog(find.text('Allocate')));
      await tester.waitFor(find.byType(SubGoalDistributionSheet));
      await tester.tapOn(find.text('Quick Fill'));
      await tester.tapOn(find.text('Confirm Distribution'));
      await tester.waitForGone(find.byType(SubGoalDistributionSheet));

      await eventually(
        tester,
        () => api.list('/goals'),
        (list) => list.single['current_amount'] == '700.00',
      );
      await tester.waitFor(find.text('\$700 of \$1,500'));

      // Every allocation is in the history, under the goal's name.
      await tester.tapOn(find.byTooltip('Allocation History'));
      await tester.waitFor(find.byType(AllocationHistoryScreen));
      await tester.waitFor(find.text('New laptop'));
      expect(find.text('Unknown Goal'), findsNothing);
      final allocations = await api.list('/allocations');
      expect(allocations, hasLength(greaterThanOrEqualTo(3)));
      expect(
        find.descendant(
          of: find.byType(AllocationHistoryScreen),
          matching: find.text('New laptop'),
        ),
        findsNWidgets(allocations.length),
      );
    });

    e2eTest('a goal synced to an account follows its balance', (tester) async {
      final email = uniqueEmail('synced');
      final api = await BackendProbe.signUp(email, kPassword);
      final savings = await api.post('/accounts', {
        'name': 'Rainy day',
        'balance': '2000.00',
      });
      await E2eApp.launch(tester);
      await submitLogin(tester, email, kPassword);

      await openTab(tester, 'Goals');
      await _createGoal(
        tester,
        name: 'Emergency fund',
        target: '6000',
        syncWith: 'Rainy day',
      );

      final goals = await eventually(
        tester,
        () => api.list('/goals'),
        (list) => list.length == 1,
      );
      expect(goals.single['account_ids'], [savings['id']]);
      expect(goals.single['current_amount'], '2000.00');
      await tester.waitFor(find.text('\$2000.00 of \$6000.00'));

      // Topping up the account moves the goal.
      await openTab(tester, 'Accounts');
      await tester.tapOn(find.text('Rainy day'));
      await tester.tapOn(find.byTooltip('Edit Account'));
      await tester.fillField('Balance', '2600');
      await tester.tapOn(find.text('Save'));
      await eventually(
        tester,
        () => api.list('/goals'),
        (list) => list.single['current_amount'] == '2600.00',
      );

      await openTab(tester, 'Overview');
      await tester.waitFor(find.text('\$2,600 of \$6,000'));
      await openTab(tester, 'Goals');
      await tester.waitFor(find.text('\$2600.00 of \$6000.00'));
    });
  });
}
