import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:{{PROJECT_NAME}}/models/auth_session.dart';
import 'package:{{PROJECT_NAME}}/services/api_client.dart';
import 'package:{{PROJECT_NAME}}/utils/auth_errors.dart';
import 'package:{{PROJECT_NAME}}/utils/date_time.dart';

import 'helpers/fakes.dart';

void main() {
  group('ApiClient', () {
    test('injects Bearer only into authenticated requests', () async {
      final storage = MemoryAuthStorage(
        const AuthSession(accessToken: 'secret', email: 'person@test.dev'),
      );
      final requests = <http.Request>[];
      final client = ApiClient(
        config: testConfig(),
        storage: storage,
        onUnauthorized: () {},
        client: MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 200);
        }),
      );

      await client.get('/private');
      await client.post('/public', authenticated: false);

      expect(requests[0].headers['Authorization'], 'Bearer secret');
      expect(requests[1].headers.containsKey('Authorization'), isFalse);
      expect(requests[1].headers['Content-Type'], 'application/json');
      client.close();
    });

    test('refreshes once and retries with the new access token', () async {
      final storage = MemoryAuthStorage(
        const AuthSession(
          accessToken: 'old-access',
          refreshToken: 'old-refresh',
          email: 'person@test.dev',
        ),
      );
      var privateRequests = 0;
      var refreshRequests = 0;
      var unauthorized = 0;
      final client = ApiClient(
        config: testConfig(refreshPath: '/refresh'),
        storage: storage,
        onUnauthorized: () => unauthorized++,
        client: MockClient((request) async {
          if (request.url.path == '/refresh') {
            refreshRequests++;
            expect(
              jsonDecode(request.body),
              <String, dynamic>{'refresh_token': 'old-refresh'},
            );
            expect(request.headers.containsKey('Authorization'), isFalse);
            return http.Response(
              jsonEncode(<String, dynamic>{
                'access_token': 'new-access',
                'refresh_token': 'new-refresh',
              }),
              200,
            );
          }
          privateRequests++;
          if (privateRequests == 1) {
            expect(request.headers['Authorization'], 'Bearer old-access');
            return http.Response('{}', 401);
          }
          expect(request.headers['Authorization'], 'Bearer new-access');
          return http.Response('{"email":"person@test.dev"}', 200);
        }),
      );

      final response = await client.get('/me');

      expect(response.statusCode, 200);
      expect(privateRequests, 2);
      expect(refreshRequests, 1);
      expect(unauthorized, 0);
      expect(storage.session?.accessToken, 'new-access');
      expect(storage.session?.refreshToken, 'new-refresh');
      client.close();
    });

    test('clears the session and reports unauthorized after a failed refresh',
        () async {
      final storage = MemoryAuthStorage(
        const AuthSession(
          accessToken: 'old-access',
          refreshToken: 'old-refresh',
          email: 'person@test.dev',
        ),
      );
      var unauthorized = 0;
      var refreshRequests = 0;
      final client = ApiClient(
        config: testConfig(refreshPath: '/refresh'),
        storage: storage,
        onUnauthorized: () => unauthorized++,
        client: MockClient((request) async {
          if (request.url.path == '/refresh') {
            refreshRequests++;
            return http.Response('{}', 401);
          }
          return http.Response('{}', 401);
        }),
      );

      await expectLater(client.get('/me'), throwsA(isA<ApiException>()));
      expect(refreshRequests, 1);
      expect(unauthorized, 1);
      expect(storage.session, isNull);
      client.close();
    });

    test('network failures do not destroy a valid local session', () async {
      final storage = MemoryAuthStorage(
        const AuthSession(accessToken: 'token', email: 'person@test.dev'),
      );
      var unauthorized = 0;
      final client = ApiClient(
        config: testConfig(),
        storage: storage,
        onUnauthorized: () => unauthorized++,
        client: MockClient((request) async {
          throw http.ClientException('offline');
        }),
      );

      await expectLater(
          client.get('/me'), throwsA(isA<http.ClientException>()));
      expect(storage.session?.accessToken, 'token');
      expect(unauthorized, 0);
      client.close();
    });

    test('unauthorized navigation still runs if storage cleanup fails',
        () async {
      final storage = MemoryAuthStorage(
        const AuthSession(accessToken: 'token', email: 'person@test.dev'),
      )..failOnClear = true;
      var unauthorized = 0;
      final client = ApiClient(
        config: testConfig(),
        storage: storage,
        onUnauthorized: () => unauthorized++,
        client: MockClient((request) async => http.Response('{}', 401)),
      );

      await expectLater(client.get('/me'), throwsA(isA<ApiException>()));
      expect(unauthorized, 1);
      client.close();
    });
  });

  group('backend response contract', () {
    test('uses structured codes and the largest valid retry value', () {
      final response = http.Response(
        jsonEncode(<String, dynamic>{
          'retry_after': 30,
          'detail': <String, dynamic>{
            'code': 'RATE_LIMITED',
            'message': 'text must not drive behavior',
            'retry_after': 120,
          },
        }),
        429,
        headers: <String, String>{'Retry-After': '90'},
      );
      final error = ApiException.fromResponse(response);
      expect(error.code, 'RATE_LIMITED');
      expect(error.retryAfter, 120);
      expect(
          authErrorMessage(error, signupEnabled: true), contains('Demasiados'));
    });

    test('supports root retry values, headers, and malformed responses', () {
      final root = http.Response(
        '{"detail":{"code":"EMAIL_BUSY"},"retry_after":120}',
        503,
      );
      expect(retryAfterSeconds(root), 120);
      expect(responseErrorCode(root), 'EMAIL_BUSY');

      final header = http.Response('{}', 429,
          headers: <String, String>{'retry-after': '45'});
      expect(retryAfterSeconds(header), 45);
      expect(retryAfterSeconds(http.Response('not-json', 429)), isNull);
      expect(
        retryAfterSeconds(http.Response('{"retry_after":-1}', 429)),
        isNull,
      );
      expect(responseErrorCode(http.Response('{"detail":[]}', 422)), isNull);
    });

    test('maps every required backend code without reading message text', () {
      const codes = <String>[
        'INTENT_REQUIRED',
        'ACCOUNT_DISABLED',
        'ACCOUNT_NOT_FOUND',
        'ACCOUNT_EXISTS',
        'RATE_LIMITED',
        'EMAIL_DELIVERY_FAILED',
        'EMAIL_BUSY',
      ];
      for (final code in codes) {
        final error = ApiException(statusCode: 400, code: code);
        expect(authErrorMessage(error, signupEnabled: true), isNotEmpty);
      }
      expect(
        authErrorMessage(const ApiException(statusCode: 422),
            signupEnabled: true),
        contains('Revisa'),
      );
    });

    test('parses timezone-less expiration as UTC', () {
      final value = parseUtcIso8601('2026-12-07T12:00:00');
      expect(value.isUtc, isTrue);
      expect(value.toIso8601String(), '2026-12-07T12:00:00.000Z');
      expect(
        parseUtcIso8601('2026-12-07T12:00:00+02:00').toIso8601String(),
        '2026-12-07T10:00:00.000Z',
      );
    });
  });
}
