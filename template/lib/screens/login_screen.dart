import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../models/auth_session.dart';
import '../services/api_client.dart';
import '../services/auth_storage.dart';
import '../utils/auth_errors.dart';
import '../utils/date_time.dart';
import 'otp_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.config,
    required this.apiClient,
    required this.storage,
    required this.onAuthenticated,
  });

  final AppConfig config;
  final ApiClient apiClient;
  final AuthStorage storage;
  final void Function(AuthSession session) onAuthenticated;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _emailController = TextEditingController();
  String _intent = 'login';
  bool _loading = false;

  Future<void> _requestOtp() async {
    if (_loading) return;
    final email = _emailController.text.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      _showMessage('Ingresa un correo electrónico válido.');
      return;
    }
    setState(() => _loading = true);
    try {
      final response = await widget.apiClient.post(
        widget.config.otpRequestPath,
        body: <String, dynamic>{'email': email, 'intent': _intent},
        authenticated: false,
      );
      if (response.statusCode != 201) {
        throw StateError('Respuesta inesperada al solicitar OTP.');
      }
      final data = jsonDecode(response.body);
      if (data is! Map<String, dynamic> || data['expires_at'] is! String) {
        throw const FormatException('Falta expires_at.');
      }
      final expiresAt = parseUtcIso8601(data['expires_at'] as String);
      if (!mounted) return;
      setState(() => _loading = false);
      final nextIntent = await Navigator.of(context).push<String>(
        MaterialPageRoute<String>(
          builder: (context) => OtpScreen(
            config: widget.config,
            apiClient: widget.apiClient,
            storage: widget.storage,
            email: email,
            intent: _intent,
            expiresAt: expiresAt,
            onVerified: widget.onAuthenticated,
          ),
        ),
      );
      if (mounted && (nextIntent == 'login' || nextIntent == 'signup')) {
        setState(() => _intent = nextIntent!);
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      String? actionLabel;
      String? nextIntent;
      if (error.code == 'ACCOUNT_NOT_FOUND' &&
          widget.config.signupEnabled &&
          _intent == 'login') {
        actionLabel = 'Crear cuenta';
        nextIntent = 'signup';
      } else if (error.code == 'ACCOUNT_EXISTS' && _intent == 'signup') {
        actionLabel = 'Iniciar sesión';
        nextIntent = 'login';
      }
      _showMessage(
        authErrorMessage(error, signupEnabled: widget.config.signupEnabled),
        actionLabel: actionLabel,
        onAction: nextIntent == null
            ? null
            : () => setState(() => _intent = nextIntent!),
      );
    } on Object catch (error) {
      debugPrint('Error solicitando OTP: $error');
      if (mounted) {
        _showMessage(
          'No pudimos conectar con el servidor. Inténtalo de nuevo.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showMessage(
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: actionLabel == null
            ? null
            : SnackBarAction(label: actionLabel, onPressed: onAction ?? () {}),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Autenticación')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'Ingresa con tu correo',
                  style: Theme.of(context).textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                if (widget.config.signupEnabled) ...<Widget>[
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    children: <Widget>[
                      ChoiceChip(
                        label: const Text('Iniciar sesión'),
                        selected: _intent == 'login',
                        onSelected: _loading
                            ? null
                            : (_) => setState(() => _intent = 'login'),
                      ),
                      ChoiceChip(
                        label: const Text('Crear cuenta'),
                        selected: _intent == 'signup',
                        onSelected: _loading
                            ? null
                            : (_) => setState(() => _intent = 'signup'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
                TextField(
                  controller: _emailController,
                  enabled: !_loading,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.done,
                  autofillHints: const <String>[AutofillHints.email],
                  decoration: const InputDecoration(
                    labelText: 'Correo electrónico',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _requestOtp(),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _loading ? null : _requestOtp,
                  child: _loading
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Enviar código'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }
}
