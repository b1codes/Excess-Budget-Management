import 'package:flutter/foundation.dart';

/// Runs [body] without failing on overflowing layouts, only on real errors.
///
/// The default test font draws every glyph as a wide square, so layouts that
/// fit in the real font overflow in it. Tests that load the real fonts don't
/// need this.
Future<void> ignoringOverflows(Future<void> Function() body) async {
  final report = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('overflowed by')) return;
    report?.call(details);
  };
  try {
    await body();
  } finally {
    FlutterError.onError = report;
  }
}
