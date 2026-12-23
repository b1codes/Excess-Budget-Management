import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/api/api_client.dart';
import '../../../../core/api/api_exceptions.dart';
import '../../services/auth_service.dart';
import '../widgets/auth_form_parts.dart';
import '../widgets/auth_layout.dart';

/// Asks for an email address and has the API send a reset link to it.
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _emailController = TextEditingController();
  bool _isBusy = false;
  String? _error;

  /// The address the link went to, once it has been requested.
  String? _sentTo;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isBusy) return;
    final email = _emailController.text.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+$').hasMatch(email)) {
      setState(() => _error = 'Enter your email address');
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      await AuthService(context.read<ApiClient>()).requestPasswordReset(email);
      if (mounted) setState(() => _sentTo = email);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AuthLayout(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _sentTo == null ? _form() : _sent(_sentTo!),
          ),
        ),
      ),
    );
  }

  List<Widget> _form() => [
    const AuthFormHeader(
      title: 'Forgot Password',
      message: "Enter your email and we'll send you a link to set a new one.",
    ),
    const SizedBox(height: 32),
    TextField(
      controller: _emailController,
      decoration: InputDecoration(
        labelText: 'Email',
        prefixIcon: const Icon(Icons.email_outlined),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        errorText: _error,
        errorMaxLines: 4,
      ),
      keyboardType: TextInputType.emailAddress,
      autofillHints: const [AutofillHints.email],
      enabled: !_isBusy,
      onSubmitted: (_) => _submit(),
    ),
    const SizedBox(height: 24),
    AuthSubmitButton(
      label: 'Send Link',
      onPressed: _submit,
      isBusy: _isBusy,
      busyLabel: 'Sending the link',
    ),
    const SizedBox(height: 16),
    TextButton(
      onPressed: () => context.go('/login'),
      child: const Text('Back to Login'),
    ),
  ];

  // The API doesn't say whether the account exists, so this mustn't either.
  List<Widget> _sent(String email) => [
    AuthFormHeader(
      title: 'Check Your Email',
      message:
          'If there is an account for $email, a link to set a new password is '
          'on its way. It works for one hour.',
    ),
    const SizedBox(height: 32),
    AuthSubmitButton(
      label: 'Back to Login',
      onPressed: () => context.go('/login'),
    ),
    const SizedBox(height: 16),
    TextButton(
      onPressed: () => setState(() => _sentTo = null),
      child: const Text('Use another email'),
    ),
  ];
}
