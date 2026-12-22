// Accessibility checks that flutter_test's guidelines don't cover. Each one
// inspects whatever is currently pumped and describes every problem it finds,
// so an empty list means the screen passes.
//
// Semantics must be enabled, which testWidgets does by default.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Controls that can be tapped but can't take keyboard focus, so a keyboard or
/// switch user can't reach them.
List<String> findTapTargetsWithoutFocus(WidgetTester tester) {
  final found = <String>[];
  void visit(SemanticsNode node) {
    node.visitChildren((child) {
      visit(child);
      return true;
    });
    if (node.isMergedIntoParent || node.isInvisible) return;
    final data = node.getSemanticsData();
    final flags = data.flagsCollection;
    if (!data.hasAction(ui.SemanticsAction.tap) || flags.isHidden) return;
    if (flags.isFocused == ui.Tristate.none) {
      found.add('"${_singleLine(data.label)}" at ${_onScreen(node)}');
    }
  }

  for (final view in tester.binding.renderViews) {
    visit(view.owner!.semanticsOwner!.rootSemanticsNode!);
  }
  return found;
}

/// Text fields that a screen reader can only announce by their placeholder or
/// not at all. A placeholder doesn't say what the field is for, and is gone
/// once something is typed.
List<String> findFieldsWithoutLabel(WidgetTester tester) => [
  for (final element in find.byType(TextField).evaluate())
    if (element.widget case TextField(:final decoration))
      if (decoration?.labelText == null &&
          decoration?.label == null &&
          !_hasAncestorLabel(element))
        'field with hint "${decoration?.hintText}"',
];

/// Progress bars and spinners without a name. Flutter announces a bar's
/// percentage by itself, but not what it is the progress of.
List<String> findProgressWithoutLabel(WidgetTester tester) => [
  for (final element in find.bySubtype<ProgressIndicator>().evaluate())
    if (element.widget case final ProgressIndicator indicator)
      if ((indicator.semanticsLabel ?? '').isEmpty &&
          !_isExcludedFromSemantics(element))
        '${indicator.runtimeType} with value ${indicator.value}',
];

/// Pictures that are neither described nor marked as decoration.
List<String> findImagesWithoutLabel(WidgetTester tester) => [
  for (final element in find.byType(Image).evaluate())
    if (element.widget case final Image image)
      if ((image.semanticLabel ?? '').isEmpty &&
          !image.excludeFromSemantics &&
          !_hasAncestorLabel(element) &&
          !_isExcludedFromSemantics(element))
        'image ${image.image}',
];

/// Text that doesn't fit where it's put: shortened with an ellipsis, or cut
/// off by its own box or by something around it. Unlike a Row or Column that
/// overflows, none of this raises an error.
///
/// Text scrolled out of view doesn't count.
List<String> findCutOffText(WidgetTester tester) => [
  for (final element in find.byType(RichText).evaluate())
    if (element.renderObject case final RenderParagraph paragraph)
      if (_cutOffReason(paragraph) case final reason?)
        '"${_singleLine(paragraph.text.toPlainText())}" $reason',
];

String? _cutOffReason(RenderParagraph paragraph) {
  const tolerance = 1.0;
  if (paragraph.didExceedMaxLines) return 'is shortened';
  if (paragraph.textSize.height > paragraph.size.height + tolerance ||
      paragraph.textSize.width > paragraph.size.width + tolerance) {
    return 'is ${paragraph.textSize}, in a box of ${paragraph.size}';
  }
  final bounds = Offset.zero & paragraph.size;
  RenderObject child = paragraph;
  for (var parent = paragraph.parent; parent != null; parent = parent.parent) {
    if (parent is RenderAbstractViewport) return null;
    if (parent.describeApproximatePaintClip(child) case final clip?) {
      final text = MatrixUtils.transformRect(
        paragraph.getTransformTo(parent),
        bounds,
      );
      if (text.width > 0 && !clip.inflate(tolerance).containsRect(text)) {
        return 'is cut off by ${parent.runtimeType}: $text is not in $clip';
      }
    }
    child = parent;
  }
  return null;
}

extension on Rect {
  bool containsRect(Rect other) =>
      left <= other.left &&
      top <= other.top &&
      right >= other.right &&
      bottom >= other.bottom;
}

bool _hasAncestorLabel(Element element) {
  var found = false;
  element.visitAncestorElements((ancestor) {
    if (ancestor.widget case Semantics(:final properties)) {
      found = (properties.label ?? '').isNotEmpty;
    }
    return !found && ancestor.widget is! Scaffold;
  });
  return found;
}

bool _isExcludedFromSemantics(Element element) {
  var excluded = false;
  element.visitAncestorElements((ancestor) {
    excluded = switch (ancestor.widget) {
      ExcludeSemantics(:final excluding) => excluding,
      Semantics(:final excludeSemantics) => excludeSemantics,
      _ => false,
    };
    return !excluded;
  });
  return excluded;
}

Rect _onScreen(SemanticsNode node) {
  var rect = node.rect;
  for (SemanticsNode? n = node; n != null; n = n.parent) {
    if (n.transform case final transform?) {
      rect = MatrixUtils.transformRect(transform, rect);
    }
  }
  return rect;
}

String _singleLine(String text) => text.replaceAll('\n', ' ').trim();
