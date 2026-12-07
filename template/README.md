# {{PROJECT_NAME}}

App Flutter mínima con autenticación OTP por correo electrónico.

## Ejecutar

```bash
flutter pub get
flutter run
```

La configuración ya generada está en `.env`. Si cambias el backend, actualiza ese archivo; no modifiques URLs en el código Dart.

- `BASE_URL`: origen del backend, sin `/` final.
- `OTP_REQUEST_PATH` y `OTP_VERIFY_PATH`: rutas OTP obligatorias.
- `SIGNUP_ENABLED`: muestra el flujo de creación de cuenta cuando es `true`.
- `REFRESH_PATH`: habilita un intento de refresh ante 401 cuando no está vacía.
- `LOGOUT_PATH`: habilita logout remoto cuando no está vacía.
- `SESSION_VALIDATE_PATH`: habilita validación al arrancar cuando no está vacía.

El backend envía los correos. Esta app no contiene credenciales ni integración con Azure Communication Services.

## Pruebas

```bash
flutter test
```

La suite usa respuestas HTTP simuladas y storage en memoria para comprobar los flujos OTP, sesión, refresh, logout, cooldowns y errores sin contactar un backend real.
