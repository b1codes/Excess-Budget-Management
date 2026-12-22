// The monkey: a seeded stream of random taps, drags, typing and window changes
// thrown at whatever is on screen. Shared by the widget-test monkey
// (test/monkey/, against a fake API) and the Chrome one
// (integration_test/monkey_test.dart, against the real stack).
//
// Every choice comes from one Random(seed), and every action is logged, so a
// failure can be replayed from its seed and read from its log.

import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Text people (and attackers, and autocorrect) really do put into fields.
const kNastyText = [
  '',
  ' ',
  '0',
  '-1',
  '12.50',
  '12.345',
  '1,234.56',
  '1e400',
  'NaN',
  'Infinity',
  '99999999999999999999',
  '0.000000001',
  'user@example.com',
  'wrong',
  'O\'Brien "Bobby" <b>&amp;</b>',
  '👨‍👩‍👧‍👦🏳️‍🌈 émojis',
  'مرحبا بالعالم',
  'e\u0301\u0301\u0301\u0301\u0301\u0301\u0301\u0301',
  'line one\nline two',
  r"'; DROP TABLE users; -- $%^&*()\",
];

/// Longer than the API accepts for any name.
final kVeryLongText = 'Pneumonoultramicroscopicsilicovolcanoconiosis ' * 10;

const kPhonePortrait = Size(390, 844);
const kPhoneLandscape = Size(844, 390);
const kTablet = Size(820, 1180);
const kDesktop = Size(1440, 900);

class Monkey {
  Monkey(
    this.tester, {
    required this.seed,
    this.sizes = const [],
    this.textScales = const [],
    this.extraActions = const {},
    this.beforeEachStep,
  }) : _random = Random(seed);

  final WidgetTester tester;
  final int seed;

  /// Window sizes to switch between (rotation, resizing). Empty: never.
  final List<Size> sizes;

  /// System text scales to switch between. Empty: never.
  final List<double> textScales;

  /// More things to do, by the name to log, such as breaking the network.
  /// Each returns a note to add to the log.
  final Map<String, String Function(Random random)> extraActions;

  /// Runs before every step, for steering the app back when the monkey has
  /// wandered into a corner. Returns a note to log if it did anything.
  final Future<String?> Function()? beforeEachStep;

  final Random _random;

  /// What happened, one line per action.
  final log = <String>[];

  /// Overflowing layouts, by message. Kept apart from crashes because the
  /// default test font draws every glyph as a wide square: with it, layouts
  /// overflow that fit in the real font.
  final overflows = <String, int>{};

  /// Known Flutter bugs that were hit, with how often. Not failures.
  final flutterBugs = <String, int>{};

  /// Runs [steps] actions, or for as long as [duration] (whichever is given).
  Future<void> run({int? steps, Duration? duration}) async {
    final clock = Stopwatch()..start();
    for (
      var step = 1;
      steps != null ? step <= steps : clock.elapsed < duration!;
      step++
    ) {
      await _step(step);
    }
  }

  /// Runs [body], usually [run] and some checks, sorting the framework's errors
  /// into the [log] and [overflows].
  Future<void> watch(Future<void> Function() body) async {
    // Build, layout and paint errors come through here. The test binding keeps
    // only the first and a count, so listen in to log each one.
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      final message = details.exceptionAsString().split('\n').first;
      if (message.contains('overflowed by')) {
        overflows.update(_where(details), (n) => n + 1, ifAbsent: () => 1);
        return;
      }
      if (_isFlutterBug(details)) {
        flutterBugs.update(message, (n) => n + 1, ifAbsent: () => 1);
        return;
      }
      _say('  !! $message${_source(details)}');
      report?.call(details);
    };
    try {
      await body();
    } finally {
      FlutterError.onError = report;
    }
  }

  /// Errors inside Flutter itself that no app code can prevent.
  ///
  /// Each entry is tied to the function at fault, so the same message from
  /// anywhere else still fails. Check them again after a Flutter upgrade.
  bool _isFlutterBug(FlutterErrorDetails details) {
    final message = details.exceptionAsString();
    final stack = '${details.stack}';
    bool from(String function) => stack.contains(function);

    // Rotating or resizing with a dropdown's menu open: the button closes the
    // menu from its own build method.
    if (message.startsWith('setState() or markNeedsBuild() called during')) {
      return from('_DropdownButtonState._removeDropdownRoute') &&
          from('_DropdownButtonState.build');
    }
    // Leaving and reopening a page while one snackbar replaces another with
    // the same text: both use the text as their hero tag, so the flight between
    // the pages finds the wrong one. Only an assertion: release builds are fine.
    if (message.contains('heroes.dart') && message.contains('manifest.')) {
      return find.byType(SnackBar, skipOffstage: false).evaluate().isNotEmpty;
    }
    // Resizing the window under a full-screen page. The hidden page below is
    // rebuilt for the new size but keeps its old width until it's shown again,
    // so it can be a wide layout in a phone's width. Any tile that's really on
    // screen and too narrow still fails.
    if (message.contains('widget consumes the entire tile width')) {
      return find
          .byType(ListTile)
          .evaluate()
          .map((tile) => tile.renderObject)
          .whereType<RenderBox>()
          .every((box) => box.constraints.maxWidth > 200);
    }
    // Two fingers on a date picker's OK and its calendar/keyboard switch.
    if (message.startsWith('Null check operator used on a null value')) {
      return stack.trimLeft().startsWith(
        RegExp(r'#0\s+_DatePickerDialogState\._handleOk'),
      );
    }
    return false;
  }

  /// The overflow message with the widget it happened in.
  static String _where(FlutterErrorDetails details) {
    final message = details.exceptionAsString().split('\n').first;
    return '${message.replaceAll(RegExp(r'by [\d.]+ pixels '), '')}'
        '${_source(details)}';
  }

  /// The first line of the app's own code that an error mentions.
  static String _source(FlutterErrorDetails details) {
    final line = RegExp(
      r'(?:/lib/|package:frontend/)(\S+\.dart:\d+)',
    ).firstMatch(details.toString());
    return line == null ? '' : ' (${line.group(1)})';
  }

  void _say(String line) => log.add(line);

  Future<void> _step(int step) async {
    final steered = await beforeEachStep?.call();
    if (steered != null) _say('($steered)');

    final choice = _random.nextDouble();
    final (String name, Future<String> Function() action) = switch (choice) {
      < 0.42 => ('tap', _tapWidget),
      < 0.50 => ('tapAt', _tapAnywhere),
      < 0.57 => ('doubleTap', _doubleTap),
      < 0.63 => ('twoFingers', _twoFingers),
      < 0.72 => ('drag', _drag),
      < 0.75 => ('longPress', _longPress),
      < 0.87 => ('type', _type),
      < 0.90 => ('back', _back),
      < 0.92 => ('background', _background),
      < 0.94 => ('wait', _wait),
      < 0.96 => ('resize', _resize),
      < 0.97 => ('textScale', _textScale),
      _ => ('extra', _extra),
    };
    final line = '#$step $name';
    _say(line);
    final note = await action();
    log[log.lastIndexOf(line)] = '$line $note';

    // Sometimes act again before the app has caught up, sometimes after.
    final pause = [0, 16, 100, 400, 1500][_random.nextInt(5)];
    await tester.pump();
    await tester.pump(Duration(milliseconds: pause));

    final error = tester.takeException();
    if (error != null) fail('Step #$step crashed the app: $error');
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  Size get _screen => tester.view.physicalSize / tester.view.devicePixelRatio;

  Offset _anywhere() => Offset(
    _random.nextDouble() * (_screen.width - 1),
    _random.nextDouble() * (_screen.height - 1),
  );

  /// Something on screen that reacts to taps, and where to touch it.
  (Offset, String)? _pickTarget({bool Function(Widget)? where}) {
    final finder = find.byWidgetPredicate(
      where ??
          (w) =>
              (w is InkResponse && (w.onTap != null || w.onTapDown != null)) ||
              (w is GestureDetector && w.onTap != null) ||
              (w is ButtonStyleButton && w.enabled) ||
              w is EditableText ||
              w is Slider ||
              w is Switch ||
              w is Checkbox,
    );
    final targets = finder.hitTestable().evaluate().toList();
    if (targets.isEmpty) return null;
    final element = targets[_random.nextInt(targets.length)];
    final box = element.renderObject! as RenderBox;
    return (box.localToGlobal(box.size.center(Offset.zero)), _label(element));
  }

  /// A short name for the log: the widget, and any text or icon tooltip in it.
  static String _label(Element element) {
    final words = <String>[];
    void visit(Element e) {
      if (words.length > 2) return;
      final widget = e.widget;
      if (widget is Text) words.add(widget.data ?? '${widget.textSpan}');
      if (widget is Tooltip) words.add(widget.message ?? '');
      if (widget is Icon) words.add('${widget.icon}');
      e.visitChildren(visit);
    }

    element.visitChildren(visit);
    final text = words.join(' / ').replaceAll('\n', ' ');
    final short = text.length > 60 ? '${text.substring(0, 60)}…' : text;
    return '${element.widget.runtimeType} "$short"';
  }

  static String _at(Offset o) => '(${o.dx.round()}, ${o.dy.round()})';

  Future<String> _tapWidget() async {
    final target = _pickTarget();
    if (target == null) return _tapAnywhere();
    await tester.tapAt(target.$1);
    return '${_at(target.$1)} ${target.$2}';
  }

  Future<String> _tapAnywhere() async {
    final at = _anywhere();
    await tester.tapAt(at);
    return _at(at);
  }

  Future<String> _doubleTap() async {
    final target = _pickTarget() ?? (_anywhere(), 'nothing');
    await tester.tapAt(target.$1);
    // Either within one frame, or as fast as a person can.
    final gap = _random.nextBool() ? 0 : 60;
    if (gap > 0) await tester.pump(Duration(milliseconds: gap));
    await tester.tapAt(target.$1);
    return '${_at(target.$1)} ${gap}ms apart ${target.$2}';
  }

  Future<String> _twoFingers() async {
    final first = _pickTarget() ?? (_anywhere(), 'nothing');
    final second = _pickTarget() ?? (_anywhere(), 'nothing');
    final a = await tester.startGesture(first.$1);
    final b = await tester.startGesture(second.$1);
    final move = _random.nextBool();
    if (move) {
      await a.moveBy(Offset(_random.nextDouble() * 80 - 40, 60));
      await b.moveBy(Offset(_random.nextDouble() * 80 - 40, -60));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await b.up();
    await a.up();
    return '${_at(first.$1)} ${first.$2} + ${_at(second.$1)} ${second.$2}'
        '${move ? ', moving' : ''}';
  }

  Future<String> _drag() async {
    final from = _anywhere();
    final by = _random.nextInt(4) == 0
        ? Offset((_random.nextDouble() * 2 - 1) * _screen.width, 0)
        : Offset(0, (_random.nextDouble() * 2 - 1) * _screen.height);
    final kind = _random.nextBool()
        ? PointerDeviceKind.touch
        : PointerDeviceKind.trackpad;
    if (kind == PointerDeviceKind.touch) {
      await tester.flingFrom(from, by, 200 + _random.nextInt(3000).toDouble());
    } else {
      final pointer = TestPointer(tester.nextPointer, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(from));
      await tester.sendEventToBinding(pointer.scroll(-by));
      await tester.sendEventToBinding(pointer.removePointer());
    }
    return '${_at(from)} by ${_at(by)} ${kind.name}';
  }

  Future<String> _longPress() async {
    final target = _pickTarget() ?? (_anywhere(), 'nothing');
    await tester.longPressAt(target.$1);
    return '${_at(target.$1)} ${target.$2}';
  }

  Future<String> _type() async {
    final fields = find.byType(EditableText).hitTestable().evaluate().toList();
    if (fields.isEmpty) return '(no field) ${await _tapWidget()}';
    final field = fields[_random.nextInt(fields.length)];
    // Half the time something valid-looking, so that forms get submitted.
    final text = switch (_random.nextInt(8)) {
      < 3 => '${1 + _random.nextInt(900)}.${10 + _random.nextInt(89)}',
      3 => 'Item ${_random.nextInt(100)}',
      4 => kVeryLongText,
      _ => kNastyText[_random.nextInt(kNastyText.length)],
    };
    await tester.enterText(
      find.byElementPredicate((e) => identical(e, field)),
      text,
    );
    if (_random.nextInt(4) == 0) {
      await tester.testTextInput.receiveAction(TextInputAction.done);
    }
    final short = text.length > 40 ? '${text.substring(0, 40)}…' : text;
    return '"${short.replaceAll('\n', r'\n')}"';
  }

  /// The system back button. On the first page Flutter lets the platform close
  /// the app, which in a test does nothing.
  Future<String> _back() async {
    // In a browser, it would leave the page and end the test.
    final nothingOpen = !tester
        .stateList<NavigatorState>(find.byType(Navigator))
        .any((navigator) => navigator.canPop());
    if (kIsWeb && nothingOpen) return '(nothing to close)';
    await tester.binding.handlePopRoute();
    return '';
  }

  Future<String> _background() async {
    const away = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    final minutes = _random.nextInt(3);
    away.forEach(tester.binding.handleAppLifecycleStateChanged);
    if (minutes > 0) await _elapse(Duration(minutes: minutes));
    away.reversed
        .skip(1)
        .forEach(tester.binding.handleAppLifecycleStateChanged);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    return 'for $minutes min';
  }

  /// Long enough, at times, for the 30-second polls to run.
  Future<String> _wait() async {
    final seconds = [2, 10, 35][_random.nextInt(3)];
    await _elapse(Duration(seconds: seconds));
    return '${seconds}s';
  }

  /// On a device this really waits, so it's cut short there.
  Future<void> _elapse(Duration time) {
    final real = tester.binding is LiveTestWidgetsFlutterBinding;
    return tester.pump(real ? const Duration(seconds: 1) : time);
  }

  Future<String> _resize() async {
    if (sizes.isEmpty) return '(off)';
    final size = sizes[_random.nextInt(sizes.length)];
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    return '${size.width.round()}x${size.height.round()}';
  }

  Future<String> _textScale() async {
    if (textScales.isEmpty) return '(off)';
    final scale = textScales[_random.nextInt(textScales.length)];
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    return '$scale';
  }

  Future<String> _extra() async {
    if (extraActions.isEmpty) return '(none)';
    final names = extraActions.keys.toList();
    final name = names[_random.nextInt(names.length)];
    return '$name ${extraActions[name]!(_random)}';
  }
}
