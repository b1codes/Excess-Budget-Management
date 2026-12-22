import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/theme/llc_theme.dart';
import 'package:frontend/core/theme/thermal_glow.dart';

void main() {
  Future<void> pump(WidgetTester tester, {VoidCallback? onTap}) {
    return tester.pumpWidget(
      MaterialApp(
        theme: LLCTheme.dark(),
        home: Scaffold(
          body: ThermalGlow(
            onTap: onTap,
            child: const SizedBox(width: 200, height: 80, child: Text('Card')),
          ),
        ),
      ),
    );
  }

  Finder focusRing() => find.byWidgetPredicate(
    (widget) =>
        widget is DecoratedBox &&
        widget.decoration is BoxDecoration &&
        (widget.decoration as BoxDecoration).border ==
            Border.all(color: LLCColors.instrumentCyan, width: 2),
  );

  // Regression: cards only reacted to touch, so nothing on the accounts,
  // budget or goals screens could be opened with a keyboard.
  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
    testWidgets('${key.keyLabel} activates a focused card', (tester) async {
      var taps = 0;
      await pump(tester, onTap: () => taps++);

      await tester.sendKeyEvent(key);
      expect(taps, 0, reason: 'nothing is focused yet');
      expect(focusRing(), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusRing(), findsOneWidget);

      await tester.sendKeyEvent(key);
      expect(taps, 1);
    });
  }

  // The web maps Enter to a different intent than the other platforms do.
  testWidgets('handles the intent the web sends for Enter', (tester) async {
    var taps = 0;
    await pump(tester, onTap: () => taps++);
    Actions.invoke(
      tester.element(find.text('Card')),
      const ButtonActivateIntent(),
    );
    expect(taps, 1);
  });

  testWidgets('is announced as a button', (tester) async {
    await pump(tester, onTap: () {});
    expect(
      tester.getSemantics(find.text('Card')),
      isSemantics(
        label: 'Card',
        isButton: true,
        isFocusable: true,
        hasTapAction: true,
      ),
    );
  });

  testWidgets('without an action is not a stop for the keyboard', (
    tester,
  ) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focusRing(), findsNothing);
    expect(
      tester.getSemantics(find.text('Card')),
      isSemantics(label: 'Card', isButton: false, isFocusable: false),
    );
  });
}
