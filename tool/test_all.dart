import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final repoRoot = File.fromUri(Platform.script).parent.parent;
  Directory? sandbox;
  try {
    await _run(
      Platform.resolvedExecutable,
      <String>['analyze', 'tool'],
      workingDirectory: repoRoot,
    );
    await _run(
      Platform.resolvedExecutable,
      <String>[
        'format',
        '--language-version=3.4',
        '--output=none',
        '--set-exit-if-changed',
        'tool',
        'template/lib',
        'template/test',
      ],
      workingDirectory: repoRoot,
    );
    await _run(
      Platform.resolvedExecutable,
      <String>['${repoRoot.path}/tool/test_create.dart'],
      workingDirectory: repoRoot,
    );
    await _run('flutter', <String>['--version'], workingDirectory: repoRoot);

    sandbox = Directory.systemTemp.createTempSync('flutter_otp_e2e');
    final destination = Directory('${sandbox.path}/generated_app');
    stdout.writeln('\n== Real CLI generation ==');
    final generation = await Process.start(
      Platform.resolvedExecutable,
      <String>['${repoRoot.path}/tool/create.dart'],
      workingDirectory: repoRoot.path,
    );
    final generationStdout = generation.stdout.transform(utf8.decoder).join();
    final generationStderr = generation.stderr.transform(utf8.decoder).join();
    generation.stdin.write(
      <String>[
        'otp_e2e_app',
        destination.path,
        'http://127.0.0.1:8080',
        '',
        '',
        '2',
        '/api/auth/refresh',
        '/api/auth/logout',
        '/api/auth/me',
        's',
      ].join('\n'),
    );
    await generation.stdin.close();
    final generationExitCode = await generation.exitCode;
    stdout.write(await generationStdout);
    stderr.write(await generationStderr);
    if (generationExitCode != 0) {
      throw StateError('Real CLI generation failed.');
    }

    await _run(
      'flutter',
      <String>['analyze'],
      workingDirectory: destination,
    );
    await _run('flutter', <String>['test'], workingDirectory: destination);
    await _run(
      Platform.resolvedExecutable,
      <String>[
        'format',
        '--output=none',
        '--set-exit-if-changed',
        'lib',
        'test'
      ],
      workingDirectory: destination,
    );
    await _run('flutter', <String>['build', 'web'],
        workingDirectory: destination);

    final remote = await _run(
      'git',
      <String>['remote', '-v'],
      workingDirectory: destination,
    );
    if (remote.stdout.toString().trim().isNotEmpty) {
      throw StateError('Generated repository has an unexpected remote.');
    }
    await _run(
      'git',
      <String>['check-ignore', '.env'],
      workingDirectory: destination,
    );
    if (!File('${destination.path}/.env').existsSync()) {
      throw StateError('Generated .env is missing.');
    }

    const unresolved = <String>[
      '{{PROJECT_NAME}}',
      '{{BACKEND_BASE_URL}}',
      '{{OTP_REQUEST_PATH}}',
      '{{OTP_VERIFY_PATH}}',
      '{{SIGNUP_ENABLED}}',
      '{{REFRESH_PATH}}',
      '{{LOGOUT_PATH}}',
      '{{SESSION_VALIDATE_PATH}}',
      'flutter-otp-scaffold',
      'ID TECHONOLGY/flutter-otp',
    ];
    for (final entity in destination.listSync(recursive: true)) {
      if (entity is! File || await _isBinary(entity)) continue;
      final contents = await entity.readAsString();
      for (final marker in unresolved) {
        if (contents.contains(marker)) {
          throw StateError('Unresolved marker $marker in ${entity.path}');
        }
      }
    }

    stdout.writeln('\nFULL E2E SUITE PASSED');
  } on Object catch (error) {
    stderr.writeln('\nFULL E2E SUITE FAILED: $error');
    exitCode = 1;
  } finally {
    if (sandbox != null && sandbox.existsSync()) {
      sandbox.deleteSync(recursive: true);
    }
  }
}

Future<ProcessResult> _run(
  String command,
  List<String> arguments, {
  required Directory workingDirectory,
}) async {
  stdout.writeln('\n== $command ${arguments.join(' ')} ==');
  final result = await Process.run(
    command,
    arguments,
    workingDirectory: workingDirectory.path,
    runInShell: Platform.isWindows,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  stdout.write(result.stdout);
  stderr.write(result.stderr);
  if (result.exitCode != 0) {
    throw StateError('$command exited with ${result.exitCode}.');
  }
  return result;
}

Future<bool> _isBinary(File file) async {
  const binaryExtensions = <String>[
    '.png',
    '.jpg',
    '.jpeg',
    '.ico',
    '.icns',
    '.ttf',
    '.otf',
    '.jar',
    '.zip',
    '.wasm',
    '.so',
    '.dylib',
    '.dll',
    '.dill',
    '.exe',
  ];
  final path = file.path.toLowerCase().replaceAll('\\', '/');
  if (binaryExtensions.any(path.endsWith) ||
      path.contains('/build/') ||
      path.contains('/.dart_tool/') ||
      path.contains('/.git/')) {
    return true;
  }
  final bytes = await file.readAsBytes();
  if (bytes.contains(0)) return true;
  try {
    utf8.decode(bytes);
    return false;
  } on FormatException {
    return true;
  }
}
