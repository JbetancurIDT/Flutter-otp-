import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import 'auth_storage.dart';

class ApiClient {
  ApiClient({
    required AppConfig config,
    required AuthStorage storage,
    required void Function() onUnauthorized,
    http.Client? client,
  })  : _config = config,
        _storage = storage,
        _onUnauthorized = onUnauthorized,
        _client = client ?? http.Client();

  final AppConfig _config;
  final AuthStorage _storage;
  final void Function() _onUnauthorized;
  final http.Client _client;

  Future<http.Response> get(String path, {bool authenticated = true}) {
    return _request('GET', path, authenticated: authenticated);
  }

  Future<http.Response> post(
    String path, {
    Map<String, dynamic> body = const <String, dynamic>{},
    bool authenticated = true,
  }) {
    return _request('POST', path, body: body, authenticated: authenticated);
  }

  Future<http.Response> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
    bool retryOn401 = true,
  }) async {
    var response = await _send(
      method,
      path,
      body: body,
      authenticated: authenticated,
    );
    if (response.statusCode == 401) {
      if (retryOn401 && _config.refreshPath.isNotEmpty && await _refresh()) {
        response = await _send(
          method,
          path,
          body: body,
          authenticated: authenticated,
        );
      }
      if (response.statusCode == 401) {
        try {
          await _storage.clear();
        } on Object {
          // Navigation must still succeed if the platform storage is unavailable.
        }
        _onUnauthorized();
      }
    }
    if (response.statusCode >= 400) {
      throw ApiException.fromResponse(response);
    }
    return response;
  }

  Future<bool> _refresh() async {
    final refreshToken = await _storage.readRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      return false;
    }
    try {
      final response = await _send(
        'POST',
        _config.refreshPath,
        body: <String, dynamic>{'refresh_token': refreshToken},
        authenticated: false,
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return false;
      }
      final data = jsonDecode(response.body);
      if (data is! Map<String, dynamic>) {
        return false;
      }
      final accessToken = data['access_token'];
      if (accessToken is! String || accessToken.isEmpty) {
        return false;
      }
      final newRefreshToken = data['refresh_token'];
      await _storage.saveTokens(
        accessToken: accessToken,
        refreshToken: newRefreshToken is String ? newRefreshToken : null,
      );
      return true;
    } on Object {
      return false;
    }
  }

  Future<http.Response> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    required bool authenticated,
  }) async {
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
    };
    if (authenticated) {
      final accessToken = await _storage.readAccessToken();
      if (accessToken != null && accessToken.isNotEmpty) {
        headers['Authorization'] = 'Bearer $accessToken';
      }
    }
    final uri = Uri.parse('${_config.baseUrl}$path');
    switch (method) {
      case 'GET':
        return _client.get(uri, headers: headers);
      case 'POST':
        return _client.post(
          uri,
          headers: headers,
          body: jsonEncode(body ?? <String, dynamic>{}),
        );
      default:
        throw ArgumentError.value(method, 'method', 'Método HTTP no soportado');
    }
  }

  void close() {
    _client.close();
  }
}

class ApiException implements Exception {
  const ApiException({required this.statusCode, this.code, this.retryAfter});

  factory ApiException.fromResponse(http.Response response) {
    return ApiException(
      statusCode: response.statusCode,
      code: responseErrorCode(response),
      retryAfter: retryAfterSeconds(response),
    );
  }

  final int statusCode;
  final String? code;
  final int? retryAfter;

  @override
  String toString() => 'ApiException($statusCode, $code)';
}

String? responseErrorCode(http.Response response) {
  final data = _responseData(response);
  final detail = data?['detail'];
  if (detail is Map<String, dynamic>) {
    return detail['code']?.toString();
  }
  return null;
}

int? retryAfterSeconds(http.Response response) {
  final data = _responseData(response);
  final detail = data?['detail'];
  final values = <int?>[
    _seconds(data?['retry_after']),
    if (detail is Map<String, dynamic>) _seconds(detail['retry_after']),
    _seconds(response.headers['retry-after']),
  ];
  int? result;
  for (final value in values) {
    if (value != null && (result == null || value > result)) {
      result = value;
    }
  }
  return result;
}

Map<String, dynamic>? _responseData(http.Response response) {
  try {
    final data = jsonDecode(response.body);
    return data is Map<String, dynamic> ? data : null;
  } on FormatException {
    return null;
  }
}

int? _seconds(Object? value) {
  final seconds = value is num ? value.ceil() : int.tryParse('$value');
  return seconds == null || seconds < 0 ? null : seconds;
}
