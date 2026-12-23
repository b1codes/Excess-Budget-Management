import 'package:flutter/material.dart';

import 'semantics_extensions.dart';

/// Shown in place of content that failed to load.
///
/// The tabs stay open in the background, so without a way to retry, one that
/// failed once stayed broken until the app was restarted. (Pulling to refresh
/// needs a list to pull, and a touch screen.)
class LoadError extends StatelessWidget {
  const LoadError({super.key, required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Error: $message',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
              textAlign: TextAlign.center,
            ).asLiveRegion(),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
