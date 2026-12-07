import 'package:flutter_dotenv/flutter_dotenv.dart';

class AppConfig {
  const AppConfig({
    required this.baseUrl,
    required this.otpRequestPath,
    required this.otpVerifyPath,
    required this.signupEnabled,
    required this.refreshPath,
    required this.logoutPath,
    required this.sessionValidatePath,
  });

  factory AppConfig.fromEnv() {
    final config = AppConfig(
      baseUrl: dotenv.env['BASE_URL'] ?? '',
      otpRequestPath: dotenv.env['OTP_REQUEST_PATH'] ?? '',
      otpVerifyPath: dotenv.env['OTP_VERIFY_PATH'] ?? '',
      signupEnabled: dotenv.env['SIGNUP_ENABLED']?.toLowerCase() == 'true',
      refreshPath: dotenv.env['REFRESH_PATH'] ?? '',
      logoutPath: dotenv.env['LOGOUT_PATH'] ?? '',
      sessionValidatePath: dotenv.env['SESSION_VALIDATE_PATH'] ?? '',
    );
    if (config.baseUrl.isEmpty ||
        config.otpRequestPath.isEmpty ||
        config.otpVerifyPath.isEmpty) {
      throw StateError(
        'BASE_URL, OTP_REQUEST_PATH y OTP_VERIFY_PATH son obligatorios en .env.',
      );
    }
    return config;
  }

  final String baseUrl;
  final String otpRequestPath;
  final String otpVerifyPath;
  final bool signupEnabled;
  final String refreshPath;
  final String logoutPath;
  final String sessionValidatePath;
}
