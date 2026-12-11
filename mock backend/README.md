# Mock OTP Backend

A dependency-free Python backend for the Flutter OTP scaffold. It prints OTP codes in the terminal instead of sending email.

## Requirements

- Python 3.10 or newer.
- No `pip install`, virtual environment, database, Docker, or email credentials are needed.

## Launch

From the repository root:

```bash
python3 "mock backend/server.py"
```

The server starts at:

```text
http://127.0.0.1:48763
```

Port `48763` was checked against the computer's listening ports before being selected.

For an Android emulator or a physical phone, bind to all interfaces so the device can reach your computer:

```bash
python3 "mock backend/server.py" --host 0.0.0.0 --port 48763
```

Only use `0.0.0.0` on a trusted development network. Leave the terminal open while using the app. Stop the server with `Ctrl+C`.

## Get an OTP from the logs

Three users are preloaded every time the server starts:

- `alice@example.com`
- `bob@example.com`
- `charlie@example.com`

Use any of these emails with `intent: "login"`. There is no password; the OTP printed in the terminal is the only credential.

Trigger the request-OTP endpoint from Flutter, or test it manually with curl:

```bash
curl -i http://127.0.0.1:48763/api/auth/request-otp \
  -H 'Content-Type: application/json' \
  -d '{"email":"alice@example.com","intent":"login"}'
```

The server returns `201` and prints a block like this in its terminal:

```text
============================================================
OTP for alice@example.com (login): 123456
Expires at: 2026-01-01T12:05:00Z
============================================================
```

Use that six-digit code in the Flutter OTP screen. To verify manually, replace `123456` with the logged code:

```bash
curl -i http://127.0.0.1:48763/api/auth/verify-otp \
  -H 'Content-Type: application/json' \
  -d '{"email":"alice@example.com","code":"123456"}'
```

The response contains an access token, refresh token, expiration information, and user profile.

## Login and signup rules

The mock follows the scaffold's login/signup rules:

- For the three preloaded users, request with `intent: "login"`. In Flutter, select **Iniciar sesión**.
- For a new email, request with `intent: "signup"`. In Flutter, select **Crear cuenta**.
- Signup with an existing email returns `409 ACCOUNT_EXISTS`.
- Login with an unknown email returns `404 ACCOUNT_NOT_FOUND`.
- Restarting the server restores the three predefined users and erases any additional signed-up users. The predefined users can immediately log in again after every restart.

## Available endpoints

| Method | Path | Authentication | Purpose |
|---|---|---|---|
| `POST` | `/api/auth/request-otp` | Public | Generate and print a six-digit OTP. |
| `POST` | `/api/auth/verify-otp` | Public | Consume the OTP and return tokens/profile. |
| `GET` | `/api/auth/me` | Bearer access token | Validate the session and return the profile. |
| `POST` | `/api/auth/refresh` | Public, token in JSON | Rotate the access and refresh tokens. |
| `POST` | `/api/auth/logout` | Bearer access token | Revoke the current session. |
| `OPTIONS` | Any auth path | Public | CORS preflight for Flutter web. |

Access tokens expire after two days. Refresh tokens rotate on every refresh, and sessions have a 30-day absolute lifetime. OTPs expire after five minutes, allow five verification attempts, and have a 30-second request cooldown per IP/email.

## Run the tests

From the repository root:

```bash
python3 "mock backend/test_server.py"
```

The tests use a temporary random port and do not interfere with the running server on `48763`.

## Mock limitations

This server is for local development only:

- The three predefined users are restored on every restart; additionally signed-up users, challenges, sessions, and signing keys are stored in memory and reset on restart.
- No real email is sent; the OTP is intentionally printed to the terminal.
- It has no persistent database, production secret management, TLS, or production-grade rate limiting.
- Do not deploy it or reuse its local HTTP configuration in production.

See [FLUTTER_SETUP.md](FLUTTER_SETUP.md) to connect the Flutter app.
