import 'package:{{PROJECT_NAME}}/config/app_config.dart';
import 'package:{{PROJECT_NAME}}/models/auth_session.dart';
import 'package:{{PROJECT_NAME}}/services/auth_storage.dart';

AppConfig testConfig({
  bool signupEnabled = true,
  String refreshPath = '',
  String logoutPath = '',
  String sessionValidatePath = '',
}) {
  return AppConfig(
    baseUrl: 'https://api.test',
    otpRequestPath: '/request-otp',
    otpVerifyPath: '/verify-otp',
    signupEnabled: signupEnabled,
    refreshPath: refreshPath,
    logoutPath: logoutPath,
    sessionValidatePath: sessionValidatePath,
  );
}

class MemoryAuthStorage extends AuthStorage {
  MemoryAuthStorage([this.session]);

  AuthSession? session;
  int clearCount = 0;
  bool failOnClear = false;

  @override
  Future<String?> readAccessToken() async => session?.accessToken;

  @override
  Future<String?> readRefreshToken() async => session?.refreshToken;

  @override
  Future<AuthSession?> readSession() async => session;

  @override
  Future<void> saveSession(AuthSession value) async {
    session = value;
  }

  @override
  Future<void> saveTokens({
    required String accessToken,
    String? refreshToken,
  }) async {
    session = AuthSession(
      accessToken: accessToken,
      refreshToken: refreshToken ?? session?.refreshToken,
      email: session?.email ?? '',
    );
  }

  @override
  Future<void> clear() async {
    clearCount++;
    if (failOnClear) throw StateError('storage unavailable');
    session = null;
  }
}
