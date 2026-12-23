import 'dart:math';

import 'package:flutter/material.dart';
import '../breakpoints.dart';

/// A layout widget that displays a master widget (e.g., a list) and an optional
/// detail widget side-by-side on Medium and Expanded screens.
///
/// On Compact screens, only the [master] widget is displayed.
class MasterDetailLayout extends StatelessWidget {
  /// The widget to display on the left (master) pane.
  final Widget master;

  /// The widget to display on the right (detail) pane.
  final Widget? detail;

  /// Less than any window that isn't compact leaves beside the open menu.
  static const double _minWidth = 320;

  const MasterDetailLayout({super.key, required this.master, this.detail});

  @override
  Widget build(BuildContext context) {
    if (context.isCompact) {
      return master;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // Hidden under a full-screen page, a screen keeps its old width while
        // the window is resized. Coming from a phone's, two panes don't fit.
        if (constraints.maxWidth < _minWidth) return master;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Regression: this was always 400 wide. On a tablet with the menu
            // open, that left the detail pane about 200, or nothing at all.
            SizedBox(
              width: min(400, constraints.maxWidth * 0.45),
              child: master,
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child:
                  detail ??
                  const Center(child: Text('Select an item to view details')),
            ),
          ],
        );
      },
    );
  }
}
