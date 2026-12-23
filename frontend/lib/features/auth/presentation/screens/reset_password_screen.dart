import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/api/api_client.dart';
import '../../../../core/api/api_exceptions.dart';
import '../../bloc/auth_bloc.dart';
import '../../bloc/auth_event.dart';
import '../../bloc/auth_state.dart';
import '../../services/auth_service.dart';
import '../widgets/auth_form_parts.dart';
import '../widgets/auth_layout.dart';

enum _Step { form, badLink, done }

/// Where the emailed link leads: sets a new password using its [token].
class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key, required this.token});

  final String? token;

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  static const _minLength = 8;

  final _passwordController = TextEditingController();
  late _Step _step = (widget.token ?? '').isEmpty ? _Step.badLink : _Step.form;
  bool _isBusy = false;
  bool _obscurePassword = true;
  String? _error;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isBusy) return;
    final password = _passwordController.text;
    if (password.length < _minLength) {
      setState(() => _error = 'Use at least $_minLength characters');
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
    });
    final authBloc = context.read<AuthBloc>();
    try {
      await AuthService(
        context.read<ApiClient>(),
      ).confirmPasswordReset(widget.token!, password);
      // The new password ended every session, including one on this device.
      if (authBloc.state is AuthAuthenticated) {
        authBloc.add(AuthLogoutRequested());
      }
      if (mounted) setState(() => _step = _Step.done);
    } on ApiAuthException {
      if (mounted) setState(() => _step = _Step.badLink);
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
            children: switch (_step) {
              _Step.form => _form(),
              _Step.badLink => _badLink(),
              _Step.done => _done(),
            },
          ),
        ),
      ),
    );
  }

  List<Widget> _form() => [
    const AuthFormHeader(
      title: 'Set a New Password',
      message: "You'll be signed out on all your devices.",
    ),
    const SizedBox(height: 32),
    TextField(
      controller: _passwordController,
      decoration: InputDecoration(
        labelText: 'Password',
        helperText: 'At least $_minLength characters',
        prefixIcon: const Icon(Icons.lock_outline),
        suffixIcon: IconButton(
          icon: Icon(
            _obscurePassword ? Icons.visibility : Icons.visibility_off,
          ),
          tooltip: _obscurePassword ? 'Show password' : 'Hide password',
          onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        errorText: _error,
        errorMaxLines: 4,
      ),
      obscureText: _obscurePassword,
      autofillHints: const [AutofillHints.newPassword],
      enabled: !_isBusy,
      onSubmitted: (_) => _submit(),
    ),
    const SizedBox(height: 24),
    AuthSubmitButton(
      label: 'Save Password',
      onPressed: _submit,
      isBusy: _isBusy,
      busyLabel: 'Saving your password',
    ),
  ];

  List<Widget> _badLink() => [
    const AuthFormHeader(
      title: 'This Link No Longer Works',
      message:
          'Reset links work once, for one hour. Ask for a new one and use the '
          'latest email.',
    ),
    const SizedBox(height: 32),
    AuthSubmitButton(
      label: 'Get a New Link',
      onPressed: () => context.go('/forgot-password'),
    ),
    const SizedBox(height: 16),
    TextButton(
      onPressed: () => context.go('/login'),
      child: const Text('Back to Login'),
    ),
  ];

  List<Widget> _done() => [
    const AuthFormHeader(
      title: 'Password Changed',
      message: 'Log in with your new password to continue.',
    ),
    const SizedBox(height: 32),
    AuthSubmitButton(label: 'Log In', onPressed: () => context.go('/login')),
  ];
}
