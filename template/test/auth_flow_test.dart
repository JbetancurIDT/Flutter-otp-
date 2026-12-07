import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:{{PROJECT_NAME}}/models/auth_session.dart';
import 'package:{{PROJECT_NAME}}/screens/auth_gate.dart';
import 'package:{{PROJECT_NAME}}/screens/otp_screen.dart';
import 'package:{{PROJECT_NAME}}/services/api_client.dart';

import 'helpers/fakes.dart';

void main() {
  testWidgets('login, verify, restart, and failed remote logout',
      (tester) async {
    final storage = MemoryAuthStorage();
    final requests = <http.Request>[];
    http.Response handler(http.Request request) {
      requests.add(request);
      switch (request.url.path) {
        case '/request-otp':
          expect(request.headers.containsKey('Authorization'), isFalse);
          expect(
            jsonDecode(request.body),
            <String, dynamic>{'email': 'person@test.dev', 'intent': 'login'},
          );
          return _json(
              <String, dynamic>{'expires_at': '2027-01-01T00:00:00'}, 201);
        case '/verify-otp':
          expect(
            jsonDecode(request.body),
            <String, dynamic>{'email': 'person@test.dev', 'code': '123456'},
          );
          return _json(<String, dynamic>{
            'access_token': 'access',
            'refresh_token': 'refresh',
            'user': <String, dynamic>{'email': 'person@test.dev'},
          });
        case '/me':
          expect(request.headers['Authorization'], 'Bearer access');
          return _json(<String, dynamic>{'email': 'person@test.dev'});
        case '/logout':
          expect(request.headers['Authorization'], 'Bearer access');
          return _json(<String, dynamic>{
            'detail': <String, dynamic>{'code': 'EMAIL_BUSY'},
          }, 503);
        default:
          throw StateError('Unexpected path: ${request.url.path}');
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        home: AuthGate(
          config: testConfig(logoutPath: '/logout', sessionValidatePath: '/me'),
          storage: storage,
          client: MockClient((request) async => handler(request)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ingresa con tu correo'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'person@test.dev');
    await tester.tap(find.text('Enviar código'));
    await tester.pumpAndSettle();
    expect(find.text('Código de verificación'), findsOneWidget);
    expect(find.textContaining('person@test.dev'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Verificar e ingresar'));
    await tester.pumpAndSettle();
    expect(find.text('Hello World'), findsOneWidget);
    expect(storage.session?.accessToken, 'access');
    expect(storage.session?.refreshToken, 'refresh');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: AuthGate(
          config: testConfig(logoutPath: '/logout', sessionValidatePath: '/me'),
          storage: storage,
          client: MockClient((request) async => handler(request)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Hello World'), findsOneWidget);

    await tester.tap(find.text('Cerrar sesión'));
    await tester.pumpAndSettle();
    expect(find.text('Ingresa con tu correo'), findsOneWidget);
    expect(storage.session, isNull);
    expect(requests.map((request) => request.url.path).toList(), <String>[
      '/request-otp',
      '/verify-otp',
      '/me',
      '/logout',
    ]);
  });

  testWidgets('401 at startup clears storage and returns to login',
      (tester) async {
    final storage = MemoryAuthStorage(
      const AuthSession(accessToken: 'expired', email: 'person@test.dev'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: AuthGate(
          config: testConfig(sessionValidatePath: '/me'),
          storage: storage,
          client: MockClient((request) async {
            expect(request.headers['Authorization'], 'Bearer expired');
            return http.Response('{}', 401);
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Ingresa con tu correo'), findsOneWidget);
    expect(storage.session, isNull);
    expect(storage.clearCount, 1);
  });

  testWidgets('401 during verification pops OTP and returns to login',
      (tester) async {
    final storage = MemoryAuthStorage();
    var verifyRequests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AuthGate(
          config: testConfig(),
          storage: storage,
          client: MockClient((request) async {
            if (request.url.path == '/request-otp') {
              return _json(
                  <String, dynamic>{'expires_at': '2027-01-01T00:00:00Z'}, 201);
            }
            verifyRequests++;
            return http.Response('{}', 401);
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'person@test.dev');
    await tester.tap(find.text('Enviar código'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '123');
    await tester.tap(find.text('Verificar e ingresar'));
    await tester.pumpAndSettle();
    expect(find.text('Ingresa el código de 6 dígitos.'), findsOneWidget);
    expect(verifyRequests, 0);

    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Verificar e ingresar'));
    await tester.pumpAndSettle();
    expect(find.text('Ingresa con tu correo'), findsOneWidget);
    expect(find.text('Código de verificación'), findsNothing);
    expect(storage.session, isNull);
    expect(verifyRequests, 1);
  });

  testWidgets('startup network failure preserves session and retries',
      (tester) async {
    final storage = MemoryAuthStorage(
      const AuthSession(accessToken: 'valid', email: 'person@test.dev'),
    );
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AuthGate(
          config: testConfig(sessionValidatePath: '/me'),
          storage: storage,
          client: MockClient((request) async {
            attempts++;
            if (attempts == 1) throw http.ClientException('offline');
            return _json(<String, dynamic>{'email': 'person@test.dev'});
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Reintentar'), findsOneWidget);
    expect(storage.session?.accessToken, 'valid');

    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(find.text('Hello World'), findsOneWidget);
    expect(attempts, 2);
    expect(storage.session?.accessToken, 'valid');
  });

  testWidgets('local logout returns to login even if storage fails',
      (tester) async {
    final storage = MemoryAuthStorage(
      const AuthSession(accessToken: 'valid', email: 'person@test.dev'),
    )..failOnClear = true;
    await tester.pumpWidget(
      MaterialApp(
        home: AuthGate(
          config: testConfig(),
          storage: storage,
          client: MockClient((request) async => http.Response('{}', 500)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cerrar sesión'));
    await tester.pumpAndSettle();

    expect(find.text('Ingresa con tu correo'), findsOneWidget);
    expect(storage.clearCount, 1);
  });

  testWidgets('token is trusted without a session validation path',
      (tester) async {
    final storage = MemoryAuthStorage(
      const AuthSession(accessToken: 'valid', email: 'person@test.dev'),
    );
    var requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AuthGate(
          config: testConfig(),
          storage: storage,
          client: MockClient((request) async {
            requests++;
            return http.Response('{}', 500);
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Hello World'), findsOneWidget);
    expect(requests, 0);
  });

  testWidgets('invalid email stays local and account recovery selects signup',
      (tester) async {
    final storage = MemoryAuthStorage();
    final intents = <String>[];
    var requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AuthGate(
          config: testConfig(),
          storage: storage,
          client: MockClient((request) async {
            requests++;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            intents.add(body['intent'] as String);
            if (requests == 1) {
              return _json(<String, dynamic>{
                'detail': <String, dynamic>{'code': 'ACCOUNT_NOT_FOUND'},
              }, 404);
            }
            return _json(
                <String, dynamic>{'expires_at': '2027-01-01T00:00:00Z'}, 201);
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'not-an-email');
    await tester.tap(find.text('Enviar código'));
    await tester.pumpAndSettle();
    expect(find.text('Ingresa un correo electrónico válido.'), findsOneWidget);
    expect(requests, 0);

    await tester.enterText(find.byType(TextField), 'person@test.dev');
    await tester.tap(find.text('Enviar código'));
    await tester.pumpAndSettle();
    expect(find.text('Crear cuenta'), findsOneWidget);
    await tester.tap(find.text('Crear cuenta').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enviar código'));
    await tester.pumpAndSettle();

    expect(find.text('Código de verificación'), findsOneWidget);
    expect(intents, <String>['login', 'signup']);
  });

  testWidgets('resend honors server cooldowns, 502 retry, and success floor',
      (tester) async {
    final storage = MemoryAuthStorage();
    var now = DateTime.utc(2026, 12, 7, 12);
    var resends = 0;
    final client = ApiClient(
      config: testConfig(),
      storage: storage,
      onUnauthorized: () {},
      client: MockClient((request) async {
        resends++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['intent'], 'signup');
        expect(body['email'], 'person@test.dev');
        if (resends == 1) {
          return http.Response(
            '{"detail":{"code":"RATE_LIMITED","retry_after":120}}',
            429,
            headers: <String, String>{'retry-after': '90'},
          );
        }
        if (resends == 2) {
          return http.Response(
            '{"detail":{"code":"EMAIL_BUSY","retry_after":45}}',
            503,
            headers: <String, String>{'retry-after': '60'},
          );
        }
        if (resends == 3) {
          return _json(<String, dynamic>{
            'detail': <String, dynamic>{'code': 'EMAIL_DELIVERY_FAILED'},
          }, 502);
        }
        return _json(
            <String, dynamic>{'expires_at': '2027-01-01T00:00:00'}, 201);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: OtpScreen(
          config: testConfig(),
          apiClient: client,
          storage: storage,
          email: 'person@test.dev',
          intent: 'signup',
          expiresAt: now.add(const Duration(minutes: 5)),
          onVerified: (_) {},
          clock: () => now,
        ),
      ),
    );
    expect(find.text('Reenviar en 30s'), findsOneWidget);

    now = now.add(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Reenviar código'));
    await tester.pumpAndSettle();
    expect(find.text('Reenviar en 120s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));

    now = now.add(const Duration(seconds: 120));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Reenviar código'));
    await tester.pumpAndSettle();
    expect(find.text('Reenviar en 60s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));

    now = now.add(const Duration(seconds: 60));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Reenviar código'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No pudimos enviar el correo'), findsOneWidget);
    final retryButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Reenviar código'),
    );
    expect(retryButton.onPressed, isNotNull);

    await tester.tap(find.text('Reenviar código'));
    await tester.pumpAndSettle();
    expect(find.text('Reenviar en 30s'), findsOneWidget);
    expect(resends, 4);
    client.close();
  });
}

http.Response _json(Map<String, dynamic> body, [int statusCode = 200]) {
  return http.Response(
    jsonEncode(body),
    statusCode,
    headers: <String, String>{'content-type': 'application/json'},
  );
}
