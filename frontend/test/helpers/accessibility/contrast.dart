// Measures the contrast of on-screen text against what is painted behind it.
//
// flutter_test's textContrastGuideline guesses both colours from the most
// common pixels around the text. That works on flat surfaces, but this app
// puts text on translucent glass over a gradient, where no single background
// pixel is common, and it also skips text whose semantics are merged with
// something else (nav labels, list tiles). So measure directly: paint the
// screen once more with the text hidden, and compare each text's own colour
// with the pixels that were behind it.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// WCAG 2.2 contrast ratio between two opaque colours, 1 to 21.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// The WCAG AA minimum for text of this size.
///
/// "Large" is 18pt, or 14pt bold, which is 24 and 18.66 logical pixels: the
/// app also runs on the web, where WCAG defines a point as 1.333 pixels.
/// (textContrastGuideline uses 18 and 14 pixels, which is more lenient.)
double requiredTextRatio(double fontSize, FontWeight weight) {
  final bold = weight.value >= FontWeight.w700.value;
  return fontSize >= 24 || (bold && fontSize >= 18.66) ? 3 : 4.5;
}

/// The contrast of one run of same-coloured text.
class TextContrast {
  const TextContrast({
    required this.text,
    required this.foreground,
    required this.background,
    required this.ratio,
    required this.required,
  });

  final String text;

  /// The colour the text style asks for, before blending any transparency.
  final Color foreground;

  /// The background pixel that [ratio] was measured against.
  final Color background;
  final double ratio;
  final double required;

  // The same rounding error allowance as textContrastGuideline.
  bool get passes => ratio >= required - 0.01;

  @override
  String toString() =>
      '"$text": ${_hex(foreground)} on ${_hex(background)} is '
      '${ratio.toStringAsFixed(2)}:1, needs $required:1';
}

String _hex(Color color) =>
    '#${color.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}';

/// Measures every piece of text visible in the test window.
///
/// Leaves out what WCAG exempts (text in disabled controls) and icons.
/// Semantics must be enabled, which testWidgets does by default.
Future<List<TextContrast>> measureTextContrast(WidgetTester tester) async {
  final texts = <_VisibleText>[
    for (final element in find.byType(RichText).evaluate())
      if (element.renderObject case final RenderParagraph paragraph)
        ?_VisibleText.of(tester, paragraph),
    for (final element in find.byType(EditableText).evaluate())
      if (element.findRenderEditable() case final RenderEditable editable)
        ?_VisibleText.of(tester, editable),
  ];

  final restore = <VoidCallback>[];
  for (final text in texts) {
    restore.add(text.hide());
  }
  await tester.pump();
  final _Pixels behind;
  try {
    behind = await _Pixels.capture(tester);
  } finally {
    for (final undo in restore) {
      undo();
    }
    await tester.pump();
  }

  return [for (final text in texts) ...text.measure(behind)];
}

extension on Element {
  RenderEditable? findRenderEditable() {
    RenderEditable? found;
    void visit(Element element) {
      if (element.renderObject case final RenderEditable editable) {
        found = editable;
      } else {
        element.visitChildren(visit);
      }
    }

    visitChildren(visit);
    return found;
  }
}

/// A run of text in a single style, and where it is on screen.
typedef _Run = ({String text, TextStyle style, List<Rect> rects});

class _VisibleText {
  _VisibleText(this._render, this._opacity, this._runs);

  final RenderBox _render;
  final double _opacity;
  final List<_Run> _runs;

  /// Null if none of the text can be seen, or it's exempt.
  static _VisibleText? of(WidgetTester tester, RenderBox render) {
    if (!render.attached || !render.hasSize || render.size.isEmpty) return null;
    if (_isDisabled(render)) return null;

    var visible = Offset.zero & render.size;
    var opacity = 1.0;
    RenderObject child = render;
    for (var parent = render.parent; parent != null; parent = parent.parent) {
      if (parent.describeApproximatePaintClip(child) case final clip?) {
        final toParent = render.getTransformTo(parent);
        final inverse = Matrix4.tryInvert(toParent);
        if (inverse == null) return null;
        visible = visible.intersect(MatrixUtils.transformRect(inverse, clip));
        if (visible.width < 1 || visible.height < 1) return null;
      }
      opacity *= switch (parent) {
        RenderOpacity(:final opacity) => opacity,
        RenderAnimatedOpacity(:final opacity) => opacity.value,
        _ => 1,
      };
      child = parent;
    }
    if (opacity == 0) return null;

    final toScreen = render.getTransformTo(null);
    final window =
        Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
    final runs = <_Run>[];
    for (final (:text, :style, :boxes) in _styledRuns(render)) {
      final rects = [
        for (final box in boxes)
          // A sliver of text at the edge of a scroll view can't be read, so
          // it can't be hard to read either.
          if (box.intersect(visible) case final inView
              when inView.width > 0 && inView.height >= box.height / 2)
            MatrixUtils.transformRect(toScreen, inView).intersect(window),
      ]..removeWhere((rect) => rect.width < 1 || rect.height < 1);
      if (rects.isEmpty || _isCovered(tester, render, rects.first)) {
        continue;
      }
      runs.add((text: text, style: style, rects: rects));
    }
    return runs.isEmpty ? null : _VisibleText(render, opacity, runs);
  }

  /// Repaints this text fully transparent. The layout doesn't change, so
  /// everything behind it stays where it was. Returns the undo.
  VoidCallback hide() {
    switch (_render) {
      case final RenderParagraph paragraph:
        final original = paragraph.text;
        paragraph.text = _transparent(original);
        return () => paragraph.text = original;
      case final RenderEditable editable:
        final original = editable.text!;
        editable.text = _transparent(original);
        return () => editable.text = original;
      default:
        throw StateError('Unexpected ${_render.runtimeType}');
    }
  }

  Iterable<TextContrast> measure(_Pixels behind) sync* {
    for (final run in _runs) {
      final foreground = run.style.foreground?.color ?? run.style.color!;
      final painted = foreground.withValues(alpha: foreground.a * _opacity);
      final measured = <({Color pixel, double ratio})>[
        for (final MapEntry(key: pixel, value: count)
            in behind.histogram(run.rects).entries)
          for (final sample in [
            (
              pixel: pixel,
              ratio: contrastRatio(Color.alphaBlend(painted, pixel), pixel),
            ),
          ])
            for (var i = 0; i < count; i++) sample,
      ]..sort((a, b) => a.ratio.compareTo(b.ratio));
      if (measured.isEmpty) continue;
      // Close to the worst point of a gradient, but not a stray pixel where
      // the box around the text touches a border.
      final worst = measured[measured.length ~/ 20];
      yield TextContrast(
        text: run.text.replaceAll('\n', ' ').trim(),
        foreground: painted,
        background: worst.pixel,
        ratio: worst.ratio,
        required: requiredTextRatio(
          run.style.fontSize ?? 14,
          run.style.fontWeight ?? FontWeight.w400,
        ),
      );
    }
  }

  static Iterable<({String text, TextStyle style, List<Rect> boxes})>
  _styledRuns(RenderBox render) sync* {
    final (root, boxesFor) = switch (render) {
      final RenderParagraph paragraph => (
        paragraph.text,
        paragraph.getBoxesForSelection,
      ),
      final RenderEditable editable => (
        editable.text!,
        editable.getBoxesForSelection,
      ),
      _ => throw StateError('Unexpected ${render.runtimeType}'),
    };
    final found = <({int start, String text, TextStyle style})>[];
    var offset = 0;
    void visit(InlineSpan span, TextStyle inherited) {
      final style = inherited.merge(span.style);
      if (span is! TextSpan) {
        offset += 1; // A placeholder takes up one character.
        return;
      }
      if (span.text case final text?) {
        final isIcon = style.fontFamily?.contains('MaterialIcons') ?? false;
        if (!isIcon && text.trim().isNotEmpty) {
          found.add((start: offset, text: text, style: style));
        }
        offset += text.length;
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child, style);
      }
    }

    visit(root, const TextStyle());
    for (final run in found) {
      final boxes = boxesFor(
        TextSelection(
          baseOffset: run.start,
          extentOffset: run.start + run.text.length,
        ),
      );
      yield (
        text: run.text,
        style: run.style,
        boxes: [for (final box in boxes) box.toRect()],
      );
    }
  }

  static bool _isDisabled(RenderObject render) {
    for (RenderObject? node = render; node != null; node = node.parent) {
      final semantics = node.debugSemantics;
      if (semantics == null) continue;
      if (semantics.flagsCollection.isEnabled == ui.Tristate.isFalse) {
        return true;
      }
    }
    return false;
  }

  /// Whether something opaque to taps, such as a floating button or the
  /// barrier behind a dialog, sits on top of any part of [rect].
  static bool _isCovered(WidgetTester tester, RenderBox render, Rect rect) => [
    rect.centerLeft + const Offset(1, 0),
    rect.center,
    rect.centerRight - const Offset(1, 0),
  ].any((position) => _isCoveredAt(tester, render, position));

  static bool _isCoveredAt(
    WidgetTester tester,
    RenderBox render,
    Offset position,
  ) {
    final path = tester.hitTestOnBinding(position).path;
    final ancestors = <Object>{};
    for (RenderObject? node = render; node != null; node = node.parent) {
      ancestors.add(node);
    }
    // The first (topmost) thing hit is the text, or the nearest thing around
    // it that takes taps. Anything else is drawn over it.
    RenderObject? node = path
        .map((entry) => entry.target)
        .whereType<RenderBox>()
        .first;
    if (ancestors.contains(node)) return false;
    while (node != null && !ancestors.contains(node)) {
      node = node.parent;
    }
    // A field's label and hint ignore taps, so those land on the input that
    // shares the decoration. It doesn't hide them.
    return node.runtimeType.toString() != '_RenderDecoration';
  }
}

InlineSpan _transparent(InlineSpan span) {
  if (span is! TextSpan) return span;
  final style = span.style ?? const TextStyle();
  return TextSpan(
    text: span.text,
    children: span.children?.map(_transparent).toList(),
    style: style.foreground == null
        ? style.copyWith(
            color: Colors.transparent,
            decorationColor: Colors.transparent,
          )
        : style.copyWith(foreground: Paint()..color = Colors.transparent),
    semanticsLabel: span.semanticsLabel,
    recognizer: span.recognizer,
  );
}

class _Pixels {
  _Pixels._(this._bytes, this._width, this._height);

  final ByteData _bytes;
  final int _width;
  final int _height;

  static Future<_Pixels> capture(WidgetTester tester) async {
    final view = tester.binding.renderViews.single;
    // ignore: invalid_use_of_protected_member, the way flutter_test does it.
    final layer = view.debugLayer! as OffsetLayer;
    final pixels = await tester.binding.runAsync(() async {
      // The layer is in physical pixels; one image pixel per logical pixel
      // makes the text's own coordinates line up with the image.
      final image = await layer.toImage(
        view.paintBounds,
        pixelRatio: 1 / tester.view.devicePixelRatio,
      );
      final bytes = await image.toByteData();
      final result = _Pixels._(bytes!, image.width, image.height);
      image.dispose();
      return result;
    });
    return pixels!;
  }

  Map<Color, int> histogram(List<Rect> rects) {
    final counts = <int, int>{};
    for (final rect in rects) {
      final left = math.max(0, rect.left.floor());
      final right = math.min(_width, rect.right.ceil());
      final bottom = math.min(_height, rect.bottom.ceil());
      for (var y = math.max(0, rect.top.floor()); y < bottom; y++) {
        for (var x = left; x < right; x++) {
          final rgba = _bytes.getUint32((y * _width + x) * 4);
          counts[rgba] = (counts[rgba] ?? 0) + 1;
        }
      }
    }
    return {
      for (final MapEntry(key: rgba, value: count) in counts.entries)
        Color((rgba >> 8) | 0xFF000000): count,
    };
  }
}
