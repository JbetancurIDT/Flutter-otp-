// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../models/auth_session.dart';
import '../services/api_client.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.session,
    required this.config,
    required this.apiClient,
    required this.onLoggedOut,
  });

  final AuthSession session;
  final AppConfig config;
  final ApiClient apiClient;
  final Future<void> Function() onLoggedOut;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _loggingOut = false;

  Future<void> _logout() async {
    setState(() => _loggingOut = true);
    try {
      if (widget.config.logoutPath.isNotEmpty) {
        await widget.apiClient.post(widget.config.logoutPath);
      }
    } on Object catch (error) {
      debugPrint('Logout remoto no confirmado: $error');
    } finally {
      await widget.onLoggedOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Inicio')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                'Hello World',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 12),
              Text(widget.session.email),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _loggingOut ? null : _logout,
                icon: _loggingOut
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.logout),
                label: const Text('Cerrar sesión'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
