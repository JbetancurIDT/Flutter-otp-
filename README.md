# flutter-otp-scaffold

Inicializador de aplicaciones Flutter con autenticación OTP por correo electrónico contra un backend propio. Genera una carpeta nueva e independiente, fuera de este repositorio, con una app Material mínima y persistencia segura de sesión.

La app **nunca envía correos ni se comunica con Azure Communication Services**. El backend es el único responsable del envío.

## Prerrequisitos

- Flutter SDK (incluye Dart SDK) en `PATH`.
- Git, solo si deseas inicializar el repositorio del proyecto generado.
- Un backend compatible con el contrato descrito abajo.

El CLI usa únicamente `dart:io` y `dart:convert`; no necesita `pub get` en este repositorio.

## Quickstart

```bash
git clone <URL_DEL_REPOSITORIO>
cd flutter-otp-scaffold
dart run tool/create.dart
```

Responde las preguntas y, al terminar:

```bash
cd <carpeta_generada>
flutter run
```

El CLI genera los archivos de plataforma con `flutter create` cuando Flutter está disponible, copia la plantilla, instala dependencias y crea el `.env`. Si Flutter no está en `PATH`, copia los archivos igualmente y muestra los pasos pendientes.

El proyecto generado no hereda `.git`, remotos ni referencias a este repositorio. Puedes elegir si el CLI ejecuta un `git init` nuevo en el destino.

## Preguntas del CLI

| Pregunta | Default o comportamiento |
|---|---|
| Nombre del proyecto | Obligatorio; `snake_case`. Define `name:` y la carpeta. |
| Carpeta destino | `../<nombre>`. Debe estar fuera del scaffold y vacía si ya existe. |
| Backend base URL | Obligatoria; debe empezar con `http://` o `https://`. |
| Ruta request OTP | `/api/auth/request-otp` |
| Ruta verify OTP | `/api/auth/verify-otp`; confirmar contra la documentación real. |
| Flujo habilitado | `login`; opcionalmente `login + signup`. |
| Ruta refresh token | Vacío = deshabilitado. Sugerencia: `/api/auth/refresh`. |
| Ruta logout | Vacío = logout solo local. Sugerencia: `/api/auth/logout`. |
| Ruta validación de sesión | Vacío = confiar en el token hasta un 401. Sugerencia: `/api/auth/me`. |

Las respuestas se escriben en `.env`. Ese archivo queda excluido por `.gitignore`; `.env.example` sí puede compartirse.

## Flujo de la app

1. Al arrancar, `AuthGate` lee el access token desde `flutter_secure_storage`.
2. Sin token muestra el login. Con token y ruta `/me`, valida la sesión en el backend. Sin ruta `/me`, entra directamente.
3. El login envía correo e `intent` (`login` o `signup`). Un 201 abre la pantalla OTP y conserva `expires_at`.
4. La pantalla OTP verifica seis dígitos, guarda access/refresh tokens y entra a Home.
5. Un `expires_at` sin `Z` ni offset se interpreta como UTC, nunca como hora local.
6. Reenviar aplica el mayor valor recibido entre `retry_after` del body y `Retry-After` del header en respuestas 429/503. Tras cada envío exitoso aplica un mínimo de 30 segundos.
7. Home muestra `Hello World`, el correo y el logout. El storage local se limpia aunque falle el logout remoto.
8. Cualquier 401 limpia la sesión y vuelve al login. Si hay ruta de refresh y refresh token, se intenta una única renovación antes de cerrar sesión.

## Contrato del backend

### Ya existe: request OTP

`POST /api/auth/request-otp` — público, sin `Authorization`.

Request:

```json
{
  "email": "persona@example.com",
  "intent": "login"
}
```

`intent` es obligatorio y admite `login` o `signup`.

Respuesta 201:

```json
{
  "message": "Código enviado",
  "expires_at": "2026-01-01T12:05:00Z"
}
```

El código tiene seis dígitos y expira en cinco minutos. Nunca se incluye en la respuesta. Un 201 significa que el proveedor aceptó el envío, no que el correo haya llegado. Si `expires_at` no trae zona horaria, representa UTC.

Límites actuales:

- 5 solicitudes por minuto por IP, con bloqueo de 5 minutos.
- 30 solicitudes por hora por IP.
- 1 envío cada 30 segundos por IP + correo.
- 10 envíos por hora por correo.

### Errores controlados

La app usa `detail.code` para decidir mensajes y navegación; nunca compara el texto de `message`.

| HTTP | `detail.code` | Comportamiento |
|---|---|---|
| 400 | `INTENT_REQUIRED` | Error de integración: log y mensaje genérico. La app siempre envía `intent`. |
| 403 | `ACCOUNT_DISABLED` | Informa que la cuenta está desactivada; no reintenta automáticamente. |
| 404 | `ACCOUNT_NOT_FOUND` | Informa que no existe la cuenta; si signup está habilitado, ofrece crearla. |
| 409 | `ACCOUNT_EXISTS` | Informa que ya existe y ofrece iniciar sesión. |
| 429 | `RATE_LIMITED` | Bloquea reenvío según `retry_after`/`Retry-After`. |
| 502 | `EMAIL_DELIVERY_FAILED` | Informa el fallo de correo y permite reintentar. |
| 503 | `EMAIL_BUSY` | Bloquea reenvío según `retry_after`/`Retry-After`. |
| 422 | Sin código; `detail` es lista FastAPI | Error de validación. El cliente valida email y código antes de enviar. |

Ejemplo de error con cooldown:

```json
{
  "detail": {
    "code": "RATE_LIMITED",
    "message": "...",
    "retry_after": 300
  }
}
```

También se acepta `retry_after` en la raíz del body y el header `Retry-After` en segundos.

### Requerimientos nuevos por implementar o confirmar

| Endpoint | Request | Respuesta esperada | Notas |
|---|---|---|---|
| `POST /api/auth/verify-otp` | `{email, code}` | `{access_token, refresh_token?, user?}` | **Asunción: confirmar contra la documentación real.** |
| `GET /api/auth/me` | Bearer | 200 con perfil / 401 | Validación opcional al arrancar. |
| `POST /api/auth/refresh` | `{refresh_token}` | `{access_token, refresh_token?}` | Solo si el backend emite refresh tokens. |
| `POST /api/auth/logout` | Bearer | 200/204 | Invalidación remota; el logout local siempre ocurre. |

Se recomienda mantener `detail.code` + `message` y `retry_after` en 429/503. El access token debería ser long-lived si se busca una sesión persistente: la app no calcula su expiración y el 401 del backend es la fuente de verdad.

## Pruebas automatizadas

Ejecuta la matriz rápida del CLI, sin dependencias de pub:

```bash
dart run tool/test_create.dart
```

Cubre validación, reintentos de entrada, defaults, destinos inválidos, symlinks, ausencia de Flutter, sustitución de placeholders y códigos de salida ante fallos de Flutter/Git.

Ejecuta la verificación completa con Flutter instalado:

```bash
dart run tool/test_all.dart
```

Este comando analiza el CLI, ejecuta la matriz anterior, genera una app real fuera del repositorio y valida lo siguiente en esa app:

- `flutter analyze`, `flutter test`, formato y `flutter build web`.
- Login, verificación OTP, Home, reinicio de sesión y logout local/remoto.
- Refresh único ante 401, pérdida de sesión y recuperación tras errores de red.
- Cooldowns de body/header, reintento 502 y piso de 30 segundos tras éxito.
- Validación local, recuperación login/signup, errores estructurados y fechas UTC.
- `.env` ignorado, ausencia de remotos, placeholders y referencias al scaffold.

Los proyectos generados incluyen estas pruebas en `test/` y pueden ejecutarlas con `flutter test`. `flutter_test` es una dependencia de desarrollo del SDK; las dependencias runtime siguen siendo solo las tres indicadas.

## Estructura

```text
.
├── README.md
├── tool/
│   ├── create.dart
│   ├── test_create.dart
│   └── test_all.dart
└── template/
    ├── pubspec.yaml
    ├── .env.example
    ├── .gitignore
    ├── analysis_options.yaml
    ├── test/
    └── lib/
        ├── config/
        ├── models/
        ├── screens/
        ├── services/
        ├── utils/
        └── main.dart
```

La plantilla usa `StatefulWidget`, `flutter_dotenv`, `flutter_secure_storage` y `http`; no incorpora Riverpod, BLoC ni una arquitectura externa.
