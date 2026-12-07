import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/app_config.dart';
import '../models/auth_session.dart';
import '../services/api_client.dart';
import '../services/auth_storage.dart';
import '../utils/auth_errors.dart';
import '../utils/date_time.dart';

class OtpScreen extends StatefulWidget {
  const OtpScreen({
    super.key,
    required this.config,
    required this.apiClient,
    required this.storage,
    required this.email,
    required this.intent,
    required this.expiresAt,
    required this.onVerified,
    this.clock,
  });

  final AppConfig config;
  final ApiClient apiClient;
  final AuthStorage storage;
  final String email;
  final String intent;
  final DateTime expiresAt;
  final void Function(AuthSession session) onVerified;
  final DateTime Function()? clock;

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final TextEditingController _codeController = TextEditingController();
  late DateTime _expiresAt;
  late DateTime _cooldownUntil;
  late final DateTime Function() _now;
  Timer? _ticker;
  bool _verifying = false;
  bool _resending = false;

  @override
  void initState() {
    super.initState();
    _now = widget.clock ?? DateTime.now;
    _cooldownUntil = _now().add(const Duration(seconds: 30));
    _expiresAt = widget.expiresAt;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _resend() async {
    if (_resending || _verifying || _remaining(_cooldownUntil) > 0) return;
    setState(() => _resending = true);
    try {
      final response = await widget.apiClient.post(
        widget.config.otpRequestPath,
        body: <String, dynamic>{'email': widget.email, 'intent': widget.intent},
        authenticated: false,
      );
      if (response.statusCode != 201) {
        throw StateError('Respuesta inesperada al reenviar OTP.');
      }
      final data = jsonDecode(response.body);
      if (data is! Map<String, dynamic> || data['expires_at'] is! String) {
        throw const FormatException('Falta expires_at.');
      }
      final cooldown = math.max(30, retryAfterSeconds(response) ?? 0);
      if (!mounted) return;
      setState(() {
        _expiresAt = parseUtcIso8601(data['expires_at'] as String);
        _cooldownUntil = _now().add(Duration(seconds: cooldown));
        _codeController.clear();
      });
      _showMessage('Código reenviado.');
    } on ApiException catch (error) {
      if (!mounted) return;
      if ((error.statusCode == 429 || error.statusCode == 503) &&
          error.retryAfter != null) {
        setState(() {
          _cooldownUntil = _now().add(
            Duration(seconds: error.retryAfter!),
          );
        });
      }
      String? actionLabel;
      String? nextIntent;
      if (error.code == 'ACCOUNT_NOT_FOUND' && widget.config.signupEnabled) {
        actionLabel = 'Crear cuenta';
        nextIntent = 'signup';
      } else if (error.code == 'ACCOUNT_EXISTS') {
        actionLabel = 'Iniciar sesión';
        nextIntent = 'login';
      }
      _showMessage(
        authErrorMessage(error, signupEnabled: widget.config.signupEnabled),
        actionLabel: actionLabel,
        onAction: nextIntent == null
            ? null
            : () => Navigator.of(context).pop(nextIntent),
      );
    } on Object catch (error) {
      debugPrint('Error reenviando OTP: $error');
      if (mounted) {
        _showMessage(
          'No pudimos conectar con el servidor. Inténtalo de nuevo.',
        );
      }
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  Future<void> _verify() async {
    if (_verifying || _resending) return;
    final code = _codeController.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      _showMessage('Ingresa el código de 6 dígitos.');
      return;
    }
    setState(() => _verifying = true);
    try {
      final response = await widget.apiClient.post(
        widget.config.otpVerifyPath,
        body: <String, dynamic>{'email': widget.email, 'code': code},
        authenticated: false,
      );
      final data = jsonDecode(response.body);
      if (data is! Map<String, dynamic> || data['access_token'] is! String) {
        throw const FormatException('Falta access_token.');
      }
      final user = data['user'];
      final profileEmail = user is Map<String, dynamic> ? user['email'] : null;
      final refreshToken = data['refresh_token'];
      final session = AuthSession(
        accessToken: data['access_token'] as String,
        refreshToken: refreshToken is String ? refreshToken : null,
        email: profileEmail is String ? profileEmail : widget.email,
      );
      await widget.storage.saveSession(session);
      if (!mounted) return;
      widget.onVerified(session);
      Navigator.of(context).pop();
    } on ApiException catch (error) {
      if (!mounted) return;
      String? actionLabel;
      String? nextIntent;
      if (error.code == 'ACCOUNT_NOT_FOUND' && widget.config.signupEnabled) {
        actionLabel = 'Crear cuenta';
        nextIntent = 'signup';
      } else if (error.code == 'ACCOUNT_EXISTS') {
        actionLabel = 'Iniciar sesión';
        nextIntent = 'login';
      }
      _showMessage(
        authErrorMessage(error, signupEnabled: widget.config.signupEnabled),
        actionLabel: actionLabel,
        onAction: nextIntent == null
            ? null
            : () => Navigator.of(context).pop(nextIntent),
      );
    } on Object catch (error) {
      debugPrint('Error verificando OTP: $error');
      if (mounted) {
        _showMessage('No pudimos verificar el código. Inténtalo de nuevo.');
      }
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  int _remaining(DateTime value) {
    final milliseconds = value.difference(_now()).inMilliseconds;
    return math.max(0, (milliseconds / 1000).ceil());
  }

  String _twoDigits(int value) => value.toString().padLeft(2, '0');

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
    final cooldown = _remaining(_cooldownUntil);
    final expiresIn = _remaining(_expiresAt);
    final minutes = expiresIn ~/ 60;
    final seconds = expiresIn % 60;
    return Scaffold(
      appBar: AppBar(title: const Text('Código de verificación')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'Enviamos un código de 6 dígitos a ${widget.email}.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  expiresIn > 0
                      ? 'Expira en ${_twoDigits(minutes)}:${_twoDigits(seconds)}'
                      : 'El código expiró. Solicita uno nuevo.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: expiresIn > 0
                        ? Theme.of(context).colorScheme.onSurfaceVariant
                        : Theme.of(context).colorScheme.error,
                  ),
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _codeController,
                  enabled: !_verifying && !_resending,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  autofillHints: const <String>[AutofillHints.oneTimeCode],
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'Código',
                    hintText: '000000',
                    counterText: '',
                    border: OutlineInputBorder(),
                  ),
                  maxLength: 6,
                  onSubmitted: (_) => _verify(),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _verifying || _resending ? null : _verify,
                  child: _verifying
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Verificar e ingresar'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed:
                      cooldown > 0 || _resending || _verifying ? null : _resend,
                  child: _resending
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          cooldown > 0
                              ? 'Reenviar en ${cooldown}s'
                              : 'Reenviar código',
                        ),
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
    _ticker?.cancel();
    _codeController.dispose();
    super.dispose();
  }
}
