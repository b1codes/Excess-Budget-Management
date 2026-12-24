import 'package:flutter/material.dart';

import '../../../../core/widgets/semantics_extensions.dart';

/// The title and explanation at the top of a signed-out form.
class AuthFormHeader extends StatelessWidget {
  const AuthFormHeader({super.key, required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
          textAlign: TextAlign.center,
        ).asHeading(),
        const SizedBox(height: 8),
        // Replaces the form once it's sent, so it has to be read out.
        Text(
          message,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ).asLiveRegion(),
      ],
    );
  }
}

/// The main button of a signed-out form. Shows a spinner while [isBusy].
class AuthSubmitButton extends StatelessWidget {
  const AuthSubmitButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isBusy = false,
    this.busyLabel,
  });

  final String label;
  final VoidCallback onPressed;
  final bool isBusy;

  /// What screen readers say while [isBusy].
  final String? busyLabel;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: isBusy ? null : onPressed,
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: isBusy
          ? SizedBox(
              height: 20,
              width: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: busyLabel,
              ),
            )
          : Text(label, style: const TextStyle(fontSize: 16)),
    );
  }
}
