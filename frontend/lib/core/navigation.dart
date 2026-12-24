import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Navigation that a double tap can't run twice.
///
/// A button stays tappable until the next frame after it navigates, and a
/// quick double tap, or two fingers, fits inside that frame. A second pop then
/// closes the screen underneath (or the app's only page, which crashes), and a
/// second push stacks the same screen twice.
extension NavigateOnce on BuildContext {
  /// Whether this widget's route is on top, so not already closing or covered.
  bool get isTopRoute => ModalRoute.of(this)?.isCurrent ?? true;

  /// Closes the route this widget is in and returns true, or does nothing and
  /// returns false if it's already closing.
  ///
  /// Check the result before doing the button's work, so that a double tap
  /// doesn't do that twice either.
  bool popOnce<T extends Object?>([T? result]) {
    if (!isTopRoute) return false;
    Navigator.of(this).pop(result);
    return true;
  }

  /// Opens [location] on top, unless it's already there or something else is
  /// being opened in this frame. (Two fingers on two buttons: the router gives
  /// both pages the same key, and the app goes blank.)
  Future<T?> pushOnce<T extends Object?>(String location) async {
    final router = GoRouter.of(this);
    if (_opening[router] ?? false) return null;
    if (router.state.uri.path == location) return null;
    _opening[router] = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _opening[router] = false)
      ..ensureVisualUpdate();
    return router.push<T>(location);
  }
}

/// The routers that are opening a page in the current frame.
final _opening = Expando<bool>();
