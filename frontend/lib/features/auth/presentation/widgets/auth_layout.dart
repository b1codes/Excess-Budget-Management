import 'package:flutter/material.dart';

import '../../../../core/breakpoints.dart';
import '../../../../core/theme/refractive_glass.dart';
import 'branding_panel.dart';

/// The frame around the signed-out forms: a glass card on phones, and beside
/// the branding on wider screens.
class AuthLayout extends StatelessWidget {
  const AuthLayout({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < Breakpoints.compact;

        if (isCompact) {
          return SafeArea(
            child: Center(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: RefractiveGlass(child: child),
                ),
              ),
            ),
          );
        } else {
          return Row(
            children: [
              const Expanded(flex: 1, child: BrandingPanel()),
              Expanded(
                flex: 1,
                child: SafeArea(
                  child: Center(
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: SingleChildScrollView(child: child),
                    ),
                  ),
                ),
              ),
            ],
          );
        }
      },
    );
  }
}
