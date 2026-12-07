import 'package:flutter/foundation.dart';

import '../services/api_client.dart';

String authErrorMessage(ApiException error, {required bool signupEnabled}) {
  switch (error.code) {
    case 'INTENT_REQUIRED':
      debugPrint(
        'Error de integración: el backend recibió un intent inválido.',
      );
      return 'No se pudo completar la solicitud. Inténtalo de nuevo.';
    case 'ACCOUNT_DISABLED':
      return 'Esta cuenta está desactivada.';
    case 'ACCOUNT_NOT_FOUND':
      return signupEnabled
          ? 'No existe una cuenta con ese correo. Puedes crear una cuenta.'
          : 'No existe una cuenta con ese correo.';
    case 'ACCOUNT_EXISTS':
      return 'Ya tienes una cuenta. Inicia sesión.';
    case 'RATE_LIMITED':
      return 'Demasiados intentos. Espera antes de reenviar el código.';
    case 'EMAIL_DELIVERY_FAILED':
      return 'No pudimos enviar el correo. Puedes intentarlo de nuevo.';
    case 'EMAIL_BUSY':
      return 'El servicio de correo está ocupado. Espera antes de reenviar.';
  }
  if (error.statusCode == 401) {
    return 'Tu sesión finalizó. Inicia sesión de nuevo.';
  }
  if (error.statusCode == 422) {
    return 'Revisa los datos ingresados e inténtalo de nuevo.';
  }
  return 'No se pudo completar la solicitud. Inténtalo de nuevo.';
}
