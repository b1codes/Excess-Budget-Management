import 'package:flutter/material.dart';

/// The dropdown entries for picking an account or category by id.
///
/// The list behind them is live: it empties when a background reload fails,
/// and loses an entry that's deleted elsewhere. A dropdown whose selected value
/// has no entry fails to build, so [selected] always gets one.
List<DropdownMenuItem<String>> linkedItems({
  required Iterable<({String id, String name})> items,
  required String? selected,
}) {
  return [
    for (final item in items)
      DropdownMenuItem(value: item.id, child: Text(item.name)),
    if (selected != null && !items.any((item) => item.id == selected))
      DropdownMenuItem(value: selected, child: const Text('Unavailable')),
  ];
}
