import 'dart:convert';
import 'dart:io';

void main() {
  try {
    final repoRoot = File.fromUri(Platform.script).parent.parent;
    final template = Directory(
      '${repoRoot.path}${Platform.pathSeparator}template',
    );
    if (!template.existsSync()) {
      throw StateError('No se encontró template/ junto al CLI.');
    }

    stdout.writeln('Inicializador Flutter + OTP por email');
    stdout.writeln('El proyecto se creará fuera de este repositorio.\n');

    final projectName = _ask(
      'Nombre del proyecto (snake_case)',
      validator: (value) =>
          RegExp(r'^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$').hasMatch(value)
              ? null
              : 'Usa snake_case: minúsculas, números y guiones bajos.',
    );
    final destinationInput = _ask(
      'Carpeta destino',
      defaultValue: '../$projectName',
      validator: (value) => _destinationError(value, repoRoot),
    );
    final destination = Directory(_normalizedAbsolute(destinationInput));
    final baseUrl = _ask(
      'Backend base URL',
      validator: (value) {
        final uri = Uri.tryParse(value);
        final validScheme =
            value.startsWith('http://') || value.startsWith('https://');
        return validScheme && uri != null && uri.hasAuthority
            ? null
            : 'Debe ser una URL válida que empiece por http:// o https://.';
      },
    ).replaceFirst(RegExp(r'/+$'), '');
    final requestPath = _ask(
      'Ruta request OTP',
      defaultValue: '/api/auth/request-otp',
      validator: _requiredPathError,
    );
    final verifyPath = _ask(
      'Ruta verify OTP',
      defaultValue: '/api/auth/verify-otp',
      validator: _requiredPathError,
    );
    final flow = _ask(
      'Flujo habilitado: 1) login  2) login + signup',
      defaultValue: '1',
      validator: (value) =>
          value == '1' || value == '2' ? null : 'Elige 1 o 2.',
    );
    final refreshPath = _ask(
      'Ruta refresh token (sugerida /api/auth/refresh; vacío = no aplica)',
      allowEmpty: true,
      validator: _optionalPathError,
    );
    final logoutPath = _ask(
      'Ruta logout (sugerida /api/auth/logout; vacío = solo local)',
      allowEmpty: true,
      validator: _optionalPathError,
    );
    final sessionPath = _ask(
      'Ruta validación de sesión /me '
      '(sugerida /api/auth/me; vacío = confiar en el token)',
      allowEmpty: true,
      validator: _optionalPathError,
    );

    destination.createSync(recursive: true);
    final flutterAvailable = _commandAvailable('flutter');
    if (flutterAvailable) {
      stdout.writeln('\nGenerando archivos de plataforma con Flutter...');
      final create = Process.runSync(
        'flutter',
        <String>[
          'create',
          '--project-name',
          projectName,
          '--org',
          'com.example',
          '--empty',
          '.',
        ],
        workingDirectory: destination.path,
        runInShell: Platform.isWindows,
      );
      stdout.write(create.stdout);
      stderr.write(create.stderr);
      if (create.exitCode != 0) {
        exitCode = 1;
        stderr.writeln(
          'Flutter create falló; se copiará la plantilla igualmente.',
        );
      }
    } else {
      stdout.writeln(
        '\nAviso: flutter no está en PATH. Se copiará la plantilla sin '
        'generar plataformas ni ejecutar pub get.',
      );
    }

    _copyTemplate(template, destination, <String, String>{
      '{{PROJECT_NAME}}': projectName,
      '{{BACKEND_BASE_URL}}': baseUrl,
      '{{OTP_REQUEST_PATH}}': requestPath,
      '{{OTP_VERIFY_PATH}}': verifyPath,
      '{{SIGNUP_ENABLED}}': (flow == '2').toString(),
      '{{REFRESH_PATH}}': refreshPath,
      '{{LOGOUT_PATH}}': logoutPath,
      '{{SESSION_VALIDATE_PATH}}': sessionPath,
    });

    final generatedTest = File(
      '${destination.path}${Platform.pathSeparator}test'
      '${Platform.pathSeparator}widget_test.dart',
    );
    if (generatedTest.existsSync()) {
      generatedTest.deleteSync();
    }

    final environmentExample = File(
      '${destination.path}${Platform.pathSeparator}.env.example',
    );
    environmentExample.copySync(
      '${destination.path}${Platform.pathSeparator}.env',
    );

    if (flutterAvailable) {
      stdout.writeln('\nInstalando dependencias...');
      final pubGet = Process.runSync(
        'flutter',
        <String>['pub', 'get'],
        workingDirectory: destination.path,
        runInShell: Platform.isWindows,
      );
      stdout.write(pubGet.stdout);
      stderr.write(pubGet.stderr);
      if (pubGet.exitCode != 0) {
        exitCode = 1;
        stderr.writeln(
          'flutter pub get falló; ejecútalo de nuevo en el destino.',
        );
      }
    }

    if (_askYesNo(
      '¿Inicializar un repositorio Git limpio?',
      defaultValue: true,
    )) {
      if (_commandAvailable('git')) {
        final gitInit = Process.runSync(
          'git',
          <String>['init'],
          workingDirectory: destination.path,
          runInShell: Platform.isWindows,
        );
        if (gitInit.exitCode == 0) {
          stdout.writeln('Repositorio Git inicializado sin remotos.');
        } else {
          exitCode = 1;
          stderr.writeln('git init falló: ${gitInit.stderr}');
        }
      } else {
        stderr.writeln('git no está en PATH; se omite git init.');
      }
    }

    stdout.writeln('''

Proyecto creado en: ${destination.path}

Siguientes pasos:
  cd "${destination.path}"
  flutter run

Configuración del backend: ${destination.path}${Platform.pathSeparator}.env
''');
    if (!flutterAvailable) {
      stdout.writeln(
        'Con Flutter instalado, ejecuta primero "flutter create ." y después '
        '"flutter pub get" en el destino.',
      );
    }
  } on FormatException catch (error) {
    stderr.writeln('Error: ${error.message}');
    exitCode = 1;
  } catch (error) {
    stderr.writeln('Error: $error');
    exitCode = 1;
  }
}

String _ask(
  String prompt, {
  String defaultValue = '',
  bool allowEmpty = false,
  String? Function(String value)? validator,
}) {
  while (true) {
    final suffix = defaultValue.isEmpty ? '' : ' [$defaultValue]';
    stdout.write('$prompt$suffix: ');
    final input = stdin.readLineSync();
    if (input == null) {
      throw const FormatException(
        'La entrada interactiva terminó antes de tiempo.',
      );
    }
    final value = input.trim().isEmpty ? defaultValue : input.trim();
    if (value.isEmpty && !allowEmpty) {
      stdout.writeln('Este valor es obligatorio.');
      continue;
    }
    final error = validator?.call(value);
    if (error != null) {
      stdout.writeln(error);
      continue;
    }
    return value;
  }
}

bool _askYesNo(String prompt, {required bool defaultValue}) {
  while (true) {
    final answer = _ask(
      '$prompt [s/n]',
      defaultValue: defaultValue ? 's' : 'n',
    ).toLowerCase();
    if (answer == 's' || answer == 'si' || answer == 'sí' || answer == 'y') {
      return true;
    }
    if (answer == 'n' || answer == 'no') {
      return false;
    }
    stdout.writeln('Responde s o n.');
  }
}

String? _requiredPathError(String value) {
  return value.startsWith('/') ? null : 'La ruta debe empezar por /.';
}

String? _optionalPathError(String value) {
  return value.isEmpty || value.startsWith('/')
      ? null
      : 'La ruta debe empezar por / o quedar vacía.';
}

String? _destinationError(String value, Directory repoRoot) {
  if (value.isEmpty) {
    return 'La carpeta destino es obligatoria.';
  }
  final destination = _normalizedAbsolute(value);
  final root = repoRoot.resolveSymbolicLinksSync();
  final rootPrefix = root.endsWith(Platform.pathSeparator)
      ? root
      : '$root${Platform.pathSeparator}';
  if (destination == root || destination.startsWith(rootPrefix)) {
    return 'El destino debe estar fuera del repositorio clonado.';
  }

  final type = FileSystemEntity.typeSync(destination, followLinks: false);
  if (type == FileSystemEntityType.directory) {
    final existing = Directory(destination);
    final resolved = existing.resolveSymbolicLinksSync();
    if (resolved == root || resolved.startsWith(rootPrefix)) {
      return 'El destino debe estar fuera del repositorio clonado.';
    }
    if (existing.listSync(followLinks: false).isNotEmpty) {
      return 'La carpeta destino ya existe y no está vacía.';
    }
  } else if (type != FileSystemEntityType.notFound) {
    return 'El destino existe y no es una carpeta.';
  }
  return null;
}

String _normalizedAbsolute(String path) {
  final absolute =
      Uri.file(File(path).absolute.path).normalizePath().toFilePath();
  var existingPath = absolute;
  final pendingSegments = <String>[];
  while (FileSystemEntity.typeSync(existingPath, followLinks: false) ==
      FileSystemEntityType.notFound) {
    final parent = File(existingPath).parent.path;
    if (parent == existingPath) break;
    pendingSegments.insert(0, File(existingPath).uri.pathSegments.last);
    existingPath = parent;
  }

  var resolvedPath = existingPath;
  final existingType = FileSystemEntity.typeSync(
    existingPath,
    followLinks: false,
  );
  if (existingType == FileSystemEntityType.directory) {
    resolvedPath = Directory(existingPath).resolveSymbolicLinksSync();
  } else if (existingType != FileSystemEntityType.notFound) {
    resolvedPath = File(existingPath).resolveSymbolicLinksSync();
  }
  for (final segment in pendingSegments) {
    resolvedPath = '$resolvedPath${Platform.pathSeparator}$segment';
  }
  return Uri.file(resolvedPath).normalizePath().toFilePath();
}

bool _commandAvailable(String command) {
  try {
    final result = Process.runSync(
        command,
        <String>[
          '--version',
        ],
        runInShell: Platform.isWindows);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void _copyTemplate(
  Directory source,
  Directory destination,
  Map<String, String> replacements,
) {
  for (final entity in source.listSync(recursive: true, followLinks: false)) {
    final relative = entity.path.substring(source.path.length + 1);
    final targetPath = '${destination.path}${Platform.pathSeparator}$relative';
    if (entity is Directory) {
      Directory(targetPath).createSync(recursive: true);
      continue;
    }
    if (entity is! File) {
      continue;
    }

    final target = File(targetPath);
    target.parent.createSync(recursive: true);
    final bytes = entity.readAsBytesSync();
    try {
      var contents = utf8.decode(bytes);
      for (final entry in replacements.entries) {
        contents = contents.replaceAll(entry.key, entry.value);
      }
      target.writeAsStringSync(contents);
    } on FormatException {
      entity.copySync(targetPath);
    }
  }
}
