import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/widgets/trailing_amount.dart';

void main() {
  Future<void> pump(WidgetTester tester, {required double width}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: width,
              child: const Material(
                child: ListTile(
                  title: Text('Rent'),
                  trailing: TrailingAmount(r'-$9,999,999,999.99'),
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets('leaves room for the title when the amount is too long', (
    tester,
  ) async {
    await pump(tester, width: 200);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(FittedBox)).width, lessThan(100));
    expect(tester.getSize(find.text('Rent')).width, greaterThan(0));
  });

  testWidgets('keeps its natural size when there is room', (tester) async {
    await pump(tester, width: 1200);
    expect(
      tester.getSize(find.byType(FittedBox)),
      tester.getSize(find.byType(Text).last),
    );
  });
}
