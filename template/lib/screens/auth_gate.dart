import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../models/auth_session.dart';
import '../services/api_client.dart';
import '../services/auth_storage.dart';
import 'home_screen.dart';
import 'login_screen.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({
    super.key,
    required this.config,
    this.storage,
    this.client,
  });

  final AppConfig config;
  final AuthStorage? storage;
  final http.Client? client;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final AuthStorage _storage;
  late final ApiClient _apiClient;
  AuthSession? _session;
  bool _checkingSession = true;
  String? _startupError;

  @override
  void initState() {
    super.initState();
    _storage = widget.storage ?? AuthStorage();
    _apiClient = ApiClient(
      config: widget.config,
      storage: _storage,
      onUnauthorized: _handleUnauthorized,
      client: widget.client,
    );
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    if (mounted) {
      setState(() {
        _checkingSession = true;
        _startupError = null;
      });
    }
    try {
      var session = await _storage.readSession();
      if (session != null && widget.config.sessionValidatePath.isNotEmpty) {
        final response = await _apiClient.get(
          widget.config.sessionValidatePath,
        );
        final email = _emailFromProfile(response.body) ?? session.email;
        session = AuthSession(
          accessToken: session.accessToken,
          refreshToken: session.refreshToken,
          email: email,
        );
        await _storage.saveSession(session);
      }
      if (mounted) {
        setState(() {
          _session = session;
          _checkingSession = false;
        });
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _checkingSession = false;
        if (error.statusCode == 401) {
          _session = null;
        } else {
          _startupError =
              'No pudimos validar la sesión. Revisa tu conexión e inténtalo de nuevo.';
        }
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _checkingSession = false;
        _startupError =
            'No pudimos validar la sesión. Revisa tu conexión e inténtalo de nuevo.';
      });
    }
  }

  void _handleUnauthorized() {
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() {
      _session = null;
      _checkingSession = false;
      _startupError = null;
    });
  }

  void _handleAuthenticated(AuthSession session) {
    setState(() => _session = session);
  }

  Future<void> _handleLoggedOut() async {
    try {
      await _storage.clear();
    } on Object catch (error) {
      debugPrint('No se pudo limpiar el storage local: $error');
    }
    if (mounted) {
      setState(() => _session = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checkingSession) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_startupError != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(_startupError!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _restoreSession,
                  child: const Text('Reintentar'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final session = _session;
    if (session == null) {
      return LoginScreen(
        config: widget.config,
        apiClient: _apiClient,
        storage: _storage,
        onAuthenticated: _handleAuthenticated,
      );
    }
    return HomeScreen(
      session: session,
      config: widget.config,
      apiClient: _apiClient,
      onLoggedOut: _handleLoggedOut,
    );
  }

  @override
  void dispose() {
    _apiClient.close();
    super.dispose();
  }
}

String? _emailFromProfile(String body) {
  try {
    final data = jsonDecode(body);
    if (data is! Map<String, dynamic>) return null;
    final user = data['user'];
    final profile = user is Map<String, dynamic> ? user : data;
    final email = profile['email'];
    return email is String ? email : null;
  } on FormatException {
    return null;
  }
}
