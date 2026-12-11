#!/usr/bin/env python3
from __future__ import annotations

import argparse
import base64
import hashlib
import hmac
import json
import re
import secrets
import threading
import time
import traceback
import uuid
from dataclasses import dataclass
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Callable
from urllib.parse import urlsplit

DEFAULT_HOST = "127.0.0.1"
DEFAULT_PORT = 48763
OTP_TTL_SECONDS = 5 * 60
RESEND_COOLDOWN_SECONDS = 30
MAX_OTP_ATTEMPTS = 5
ACCESS_TOKEN_TTL_SECONDS = 2 * 24 * 60 * 60
SESSION_TTL_SECONDS = 30 * 24 * 60 * 60
JWT_ISSUER = "flutter-otp-mock"
JWT_AUDIENCE = "flutter-otp-app"
MOCK_USER_EMAILS = (
    "alice@example.com",
    "bob@example.com",
    "charlie@example.com",
)
EMAIL_PATTERN = re.compile(r"^[^\s@]+@[^\s@]+\.[^\s@]+$")


class AuthError(Exception):
    def __init__(
        self,
        status: int,
        code: str,
        message: str,
        retry_after: int | None = None,
    ) -> None:
        super().__init__(message)
        self.status = status
        self.code = code
        self.message = message
        self.retry_after = retry_after


@dataclass
class User:
    id: str
    email: str


@dataclass
class OtpChallenge:
    email: str
    intent: str
    code_hash: str
    expires_at: float
    attempts: int = 0


@dataclass
class AuthSession:
    id: str
    user_id: str
    created_at: float
    expires_at: float
    revoked_at: float | None = None


@dataclass
class RefreshToken:
    session_id: str
    expires_at: float
    revoked_at: float | None = None
    replaced_by: str | None = None


class AuthStore:
    def __init__(
        self,
        now: Callable[[], float] = time.time,
        otp_factory: Callable[[], str] | None = None,
    ) -> None:
        self._now = now
        self._otp_factory = otp_factory or self._random_otp
        self._jwt_secret = secrets.token_bytes(32)
        self._hash_key = secrets.token_bytes(32)
        self._lock = threading.RLock()
        self.users: dict[str, User] = {
            email: User(id=str(uuid.uuid4()), email=email)
            for email in MOCK_USER_EMAILS
        }
        self.challenges: dict[str, OtpChallenge] = {}
        self.sessions: dict[str, AuthSession] = {}
        self.refresh_tokens: dict[str, RefreshToken] = {}
        self.last_requests: dict[tuple[str, str], float] = {}

    @staticmethod
    def _random_otp() -> str:
        return f"{secrets.randbelow(1_000_000):06d}"

    @staticmethod
    def normalize_email(value: Any) -> str:
        if not isinstance(value, str):
            raise AuthError(422, "VALIDATION_ERROR", "A valid email is required.")
        email = value.strip().lower()
        if not EMAIL_PATTERN.fullmatch(email):
            raise AuthError(422, "VALIDATION_ERROR", "A valid email is required.")
        return email

    def _digest(self, value: str) -> str:
        return hmac.new(self._hash_key, value.encode(), hashlib.sha256).hexdigest()

    @staticmethod
    def _utc_iso(timestamp: float) -> str:
        return (
            datetime.fromtimestamp(timestamp, timezone.utc)
            .isoformat(timespec="seconds")
            .replace("+00:00", "Z")
        )

    def request_otp(self, email_value: Any, intent: Any, ip: str) -> str:
        email = self.normalize_email(email_value)
        if intent not in {"login", "signup"}:
            raise AuthError(
                400,
                "INTENT_REQUIRED",
                "Intent must be either login or signup.",
            )

        with self._lock:
            now = self._now()
            user = self.users.get(email)
            if intent == "login" and user is None:
                raise AuthError(
                    404,
                    "ACCOUNT_NOT_FOUND",
                    "No account exists for this email.",
                )
            if intent == "signup" and user is not None:
                raise AuthError(
                    409,
                    "ACCOUNT_EXISTS",
                    "An account already exists for this email.",
                )

            request_key = (ip, email)
            previous_request = self.last_requests.get(request_key)
            if previous_request is not None:
                elapsed = now - previous_request
                if elapsed < RESEND_COOLDOWN_SECONDS:
                    retry_after = max(
                        1, int(RESEND_COOLDOWN_SECONDS - elapsed + 0.999)
                    )
                    raise AuthError(
                        429,
                        "RATE_LIMITED",
                        "Wait before requesting another code.",
                        retry_after,
                    )

            code = self._otp_factory()
            expires_at = now + OTP_TTL_SECONDS
            self.challenges[email] = OtpChallenge(
                email=email,
                intent=intent,
                code_hash=self._digest(f"{email}:{code}"),
                expires_at=expires_at,
            )
            self.last_requests[request_key] = now

        print("\n" + "=" * 60, flush=True)
        print(f"OTP for {email} ({intent}): {code}", flush=True)
        print(f"Expires at: {self._utc_iso(expires_at)}", flush=True)
        print("=" * 60 + "\n", flush=True)
        return self._utc_iso(expires_at)

    def verify_otp(self, email_value: Any, code: Any) -> dict[str, Any]:
        email = self.normalize_email(email_value)
        if not isinstance(code, str) or not re.fullmatch(r"\d{6}", code):
            raise AuthError(
                422,
                "VALIDATION_ERROR",
                "Code must contain exactly six digits.",
            )

        with self._lock:
            now = self._now()
            challenge = self.challenges.get(email)
            if challenge is None:
                raise AuthError(
                    400,
                    "OTP_INVALID",
                    "The code is invalid. Request a new one if needed.",
                )
            if challenge.expires_at <= now:
                del self.challenges[email]
                raise AuthError(
                    410,
                    "OTP_EXPIRED",
                    "The code has expired. Request a new one.",
                )
            if challenge.attempts >= MAX_OTP_ATTEMPTS:
                raise AuthError(
                    429,
                    "OTP_ATTEMPTS_EXCEEDED",
                    "Too many verification attempts.",
                    max(1, int(challenge.expires_at - now)),
                )

            candidate_hash = self._digest(f"{email}:{code}")
            if not hmac.compare_digest(candidate_hash, challenge.code_hash):
                challenge.attempts += 1
                if challenge.attempts >= MAX_OTP_ATTEMPTS:
                    raise AuthError(
                        429,
                        "OTP_ATTEMPTS_EXCEEDED",
                        "Too many verification attempts. Request a new code.",
                        max(1, int(challenge.expires_at - now)),
                    )
                raise AuthError(
                    400,
                    "OTP_INVALID",
                    "The code is invalid.",
                )

            user = self.users.get(email)
            if challenge.intent == "login" and user is None:
                raise AuthError(
                    404,
                    "ACCOUNT_NOT_FOUND",
                    "No account exists for this email.",
                )
            if challenge.intent == "signup":
                if user is not None:
                    raise AuthError(
                        409,
                        "ACCOUNT_EXISTS",
                        "An account already exists for this email.",
                    )
                user = User(id=str(uuid.uuid4()), email=email)
                self.users[email] = user
            assert user is not None

            del self.challenges[email]
            session = self._create_session_locked(user, now)
            return self._token_response(user, session, self._new_refresh_locked(session))

    def _create_session_locked(self, user: User, now: float) -> AuthSession:
        session = AuthSession(
            id=str(uuid.uuid4()),
            user_id=user.id,
            created_at=now,
            expires_at=now + SESSION_TTL_SECONDS,
        )
        self.sessions[session.id] = session
        return session

    def _new_refresh_locked(self, session: AuthSession) -> str:
        raw_token = secrets.token_urlsafe(32)
        token_hash = self._digest(raw_token)
        self.refresh_tokens[token_hash] = RefreshToken(
            session_id=session.id,
            expires_at=session.expires_at,
        )
        return raw_token

    def _token_response(
        self,
        user: User,
        session: AuthSession,
        refresh_token: str,
    ) -> dict[str, Any]:
        return {
            "access_token": self._issue_access_token(user, session),
            "refresh_token": refresh_token,
            "token_type": "Bearer",
            "expires_in": ACCESS_TOKEN_TTL_SECONDS,
            "user": {"id": user.id, "email": user.email},
        }

    @staticmethod
    def _base64url_encode(value: bytes) -> str:
        return base64.urlsafe_b64encode(value).rstrip(b"=").decode()

    @staticmethod
    def _base64url_decode(value: str) -> bytes:
        return base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))

    def _issue_access_token(self, user: User, session: AuthSession) -> str:
        now = int(self._now())
        header = {"alg": "HS256", "typ": "JWT"}
        payload = {
            "sub": user.id,
            "email": user.email,
            "sid": session.id,
            "jti": str(uuid.uuid4()),
            "iat": now,
            "nbf": now,
            "exp": now + ACCESS_TOKEN_TTL_SECONDS,
            "iss": JWT_ISSUER,
            "aud": JWT_AUDIENCE,
            "token_type": "access",
        }
        encoded_header = self._base64url_encode(
            json.dumps(header, separators=(",", ":")).encode()
        )
        encoded_payload = self._base64url_encode(
            json.dumps(payload, separators=(",", ":")).encode()
        )
        signing_input = f"{encoded_header}.{encoded_payload}"
        signature = hmac.new(
            self._jwt_secret, signing_input.encode(), hashlib.sha256
        ).digest()
        return f"{signing_input}.{self._base64url_encode(signature)}"

    def _decode_access_token(self, token: str) -> dict[str, Any]:
        try:
            encoded_header, encoded_payload, encoded_signature = token.split(".")
            header = json.loads(self._base64url_decode(encoded_header))
            if header != {"alg": "HS256", "typ": "JWT"}:
                raise ValueError("Unexpected JWT header")
            signing_input = f"{encoded_header}.{encoded_payload}"
            expected_signature = hmac.new(
                self._jwt_secret, signing_input.encode(), hashlib.sha256
            ).digest()
            supplied_signature = self._base64url_decode(encoded_signature)
            if not hmac.compare_digest(expected_signature, supplied_signature):
                raise ValueError("Invalid signature")
            payload = json.loads(self._base64url_decode(encoded_payload))
            if not isinstance(payload, dict):
                raise ValueError("Invalid payload")
            if (
                payload.get("iss") != JWT_ISSUER
                or payload.get("aud") != JWT_AUDIENCE
                or payload.get("token_type") != "access"
                or not isinstance(payload.get("sub"), str)
                or not isinstance(payload.get("sid"), str)
            ):
                raise ValueError("Invalid claims")
            now = self._now()
            if float(payload["nbf"]) > now:
                raise ValueError("Token is not active")
            if float(payload["exp"]) <= now:
                raise AuthError(
                    401,
                    "ACCESS_TOKEN_EXPIRED",
                    "The access token has expired.",
                )
            return payload
        except AuthError:
            raise
        except (ValueError, KeyError, TypeError, json.JSONDecodeError):
            raise AuthError(
                401,
                "ACCESS_TOKEN_INVALID",
                "The access token is invalid.",
            ) from None

    def authenticate(self, authorization: str | None) -> tuple[User, AuthSession]:
        if not authorization or not authorization.startswith("Bearer "):
            raise AuthError(
                401,
                "ACCESS_TOKEN_INVALID",
                "A bearer access token is required.",
            )
        token = authorization.removeprefix("Bearer ").strip()
        payload = self._decode_access_token(token)
        with self._lock:
            session = self.sessions.get(payload["sid"])
            if session is None or session.revoked_at is not None:
                raise AuthError(
                    401,
                    "SESSION_REVOKED",
                    "The session has been revoked.",
                )
            if session.expires_at <= self._now():
                raise AuthError(
                    401,
                    "ACCESS_TOKEN_EXPIRED",
                    "The session has expired.",
                )
            user = next(
                (item for item in self.users.values() if item.id == session.user_id),
                None,
            )
            if user is None or user.id != payload["sub"]:
                raise AuthError(
                    401,
                    "ACCESS_TOKEN_INVALID",
                    "The token user is invalid.",
                )
            return user, session

    def refresh(self, raw_token: Any) -> dict[str, Any]:
        if not isinstance(raw_token, str) or not raw_token:
            raise AuthError(
                422,
                "VALIDATION_ERROR",
                "A refresh token is required.",
            )
        token_hash = self._digest(raw_token)
        with self._lock:
            record = self.refresh_tokens.get(token_hash)
            if record is None:
                raise AuthError(
                    401,
                    "REFRESH_TOKEN_INVALID",
                    "The refresh token is invalid.",
                )
            session = self.sessions.get(record.session_id)
            if session is None:
                raise AuthError(
                    401,
                    "REFRESH_TOKEN_INVALID",
                    "The refresh token is invalid.",
                )
            now = self._now()
            if record.revoked_at is not None:
                if record.replaced_by is not None:
                    self._revoke_session_locked(session, now)
                    raise AuthError(
                        401,
                        "REFRESH_TOKEN_REUSED",
                        "Refresh-token reuse was detected; session revoked.",
                    )
                raise AuthError(
                    401,
                    "SESSION_REVOKED",
                    "The session has been revoked.",
                )
            if session.revoked_at is not None:
                raise AuthError(
                    401,
                    "SESSION_REVOKED",
                    "The session has been revoked.",
                )
            if record.expires_at <= now or session.expires_at <= now:
                self._revoke_session_locked(session, now)
                raise AuthError(
                    401,
                    "REFRESH_TOKEN_EXPIRED",
                    "The refresh session has expired.",
                )
            user = next(
                (item for item in self.users.values() if item.id == session.user_id),
                None,
            )
            if user is None:
                raise AuthError(
                    401,
                    "REFRESH_TOKEN_INVALID",
                    "The refresh token is invalid.",
                )

            new_refresh_token = self._new_refresh_locked(session)
            new_hash = self._digest(new_refresh_token)
            record.revoked_at = now
            record.replaced_by = new_hash
            return self._token_response(user, session, new_refresh_token)

    def logout(self, authorization: str | None) -> None:
        _, session = self.authenticate(authorization)
        with self._lock:
            self._revoke_session_locked(session, self._now())

    def _revoke_session_locked(self, session: AuthSession, now: float) -> None:
        if session.revoked_at is None:
            session.revoked_at = now
        for token in self.refresh_tokens.values():
            if token.session_id == session.id and token.revoked_at is None:
                token.revoked_at = now


class MockAuthServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address: tuple[str, int], store: AuthStore) -> None:
        super().__init__(address, MockAuthHandler)
        self.store = store


class MockAuthHandler(BaseHTTPRequestHandler):
    server: MockAuthServer
    protocol_version = "HTTP/1.1"

    def do_OPTIONS(self) -> None:
        self._send_empty(204)

    def do_GET(self) -> None:
        if self._path() == "/api/auth/me":
            self._run(self._me)
        else:
            self._send_error(AuthError(404, "NOT_FOUND", "Endpoint not found."))

    def do_POST(self) -> None:
        routes = {
            "/api/auth/request-otp": self._request_otp,
            "/api/auth/verify-otp": self._verify_otp,
            "/api/auth/refresh": self._refresh,
            "/api/auth/logout": self._logout,
        }
        handler = routes.get(self._path())
        if handler is None:
            self._send_error(AuthError(404, "NOT_FOUND", "Endpoint not found."))
            return
        self._run(handler)

    def _path(self) -> str:
        return urlsplit(self.path).path.rstrip("/") or "/"

    def _run(self, handler: Callable[[], None]) -> None:
        try:
            handler()
        except AuthError as error:
            self._send_error(error)
        except Exception:
            traceback.print_exc()
            self._send_error(
                AuthError(500, "INTERNAL_ERROR", "Unexpected mock-server error.")
            )

    def _json_body(self) -> dict[str, Any]:
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            raise AuthError(400, "INVALID_REQUEST", "Invalid Content-Length.") from None
        if length > 16_384:
            raise AuthError(413, "REQUEST_TOO_LARGE", "Request body is too large.")
        raw_body = self.rfile.read(length) if length else b"{}"
        try:
            body = json.loads(raw_body)
        except (json.JSONDecodeError, UnicodeDecodeError):
            raise AuthError(
                422, "VALIDATION_ERROR", "Request body must be valid JSON."
            ) from None
        if not isinstance(body, dict):
            raise AuthError(
                422, "VALIDATION_ERROR", "Request body must be a JSON object."
            )
        return body

    def _request_otp(self) -> None:
        body = self._json_body()
        expires_at = self.server.store.request_otp(
            body.get("email"), body.get("intent"), self.client_address[0]
        )
        self._send_json(201, {"message": "Código enviado", "expires_at": expires_at})

    def _verify_otp(self) -> None:
        body = self._json_body()
        result = self.server.store.verify_otp(body.get("email"), body.get("code"))
        self._send_json(200, result)

    def _me(self) -> None:
        user, _ = self.server.store.authenticate(self.headers.get("Authorization"))
        self._send_json(200, {"user": {"id": user.id, "email": user.email}})

    def _refresh(self) -> None:
        body = self._json_body()
        self._send_json(200, self.server.store.refresh(body.get("refresh_token")))

    def _logout(self) -> None:
        self._json_body()
        self.server.store.logout(self.headers.get("Authorization"))
        self._send_empty(204)

    def _send_error(self, error: AuthError) -> None:
        detail: dict[str, Any] = {"code": error.code, "message": error.message}
        headers: dict[str, str] = {}
        if error.retry_after is not None:
            detail["retry_after"] = error.retry_after
            headers["Retry-After"] = str(error.retry_after)
        self._send_json(error.status, {"detail": detail}, headers)

    def _send_json(
        self,
        status: int,
        payload: dict[str, Any],
        headers: dict[str, str] | None = None,
    ) -> None:
        body = json.dumps(payload, separators=(",", ":")).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self._common_headers(headers)
        self.end_headers()
        self.wfile.write(body)

    def _send_empty(self, status: int) -> None:
        self.send_response(status)
        self.send_header("Content-Length", "0")
        self._common_headers()
        self.end_headers()

    def _common_headers(self, headers: dict[str, str] | None = None) -> None:
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header(
            "Access-Control-Allow-Headers", "Accept, Authorization, Content-Type"
        )
        self.send_header("Access-Control-Max-Age", "600")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        for name, value in (headers or {}).items():
            self.send_header(name, value)

    def log_message(self, format_string: str, *args: Any) -> None:
        print(f"{self.client_address[0]} - {format_string % args}", flush=True)


def main() -> None:
    parser = argparse.ArgumentParser(description="Local mock backend for Flutter OTP.")
    parser.add_argument("--host", default=DEFAULT_HOST, help="Bind address.")
    parser.add_argument("--port", default=DEFAULT_PORT, type=int, help="TCP port.")
    args = parser.parse_args()

    server = MockAuthServer((args.host, args.port), AuthStore())
    print(f"Mock OTP backend listening on http://{args.host}:{args.port}", flush=True)
    print(f"Preloaded users: {', '.join(MOCK_USER_EMAILS)}", flush=True)
    print("OTPs will appear below. Press Ctrl+C to stop.", flush=True)
    print("Development only: users, OTPs, and sessions are in memory.", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopping mock OTP backend...", flush=True)
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
