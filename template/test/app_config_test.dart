import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:{{PROJECT_NAME}}/config/app_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('generated .env is bundled and produces the runtime config', () async {
    await dotenv.load(fileName: '.env');
    final config = AppConfig.fromEnv();

    expect(config.baseUrl, '{{BACKEND_BASE_URL}}');
    expect(config.otpRequestPath, '{{OTP_REQUEST_PATH}}');
    expect(config.otpVerifyPath, '{{OTP_VERIFY_PATH}}');
    expect(config.signupEnabled, '{{SIGNUP_ENABLED}}' == 'true');
    expect(config.refreshPath, '{{REFRESH_PATH}}');
    expect(config.logoutPath, '{{LOGOUT_PATH}}');
    expect(config.sessionValidatePath, '{{SESSION_VALIDATE_PATH}}');
  });
}
