import 'dart:ui' show SemanticsFlag, SemanticsRole, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:widgetbook_workspace/fakes/fake_backend.dart';

import '../../test/helpers/accessibility/audit.dart';
import '../../test/helpers/app_fonts.dart';
import 'helpers/use_cases.dart';

const _login = 'features/auth/presentation/screens/loginscreen/screen';
const _shell =
    'features/dashboard/presentation/screens/dashboardscreen/app-shell';
const _overtime = 'features/income/presentation/screens/overtimescreen/screen';
const _transaction =
    'features/transactions/presentation/widgets/transactioncard/expense';
const _suggestion =
    'features/dashboard/presentation/widgets/allocationcard/suggestion';

const _desktop = Size(1440, 900);

/// What using the main screens is like with a screen reader or a keyboard.
/// Checks that apply to every widget alike are in accessibility_test.dart.
void main() {
  setUpAll(loadAppFonts);

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    int times = 1,
  }) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
  }

  /// The label of whatever has keyboard focus.
  String focusedLabel(WidgetTester tester) {
    String? label;
    void visit(SemanticsNode node) {
      final data = node.getSemanticsData();
      if (!node.isMergedIntoParent &&
          !node.isInvisible &&
          data.flagsCollection.isFocused == Tristate.isTrue) {
        label = data.label.isEmpty ? data.tooltip : data.label;
      }
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(
      tester
          .binding
          .renderViews
          .single
          .owner!
          .semanticsOwner!
          .rootSemanticsNode!,
    );
    return (label ?? 'nothing').replaceAll('\n', ' ');
  }

  /// Presses Tab until something whose label starts with [label] has focus.
  Future<void> tabTo(WidgetTester tester, String label) async {
    final passed = <String>[];
    while (passed.length < 60) {
      await press(tester, LogicalKeyboardKey.tab);
      final focused = focusedLabel(tester);
      if (focused.startsWith(label)) return;
      passed.add(focused);
    }
    fail('Tab never reached "$label", only: $passed');
  }

  group('headings', () {
    final screens = collectUseCases()
        .map((useCase) => useCase.path)
        .where((path) => path.contains('/screens/'))
        .toList();

    test('there are screens to check', () => expect(screens, isNotEmpty));

    for (final path in screens) {
      testWidgets('$path has one', (tester) async {
        await pumpUseCase(tester, path);
        expect(find.semantics.byFlag(SemanticsFlag.isHeader), findsAtLeast(1));
        await unmountUseCase(tester);
      });
    }

    testWidgets('divide up the overview', (tester) async {
      await pumpUseCase(tester, _shell, size: const Size(390, 2400));
      for (final heading in [
        'Overview',
        'Financial Overview',
        'How much do you want to allocate?',
      ]) {
        expect(
          find.semantics.byPredicate(
            (node) =>
                node.label == heading &&
                node.getSemanticsData().flagsCollection.isHeader,
          ),
          findsAtLeast(1),
          reason: heading,
        );
      }
      await unmountUseCase(tester);
    });
  });

  group('errors are read out', () {
    Finder liveText(String text) => find.ancestor(
      of: find.textContaining(text),
      matching: find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.liveRegion == true,
      ),
    );

    for (final path in [
      'features/dashboard/presentation/screens/overviewtab/screen',
      'features/accounts/presentation/screens/accountsscreen/screen',
      'features/budget/presentation/screens/budgetcategoriesscreen/screen',
      'features/goals/presentation/screens/allocationhistoryscreen/screen',
      'features/transactions/presentation/widgets/transactionsexpensestab/default',
      'features/transactions/presentation/widgets/transactionsincometab/default',
    ]) {
      testWidgets('when $path fails to load', (tester) async {
        await pumpUseCase(tester, path, scenario: BackendScenario.error);
        expect(liveText('Error: '), findsAtLeast(1));
        await unmountUseCase(tester);
      });
    }

    testWidgets('when a form field is not filled in', (tester) async {
      await pumpUseCase(
        tester,
        'features/goals/presentation/widgets/goalformsheet/create',
        size: const Size(390, 1600),
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save Goal'));
      await settleUseCase(tester);
      expect(tester.takeAnnouncements().single.message, contains('required'));
      await unmountUseCase(tester);
    });
  });

  testWidgets('the login form is in a sensible order', (tester) async {
    await pumpUseCase(tester, _login);
    await tabTo(tester, 'Email');
    final order = <String>[];
    for (var i = 0; i < 4; i++) {
      await press(tester, LogicalKeyboardKey.tab);
      order.add(focusedLabel(tester));
    }
    expect(order, ['Password', 'Show password', 'Forgot Password?', 'Login']);
    await unmountUseCase(tester);
  });

  for (final size in [const Size(390, 844), _desktop]) {
    testWidgets('a goal can be opened with only a keyboard at '
        '${size.width.toInt()}', (tester) async {
      await pumpUseCase(tester, _shell, size: size);
      await tabTo(tester, 'Goals');
      await press(tester, LogicalKeyboardKey.enter);
      await settleUseCase(tester);

      await tabTo(tester, 'Emergency Fund');
      await press(tester, LogicalKeyboardKey.enter);
      await settleUseCase(tester);
      expect(find.text('Overall Progress'), findsOneWidget);
      await unmountUseCase(tester);
    });
  }

  testWidgets('focus moves into a sheet and back again', (tester) async {
    await pumpUseCase(tester, _shell);
    await tabTo(tester, 'Goals');
    await press(tester, LogicalKeyboardKey.enter);
    await settleUseCase(tester);
    await tabTo(tester, 'Add Goal');
    await press(tester, LogicalKeyboardKey.enter);
    await settleUseCase(tester);
    final field = find.widgetWithText(TextFormField, 'Goal Name');
    expect(field, findsOneWidget);

    await press(tester, LogicalKeyboardKey.tab);
    expect(
      find.ancestor(
        of: find.byElementPredicate(
          (element) => element == primaryFocus!.context,
        ),
        matching: find.byType(BottomSheet),
      ),
      findsOneWidget,
    );

    await press(tester, LogicalKeyboardKey.escape);
    await settleUseCase(tester);
    expect(field, findsNothing);
    expect(focusedLabel(tester), 'Add Goal');
    await unmountUseCase(tester);
  });

  testWidgets('progress bars say what they show', (tester) async {
    await pumpUseCase(tester, _shell, size: const Size(390, 2400));
    for (final label in ['Budget spent', 'Progress across all goals']) {
      final bar = find.semantics.byLabel(RegExp(label)).evaluate().single;
      expect(bar.role, SemanticsRole.progressBar, reason: label);
      expect(int.parse(bar.value), inInclusiveRange(1, 99), reason: label);
    }
    await unmountUseCase(tester);
  });

  testWidgets('sliders have a name and can be adjusted', (tester) async {
    await pumpUseCase(tester, _overtime, size: const Size(390, 2400));
    final slider = find.semantics.byLabel('Proposed overtime hours per week');
    // Merged data, because the name and the slider itself are separate nodes.
    String value() => slider.evaluate().single.getSemanticsData().value;
    final before = value();
    expect(before, endsWith(' hours'));
    tester.semantics.increase(slider);
    await settleUseCase(tester);
    expect(value(), isNot(before));
    await unmountUseCase(tester);
  });

  testWidgets('a transaction can be deleted without swiping', (tester) async {
    await pumpUseCase(tester, _transaction);
    final card = find.semantics.byPredicate(
      (node) =>
          node.getSemanticsData().customSemanticsActionIds?.any(
            (id) => CustomSemanticsAction.getAction(id)?.label == 'Delete',
          ) ??
          false,
    );
    expect(card.evaluate().single.label, contains(r'$'));
    await unmountUseCase(tester);
  });

  testWidgets('cards appear at once when animations are turned off', (
    tester,
  ) async {
    double opacity() => tester
        .widgetList<Opacity>(
          find.ancestor(
            of: find.text('Accept Suggestion'),
            matching: find.byType(Opacity),
          ),
        )
        .fold(1, (total, widget) => total * widget.opacity);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pumpUseCase(tester, _suggestion, settle: false);
    await tester.pump();
    expect(opacity(), 1);
    await unmountUseCase(tester);
  });

  testWidgets('the side menu can be used with a screen reader', (tester) async {
    await pumpUseCase(tester, _shell, size: _desktop);
    tester.semantics.tap(find.semantics.byLabel(RegExp('^Goals')));
    await settleUseCase(tester);
    expect(find.text('Emergency Fund'), findsOneWidget);
    await unmountUseCase(tester);
  });

  testWidgets('Tab goes through the side menu before the page', (tester) async {
    await pumpUseCase(tester, _shell, size: _desktop);
    await tabTo(tester, 'Expand menu');
    final order = <String>[];
    for (var i = 0; i < 6; i++) {
      await press(tester, LogicalKeyboardKey.tab);
      order.add(focusedLabel(tester).split(' ').first);
    }
    expect(order, [
      'Overview',
      'Transactions',
      'Accounts',
      'Budget',
      'Goals',
      'Profile',
    ]);
    await unmountUseCase(tester);
  });

  testWidgets('the expanded side menu fits text at 200%', (tester) async {
    await pumpUseCase(tester, _shell, size: _desktop, textScale: 2);
    await tester.tap(find.byTooltip('Expand menu'));
    await settleUseCase(tester);
    expect(find.byTooltip('Collapse menu'), findsOneWidget);
    expect(findCutOffText(tester), isEmpty);
    await unmountUseCase(tester);
  });
}
