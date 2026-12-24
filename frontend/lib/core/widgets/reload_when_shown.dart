import 'package:flutter/widgets.dart';

/// For screens the tab shell keeps mounted while another tab is open: calls
/// [onShownAgain] each time the screen comes back into view, so it can
/// reload anything that may have changed elsewhere in the meantime.
///
/// The shell (go_router's indexed stack) disables tickers in hidden tabs,
/// and so does a navigator for a route covered by another one. This mixin
/// watches for [TickerMode] turning back on.
mixin ReloadWhenShown<T extends StatefulWidget> on State<T> {
  bool? _wasShown;

  /// Called when the screen is shown again, not when it first appears.
  void onShownAgain();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = TickerMode.valuesOf(context).enabled;
    if (_wasShown == false && shown) onShownAgain();
    _wasShown = shown;
  }
}
