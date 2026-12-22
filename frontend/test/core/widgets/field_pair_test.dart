import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/widgets/field_pair.dart';

void main() {
  Future<(Rect, Rect)> layOut(WidgetTester tester, double textScale) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: const Material(
            child: Column(
              children: [
                FieldPair(
                  first: TextField(key: Key('first')),
                  second: TextField(key: Key('second')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return (
      tester.getRect(find.byKey(const Key('first'))),
      tester.getRect(find.byKey(const Key('second'))),
    );
  }

  testWidgets('puts fields side by side at normal text size', (tester) async {
    final (first, second) = await layOut(tester, 1);
    expect(second.top, first.top);
    expect(second.left, first.right + 16);
  });

  testWidgets('stacks fields at full width when text is large', (tester) async {
    final (first, second) = await layOut(tester, 2);
    expect(second.top, first.bottom + 16);
    expect(second.width, 800);
  });
}
