class AuthSession {
  const AuthSession({
    required this.accessToken,
    required this.email,
    this.refreshToken,
  });

  final String accessToken;
  final String? refreshToken;
  final String email;
}
