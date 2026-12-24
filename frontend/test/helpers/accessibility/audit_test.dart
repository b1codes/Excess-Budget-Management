import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'audit.dart';

final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
  'WjR9awAAAABJRU5ErkJggg==',
);

/// Each check has to notice the broken widget and leave the good ones alone.
void main() {
  Future<void> pump(WidgetTester tester, List<Widget> children) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ListView(children: children)),
        ),
      );

  testWidgets('finds small tap targets, also in horizontal lists', (
    tester,
  ) async {
    Widget target(String label, double width, double height) => Semantics(
      container: true,
      label: label,
      child: InkWell(
        onTap: () {},
        child: SizedBox(width: width, height: height),
      ),
    );
    await pump(tester, [
      SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            const SizedBox(width: 10),
            target('narrow item', 40, 48),
            target('good item', 48, 48),
          ],
        ),
      ),
      Row(children: [const SizedBox(width: 10), target('low', 60, 30)]),
      const SizedBox(height: 482), // Leaves 40 of the last one on screen.
      target('half scrolled away', 800, 60),
    ]);
    expect(findSmallTapTargets(tester), [
      '"narrow item" is Size(40.0, 48.0)',
      '"low" is Size(60.0, 30.0)',
    ]);
  });

  testWidgets('finds tap targets a keyboard cannot reach', (tester) async {
    await pump(tester, [
      GestureDetector(onTap: () {}, child: const Text('mouse only')),
      TextButton(onPressed: () {}, child: const Text('button')),
      const Text('not a control'),
    ]);
    expect(findTapTargetsWithoutFocus(tester), [contains('mouse only')]);
  });

  testWidgets('finds fields with only a placeholder', (tester) async {
    await pump(tester, [
      const TextField(decoration: InputDecoration(hintText: 'placeholder')),
      const TextField(decoration: InputDecoration(labelText: 'label')),
      Semantics(
        label: 'label',
        child: const TextField(decoration: InputDecoration(hintText: '0.00')),
      ),
    ]);
    expect(findFieldsWithoutLabel(tester), ['field with hint "placeholder"']);
  });

  testWidgets('finds progress indicators without a name', (tester) async {
    await pump(tester, const [
      LinearProgressIndicator(value: 0.5),
      LinearProgressIndicator(value: 0.7, semanticsLabel: 'Budget spent'),
      ExcludeSemantics(child: LinearProgressIndicator(value: 0.9)),
    ]);
    expect(findProgressWithoutLabel(tester), [
      'LinearProgressIndicator with value 0.5',
    ]);
  });

  testWidgets('finds images without a description', (tester) async {
    await pump(tester, [
      Image.memory(_pixel, height: 10),
      Image.memory(_pixel, height: 10, semanticLabel: 'Profile photo'),
      Image.memory(_pixel, height: 10, excludeFromSemantics: true),
    ]);
    expect(findImagesWithoutLabel(tester), hasLength(1));
  });

  testWidgets('finds text that is shortened or cut off', (tester) async {
    const long = 'far too long to fit in a box this narrow';
    await pump(tester, const [
      Row(
        children: [
          SizedBox(
            width: 100,
            child: Text(long, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
      SizedBox(height: 10, child: Text('taller than its box')),
      Align(
        child: ClipRect(
          child: Align(heightFactor: 0.3, child: Text('clipped')),
        ),
      ),
      Text('$long $long $long $long'),
      SizedBox(height: 2000),
      Text('scrolled away'),
    ]);
    expect(findCutOffText(tester), [
      '"$long" is shortened',
      startsWith('"taller than its box" is '),
      startsWith('"clipped" is cut off by '),
    ]);
  });
}
