import 'package:flutter/material.dart';

/// An amount at the end of a [ListTile], shrunk to fit when it's very long.
///
/// A [ListTile] gives its trailing widget whatever width it asks for, and
/// fails to lay out at all if that is the whole tile. Billions at a large text
/// size on a phone get there.
class TrailingAmount extends StatelessWidget {
  const TrailingAmount(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, tile) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: tile.maxWidth / 2),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(text, style: style),
        ),
      ),
    );
  }
}
