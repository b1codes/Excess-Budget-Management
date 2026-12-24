import 'package:flutter/widgets.dart';

extension SemanticsExtensions on Widget {
  /// Marks this text as a heading, so screen reader users can jump between
  /// the sections of a screen.
  Widget asHeading() => Semantics(container: true, header: true, child: this);

  /// Has screen readers read this out when it appears or changes, without the
  /// user having to find it. For errors shown in the page; snack bars and form
  /// field errors already do this.
  Widget asLiveRegion() =>
      Semantics(container: true, liveRegion: true, child: this);
}
