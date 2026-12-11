# Initialize a Flutter App Connected to the Mock Backend

This guide walks through generating a **new app with this repository's Flutter initializer** and entering the correct backend URLs.

The examples assume:

- Mock backend port: `48763`.
- Flutter project name: `my_otp_app`.
- Flutter target: Chrome, desktop, or an iOS simulator on the same computer.

If you use an Android emulator or a physical phone, only the **Backend base URL** changes; see step 3.

## Test users available immediately

The backend preloads these users every time it starts:

| Test user | Flutter option to select |
|---|---|
| `alice@example.com` | **Iniciar sesión** |
| `bob@example.com` | **Iniciar sesión** |
| `charlie@example.com` | **Iniciar sesión** |

There is no password. After requesting a code, get the OTP from the backend terminal. For the quickest first test, use `alice@example.com`.

You can also select **Crear cuenta** with a different, previously unused email to test signup.

## 1. Start the mock backend

Open a terminal in this repository's root folder.

For Chrome, desktop, or an iOS simulator on this computer, run:

```bash
python3 "mock backend/server.py"
```

You should see:

```text
Mock OTP backend listening on http://127.0.0.1:48763
Preloaded users: alice@example.com, bob@example.com, charlie@example.com
OTPs will appear below. Press Ctrl+C to stop.
```

For an Android emulator or physical phone, run this instead:

```bash
python3 "mock backend/server.py" --host 0.0.0.0 --port 48763
```

Leave this terminal open. The backend will print the OTP codes here.

## 2. Open a second terminal for Flutter

Keep the backend running. In a second terminal, go to this repository's root folder:

```bash
cd "/path/to/flutter-otp"
```

Replace `/path/to/flutter-otp` with the actual repository path. Then check that Flutter and Dart are available:

```bash
flutter --version
dart --version
```

## 3. Choose the Backend base URL

Select the row matching where the Flutter app will run:

| Flutter target | Value to enter at **Backend base URL** |
|---|---|
| Chrome/web on this computer | `http://127.0.0.1:48763` |
| macOS, Windows, or Linux desktop on this computer | `http://127.0.0.1:48763` |
| iOS simulator on this computer | `http://127.0.0.1:48763` |
| Android emulator on this computer | `http://10.0.2.2:48763` |
| Physical Android or iOS phone | `http://YOUR_COMPUTER_LAN_IP:48763` |

Important:

- Enter only the base URL at this prompt. Do not add `/api`, `/api/auth`, or a trailing `/`.
- Android emulator: use `http://10.0.2.2:48763`, **not** `127.0.0.1`. `10.0.2.2` lets the emulator reach your computer.
- Physical phone: replace `YOUR_COMPUTER_LAN_IP` with your computer's actual local IP address.

On macOS, you can usually find the LAN IP with:

```bash
ipconfig getifaddr en0
```

For example, if that command returns `192.168.1.25`, enter:

```text
http://192.168.1.25:48763
```

The phone and computer must be on the same network.

## 4. Run the Flutter initializer

From the repository root, run:

```bash
dart run tool/create.dart
```

Answer each prompt in the following order.

| Step | Initializer prompt | What to enter |
|---|---|---|
| 1 | `Nombre del proyecto (snake_case)` | `my_otp_app` |
| 2 | `Carpeta destino [../my_otp_app]` | Press Enter to use the default |
| 3 | `Backend base URL` | The base URL selected in step 3 |
| 4 | `Ruta request OTP [/api/auth/request-otp]` | Press Enter to use `/api/auth/request-otp` |
| 5 | `Ruta verify OTP [/api/auth/verify-otp]` | Press Enter to use `/api/auth/verify-otp` |
| 6 | `Flujo habilitado: 1) login  2) login + signup [1]` | Enter `2` |
| 7 | `Ruta refresh token ...` | `/api/auth/refresh` |
| 8 | `Ruta logout ...` | `/api/auth/logout` |
| 9 | `Ruta validación de sesión /me ...` | `/api/auth/me` |
| 10 | `¿Inicializar repositorio Git limpio? [s]` | Press Enter for yes, or enter `n` |

Use `2` for login + signup so you can log in with the predefined users and also test signup with a new email. If you only want to test the predefined users, you can enter `1` for login instead.

### Exact example for Chrome, desktop, or iOS simulator

The terminal interaction should use these values:

```text
Nombre del proyecto (snake_case): my_otp_app
Carpeta destino [../my_otp_app]:        press Enter
Backend base URL: http://127.0.0.1:48763
Ruta request OTP [/api/auth/request-otp]:        press Enter
Ruta verify OTP [/api/auth/verify-otp]:          press Enter
Flujo habilitado: 1) login  2) login + signup [1]: 2
Ruta refresh token ...: /api/auth/refresh
Ruta logout ...: /api/auth/logout
Ruta validación de sesión /me ...: /api/auth/me
¿Inicializar repositorio Git limpio? [s]:        press Enter
```

The lines saying `press Enter` are explanations; do not type the words `press Enter`.

### Exact values for an Android emulator

Use the same answers, except enter this at step 3:

```text
Backend base URL: http://10.0.2.2:48763
```

All route answers remain unchanged.

## 5. Confirm the generated configuration

The initializer creates the app outside this repository. With the default answers, its location is:

```text
../my_otp_app
```

Open `../my_otp_app/.env`. For Chrome, desktop, or an iOS simulator, it should contain:

```dotenv
BASE_URL=http://127.0.0.1:48763
OTP_REQUEST_PATH=/api/auth/request-otp
OTP_VERIFY_PATH=/api/auth/verify-otp
SIGNUP_ENABLED=true
REFRESH_PATH=/api/auth/refresh
LOGOUT_PATH=/api/auth/logout
SESSION_VALIDATE_PATH=/api/auth/me
```

For an Android emulator, the only difference should be:

```dotenv
BASE_URL=http://10.0.2.2:48763
```

With the same-machine base URL, Flutter and the mock backend will use these complete endpoints:

| Purpose | Method and complete URL |
|---|---|
| Request OTP | `POST http://127.0.0.1:48763/api/auth/request-otp` |
| Verify OTP | `POST http://127.0.0.1:48763/api/auth/verify-otp` |
| Refresh session | `POST http://127.0.0.1:48763/api/auth/refresh` |
| Logout | `POST http://127.0.0.1:48763/api/auth/logout` |
| Validate session/profile | `GET http://127.0.0.1:48763/api/auth/me` |

Do not put these complete endpoint URLs into `BASE_URL`. The initializer combines `BASE_URL` with each route automatically.

## 6. Allow local HTTP on Android

If you will run only Chrome or an iOS simulator, skip this step.

Android can block plain HTTP connections. In the generated app, open:

```text
android/app/src/main/AndroidManifest.xml
```

Add `android:usesCleartextTraffic="true"` to the existing `<application>` element:

```xml
<application
    android:label="my_otp_app"
    android:name="${applicationName}"
    android:icon="@mipmap/ic_launcher"
    android:usesCleartextTraffic="true">
    <!-- Keep the existing activity and metadata entries unchanged. -->
</application>
```

This is a shortened example. Do not delete the existing contents of the manifest. Use this setting only for local development and remove it before production.

## 7. Launch the generated Flutter app

In the second terminal, enter the generated project and run it:

```bash
cd ../my_otp_app
flutter pub get
flutter run
```

If Flutter asks you to choose a device, select Chrome for the simplest first test. You can also select a running emulator or simulator.

## 8. Log in with a predefined user and get the OTP

1. In the Flutter app, select **Iniciar sesión**.
2. Enter one of the predefined emails:
   - `alice@example.com`
   - `bob@example.com`
   - `charlie@example.com`
3. For the simplest test, use `alice@example.com`.
4. Tap **Enviar código**.
5. Look at the terminal running the mock backend.
6. Find a log block similar to:

   ```text
   ============================================================
   OTP for alice@example.com (login): 123456
   Expires at: 2026-01-01T12:05:00Z
   ============================================================
   ```

7. Enter the actual six-digit code from your backend terminal into Flutter. The code above is only an example.
8. Tap **Verificar e ingresar**.
9. The app should open Home and show `Hello World` and `alice@example.com`.

To test another account, log out and repeat with `bob@example.com` or `charlie@example.com`. These three accounts remain available after every backend restart.

To test signup instead, select **Crear cuenta** and enter a new email that is not in the predefined list. A newly signed-up user exists only until the backend restarts.

## If you already generated the app

You do not need to run the initializer again. Edit the generated app's `.env` with the values from step 5, fully stop `flutter run`, and start it again. A hot reload does not reliably reload `.env` values.

## Troubleshooting

- **`ACCOUNT_NOT_FOUND`:** use `alice@example.com`, `bob@example.com`, or `charlie@example.com` with **Iniciar sesión**, or select **Crear cuenta** for a new email.
- **`ACCOUNT_EXISTS`:** the address is already registered. Select **Iniciar sesión**; all three predefined emails always return this if used for signup.
- **No OTP appears in the backend terminal:** check `BASE_URL` and confirm the request path is `/api/auth/request-otp`.
- **Android emulator cannot connect:** start the backend with `--host 0.0.0.0` and use `http://10.0.2.2:48763` as `BASE_URL`.
- **Physical phone cannot connect:** use the computer's LAN IP, start the backend with `--host 0.0.0.0`, use the same network on both devices, and allow Python through the computer's firewall.
- **Android cleartext HTTP error:** complete step 6.
- **OTP resend is disabled:** wait 30 seconds; both Flutter and the backend enforce this cooldown.
- **Backend restart invalidates old sessions:** expected behavior. The three predefined users remain available, while accounts created through signup and all existing sessions are erased.
