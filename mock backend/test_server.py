from __future__ import annotations

import base64
import json
import threading
import unittest
from datetime import datetime, timezone
from http.client import HTTPResponse
from typing import Any
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from server import (
    ACCESS_TOKEN_TTL_SECONDS,
    MAX_OTP_ATTEMPTS,
    RESEND_COOLDOWN_SECONDS,
    AuthStore,
    MockAuthServer,
)


class MockBackendTests(unittest.TestCase):
    def setUp(self) -> None:
        initial_time = datetime(2026, 1, 1, tzinfo=timezone.utc).timestamp()
        self.current_time = initial_time
        self.store = AuthStore(now=lambda: self.current_time, otp_factory=lambda: "123456")
        self.server = MockAuthServer(("127.0.0.1", 0), self.store)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        host, port = self.server.server_address
        self.base_url = f"http://{host}:{port}"

    def tearDown(self) -> None:
        self.server.shutdown()
        self.thread.join(timeout=5)
        self.server.server_close()

    def request(
        self,
        method: str,
        path: str,
        body: dict[str, Any] | None = None,
        token: str | None = None,
    ) -> tuple[int, Any, Any]:
        headers = {"Accept": "application/json"}
        data = None
        if method == "POST":
            data = json.dumps(body or {}).encode()
            headers["Content-Type"] = "application/json"
        if token is not None:
            headers["Authorization"] = f"Bearer {token}"
        request = Request(
            f"{self.base_url}{path}", data=data, headers=headers, method=method
        )
        try:
            response: HTTPResponse
            with urlopen(request, timeout=5) as response:
                raw_body = response.read()
                return self._response_parts(response.status, response.headers, raw_body)
        except HTTPError as error:
            return self._response_parts(error.code, error.headers, error.read())

    @staticmethod
    def _response_parts(status: int, headers: Any, raw_body: bytes) -> tuple[int, Any, Any]:
        payload = json.loads(raw_body) if raw_body else None
        return status, payload, headers

    def signup(self, email: str = "person@example.com") -> dict[str, Any]:
        status, _, _ = self.request(
            "POST",
            "/api/auth/request-otp",
            {"email": email, "intent": "signup"},
        )
        self.assertEqual(status, 201)
        status, tokens, _ = self.request(
            "POST",
            "/api/auth/verify-otp",
            {"email": email, "code": "123456"},
        )
        self.assertEqual(status, 200)
        return tokens

    @staticmethod
    def jwt_payload(token: str) -> dict[str, Any]:
        encoded = token.split(".")[1]
        return json.loads(base64.urlsafe_b64decode(encoded + "=" * (-len(encoded) % 4)))

    def test_preloaded_users_can_login_immediately(self) -> None:
        status, _, _ = self.request(
            "POST",
            "/api/auth/request-otp",
            {"email": "alice@example.com", "intent": "login"},
        )
        self.assertEqual(status, 201)
        status, tokens, _ = self.request(
            "POST",
            "/api/auth/verify-otp",
            {"email": "alice@example.com", "code": "123456"},
        )
        self.assertEqual(status, 200)
        self.assertEqual(tokens["user"]["email"], "alice@example.com")

        status, error, _ = self.request(
            "POST",
            "/api/auth/request-otp",
            {"email": "bob@example.com", "intent": "signup"},
        )
        self.assertEqual(status, 409)
        self.assertEqual(error["detail"]["code"], "ACCOUNT_EXISTS")

    def test_flutter_signup_expired_access_refresh_and_retry(self) -> None:
        status, response, _ = self.request(
            "POST",
            "/api/auth/request-otp",
            {"email": "Person@Example.com", "intent": "signup"},
        )
        self.assertEqual(status, 201)
        self.assertTrue(response["expires_at"].endswith("Z"))

        status, error, _ = self.request(
            "POST",
            "/api/auth/verify-otp",
            {"email": "person@example.com", "code": "000000"},
        )
        self.assertEqual(status, 400)
        self.assertEqual(error["detail"]["code"], "OTP_INVALID")

        status, tokens, _ = self.request(
            "POST",
            "/api/auth/verify-otp",
            {"email": "person@example.com", "code": "123456"},
        )
        self.assertEqual(status, 200)
        self.assertEqual(tokens["expires_in"], ACCESS_TOKEN_TTL_SECONDS)
        self.assertEqual(tokens["user"]["email"], "person@example.com")
        payload = self.jwt_payload(tokens["access_token"])
        self.assertEqual(payload["exp"] - payload["iat"], ACCESS_TOKEN_TTL_SECONDS)

        status, profile, _ = self.request(
            "GET", "/api/auth/me", token=tokens["access_token"]
        )
        self.assertEqual(status, 200)
        self.assertEqual(profile["user"]["email"], "person@example.com")

        self.current_time += ACCESS_TOKEN_TTL_SECONDS + 1
        status, error, _ = self.request(
            "GET", "/api/auth/me", token=tokens["access_token"]
        )
        self.assertEqual(status, 401)
        self.assertEqual(error["detail"]["code"], "ACCESS_TOKEN_EXPIRED")

        status, rotated, _ = self.request(
            "POST", "/api/auth/refresh", {"refresh_token": tokens["refresh_token"]}
        )
        self.assertEqual(status, 200)
        self.assertNotEqual(rotated["access_token"], tokens["access_token"])
        self.assertNotEqual(rotated["refresh_token"], tokens["refresh_token"])
        original_expiry = self.store.sessions[payload["sid"]].expires_at
        self.assertEqual(self.store.sessions[payload["sid"]].expires_at, original_expiry)

        status, profile, _ = self.request(
            "GET", "/api/auth/me", token=rotated["access_token"]
        )
        self.assertEqual(status, 200)
        self.assertEqual(profile["user"]["id"], payload["sub"])

    def test_refresh_rotation_reuse_revokes_session(self) -> None:
        tokens = self.signup()
        status, rotated, _ = self.request(
            "POST", "/api/auth/refresh", {"refresh_token": tokens["refresh_token"]}
        )
        self.assertEqual(status, 200)

        status, error, _ = self.request(
            "POST", "/api/auth/refresh", {"refresh_token": tokens["refresh_token"]}
        )
        self.assertEqual(status, 401)
        self.assertEqual(error["detail"]["code"], "REFRESH_TOKEN_REUSED")

        status, _, _ = self.request(
            "POST", "/api/auth/refresh", {"refresh_token": rotated["refresh_token"]}
        )
        self.assertEqual(status, 401)
        status, _, _ = self.request(
            "GET", "/api/auth/me", token=rotated["access_token"]
        )
        self.assertEqual(status, 401)

    def test_logout_revokes_only_current_session(self) -> None:
        first = self.signup()
        self.current_time += RESEND_COOLDOWN_SECONDS + 1
        status, _, _ = self.request(
            "POST",
            "/api/auth/request-otp",
            {"email": "person@example.com", "intent": "login"},
        )
        self.assertEqual(status, 201)
        status, second, _ = self.request(
            "POST",
            "/api/auth/verify-otp",
            {"email": "person@example.com", "code": "123456"},
        )
        self.assertEqual(status, 200)

        status, _, _ = self.request(
            "POST", "/api/auth/logout", {}, token=first["access_token"]
        )
        self.assertEqual(status, 204)
        status, _, _ = self.request(
            "GET", "/api/auth/me", token=first["access_token"]
        )
        self.assertEqual(status, 401)
        status, _, _ = self.request(
            "POST", "/api/auth/refresh", {"refresh_token": first["refresh_token"]}
        )
        self.assertEqual(status, 401)
        status, _, _ = self.request(
            "GET", "/api/auth/me", token=second["access_token"]
        )
        self.assertEqual(status, 200)

    def test_account_errors_cooldown_and_resend_replaces_code(self) -> None:
        status, error, _ = self.request(
            "POST",
            "/api/auth/request-otp",
            {"email": "person@example.com", "intent": "login"},
        )
        self.assertEqual(status, 404)
        self.assertEqual(error["detail"]["code"], "ACCOUNT_NOT_FOUND")

        codes = iter(["123456", "654321"])
        self.store._otp_factory = lambda: next(codes)
        status, _, _ = self.request(
            "POST",
            "/api/auth/request-otp",
            {"email": "person@example.com", "intent": "signup"},
        )
        self.assertEqual(status, 201)
        status, error, headers = self.request(
            "POST",
            "/api/auth/request-otp",
            {"email": "person@example.com", "intent": "signup"},
        )
        self.assertEqual(status, 429)
        self.assertEqual(error["detail"]["code"], "RATE_LIMITED")
        self.assertEqual(headers["Retry-After"], "30")

        self.current_time += RESEND_COOLDOWN_SECONDS
        status, _, _ = self.request(
            "POST",
            "/api/auth/request-otp",
            {"email": "person@example.com", "intent": "signup"},
        )
        self.assertEqual(status, 201)
        status, _, _ = self.request(
            "POST",
            "/api/auth/verify-otp",
            {"email": "person@example.com", "code": "123456"},
        )
        self.assertEqual(status, 400)
        status, _, _ = self.request(
            "POST",
            "/api/auth/verify-otp",
            {"email": "person@example.com", "code": "654321"},
        )
        self.assertEqual(status, 200)

        status, error, _ = self.request(
            "POST",
            "/api/auth/request-otp",
            {"email": "person@example.com", "intent": "signup"},
        )
        self.assertEqual(status, 409)
        self.assertEqual(error["detail"]["code"], "ACCOUNT_EXISTS")

    def test_expired_otp_attempt_limit_and_validation(self) -> None:
        self.request(
            "POST",
            "/api/auth/request-otp",
            {"email": "person@example.com", "intent": "signup"},
        )
        self.current_time += 301
        status, error, _ = self.request(
            "POST",
            "/api/auth/verify-otp",
            {"email": "person@example.com", "code": "123456"},
        )
        self.assertEqual(status, 410)
        self.assertEqual(error["detail"]["code"], "OTP_EXPIRED")

        status, _, _ = self.request(
            "POST",
            "/api/auth/request-otp",
            {"email": "other@example.com", "intent": "signup"},
        )
        self.assertEqual(status, 201)
        for attempt in range(1, MAX_OTP_ATTEMPTS + 1):
            status, error, _ = self.request(
                "POST",
                "/api/auth/verify-otp",
                {"email": "other@example.com", "code": "000000"},
            )
            self.assertEqual(status, 429 if attempt == MAX_OTP_ATTEMPTS else 400)
        status, error, _ = self.request(
            "POST",
            "/api/auth/verify-otp",
            {"email": "other@example.com", "code": "123456"},
        )
        self.assertEqual(status, 429)
        self.assertEqual(error["detail"]["code"], "OTP_ATTEMPTS_EXCEEDED")

        status, _, _ = self.request(
            "POST", "/api/auth/request-otp", {"email": "invalid", "intent": "signup"}
        )
        self.assertEqual(status, 422)
        status, error, _ = self.request(
            "POST", "/api/auth/request-otp", {"email": "valid@example.com"}
        )
        self.assertEqual(status, 400)
        self.assertEqual(error["detail"]["code"], "INTENT_REQUIRED")

    def test_cors_preflight(self) -> None:
        status, _, headers = self.request("OPTIONS", "/api/auth/request-otp")
        self.assertEqual(status, 204)
        self.assertEqual(headers["Access-Control-Allow-Origin"], "*")
        self.assertIn("Authorization", headers["Access-Control-Allow-Headers"])


if __name__ == "__main__":
    unittest.main()
