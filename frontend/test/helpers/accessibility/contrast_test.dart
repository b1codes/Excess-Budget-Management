import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/theme/llc_theme.dart';

import '../app_fonts.dart';
import 'contrast.dart';

void main() {
  setUpAll(loadAppFonts);

  Future<List<TextContrast>> measure(WidgetTester tester, Widget body) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: LLCTheme.light(),
        home: Scaffold(backgroundColor: Colors.white, body: body),
      ),
    );
    return measureTextContrast(tester);
  }

  test('matches the ratios WCAG publishes', () {
    expect(contrastRatio(Colors.black, Colors.white), closeTo(21, 0.01));
    expect(
      contrastRatio(const Color(0xFF767676), Colors.white),
      closeTo(4.54, 0.01),
    );
  });

  test('only text of at least 24px, or 18.66px bold, counts as large', () {
    expect(requiredTextRatio(23, FontWeight.w400), 4.5);
    expect(requiredTextRatio(24, FontWeight.w400), 3);
    expect(requiredTextRatio(18, FontWeight.w700), 4.5);
    expect(requiredTextRatio(19, FontWeight.w700), 3);
    expect(requiredTextRatio(19, FontWeight.w600), 4.5);
  });

  testWidgets('measures plain text on a flat colour', (tester) async {
    final found = await measure(
      tester,
      const Text('grey', style: TextStyle(color: Color(0xFF777777))),
    );
    expect(found.single.ratio, closeTo(4.48, 0.01));
    expect(found.single.passes, isFalse);
  });

  testWidgets('blends translucent text and ancestor opacity', (tester) async {
    final found = await measure(
      tester,
      const Column(
        children: [
          Text('style', style: TextStyle(color: Color(0x80000000))),
          Opacity(
            opacity: 128 / 255,
            child: Text('parent', style: TextStyle(color: Colors.black)),
          ),
        ],
      ),
    );
    expect(found, hasLength(2));
    for (final text in found) {
      expect(text.ratio, closeTo(3.98, 0.05), reason: '$text');
    }
  });

  testWidgets('measures translucent panels over what is behind them', (
    tester,
  ) async {
    final found = await measure(
      tester,
      Container(
        color: Colors.black,
        child: Container(
          color: const Color(0x80FFFFFF),
          child: const Text('glass', style: TextStyle(color: Colors.white)),
        ),
      ),
    );
    expect(found.single.background, const Color(0xFF808080));
    expect(found.single.passes, isFalse);
  });

  testWidgets('takes the worst part of a gradient', (tester) async {
    final found = await measure(
      tester,
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [Colors.black, Colors.white]),
        ),
        child: SizedBox(
          width: 400,
          child: Text(
            'white text that runs all the way across to white',
            style: TextStyle(color: Colors.white, fontSize: 16),
            maxLines: 1,
          ),
        ),
      ),
    );
    expect(found.single.ratio, lessThan(1.5));
  });

  testWidgets('measures each span, field labels and field values', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'value');
    addTearDown(controller.dispose);
    final found = await measure(
      tester,
      Column(
        children: [
          const Text.rich(
            TextSpan(
              text: 'dark ',
              style: TextStyle(color: Colors.black),
              children: [
                TextSpan(
                  text: 'pale',
                  style: TextStyle(color: Color(0xFFCCCCCC)),
                ),
              ],
            ),
          ),
          TextField(
            controller: controller,
            decoration: const InputDecoration(labelText: 'label'),
          ),
          const TextField(decoration: InputDecoration(hintText: 'hint')),
        ],
      ),
    );
    expect(
      found.map((text) => text.text),
      unorderedEquals(['dark', 'pale', 'label', 'value', 'hint']),
    );
    expect(found.singleWhere((text) => !text.passes).text, 'pale');
  });

  testWidgets('leaves out disabled, hidden, scrolled away and covered text', (
    tester,
  ) async {
    final found = await measure(
      tester,
      Stack(
        children: [
          ListView(
            children: [
              const TextButton(onPressed: null, child: Text('disabled')),
              const Opacity(opacity: 0, child: Text('invisible')),
              const Offstage(child: Text('offstage')),
              const Text('covered'),
              const SizedBox(height: 2000),
              const Text('scrolled away'),
            ],
          ),
          Positioned.fill(
            top: 48,
            child: ColoredBox(
              color: Colors.white,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                child: const Text('on top'),
              ),
            ),
          ),
        ],
      ),
    );
    expect(found.map((text) => text.text), ['on top']);
  });

  testWidgets('leaves the screen as it was', (tester) async {
    await measure(
      tester,
      const Text('text', style: TextStyle(color: Colors.red)),
    );
    final paragraph = tester.renderObject<RenderBox>(find.byType(RichText));
    expect(paragraph.toStringDeep(), isNot(contains('Color(alpha: 0.0')));
    expect(tester.takeException(), isNull);
  });
}
