import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/widgets/reload_when_shown.dart';

class _Probe extends StatefulWidget {
  const _Probe(this.onShown);
  final VoidCallback onShown;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with ReloadWhenShown {
  @override
  void onShownAgain() => widget.onShown();

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  testWidgets('fires each time the screen comes back, not on first show', (
    tester,
  ) async {
    var shown = 0;
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder<bool>(
        valueListenable: visible,
        builder: (_, enabled, _) =>
            TickerMode(enabled: enabled, child: _Probe(() => shown++)),
      ),
    );
    expect(shown, 0);

    for (final expected in [1, 2]) {
      visible.value = false;
      await tester.pump();
      expect(shown, expected - 1, reason: 'hiding does not fire');
      visible.value = true;
      await tester.pump();
      expect(shown, expected);
    }
  });

  testWidgets('a screen first built hidden fires when it is shown', (
    tester,
  ) async {
    var shown = 0;
    final visible = ValueNotifier(false);
    addTearDown(visible.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder<bool>(
        valueListenable: visible,
        builder: (_, enabled, _) =>
            TickerMode(enabled: enabled, child: _Probe(() => shown++)),
      ),
    );
    visible.value = true;
    await tester.pump();
    expect(shown, 1);
  });
}
