import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final repoRoot = File.fromUri(Platform.script).parent.parent;
  final sandbox = Directory.systemTemp.createTempSync('flutter_otp_cli_tests');
  var failures = 0;
  final cases = <String, Future<void> Function()>{
    'custom generation and placeholder replacement': () =>
        _customGeneration(repoRoot, sandbox),
    'defaults and disabled optional endpoints': () =>
        _defaults(repoRoot, sandbox),
    'interactive validation retries': () => _validation(repoRoot, sandbox),
    'non-empty destination rejection': () => _nonEmpty(repoRoot, sandbox),
    'file destination rejection': () => _fileDestination(repoRoot, sandbox),
    'symlinked parent inside repository rejection': () =>
        _symlinkEscape(repoRoot, sandbox),
    'missing Flutter continues with a warning': () =>
        _missingFlutter(repoRoot, sandbox),
    'Flutter create failure returns non-zero': () =>
        _toolFailure(repoRoot, sandbox, 'create'),
    'pub get failure returns non-zero': () =>
        _toolFailure(repoRoot, sandbox, 'pub'),
    'Git initialization failure returns non-zero': () =>
        _gitFailure(repoRoot, sandbox),
  };

  try {
    for (final entry in cases.entries) {
      try {
        await entry.value();
        stdout.writeln('PASS: ${entry.key}');
      } on Object catch (error) {
        failures++;
        stderr.writeln('FAIL: ${entry.key}\n$error');
      }
    }
  } finally {
    if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
  }

  stdout.writeln(
    '\n${cases.length - failures}/${cases.length} CLI tests passed.',
  );
  if (failures > 0) exitCode = 1;
}

Future<void> _customGeneration(Directory repoRoot, Directory sandbox) async {
  final work = _caseDirectory(sandbox, 'custom');
  final tools = _fakeTools(work);
  final destination = Directory('${work.path}/empty_destination')..createSync();
  final result = await _runWizard(
      repoRoot,
      <String>[
        'my_otp_app',
        destination.path,
        'https://api.example.com///',
        '/custom/request',
        '/custom/verify',
        '2',
        '/custom/refresh',
        '/custom/logout',
        '/custom/me',
        's',
      ],
      environment: tools.environment);
  _expect(result.exitCode == 0, result.output);
  final environment = File('${destination.path}/.env').readAsStringSync();
  _expect(
    environment.contains('BASE_URL=https://api.example.com\n'),
    environment,
  );
  _expect(
    environment.contains('OTP_REQUEST_PATH=/custom/request\n'),
    environment,
  );
  _expect(
    environment.contains('OTP_VERIFY_PATH=/custom/verify\n'),
    environment,
  );
  _expect(environment.contains('SIGNUP_ENABLED=true\n'), environment);
  _expect(environment.contains('REFRESH_PATH=/custom/refresh\n'), environment);
  _expect(environment.contains('LOGOUT_PATH=/custom/logout\n'), environment);
  _expect(
    environment.contains('SESSION_VALIDATE_PATH=/custom/me\n'),
    environment,
  );
  _expect(
    File('${destination.path}/pubspec.yaml')
        .readAsStringSync()
        .startsWith('name: my_otp_app\n'),
    'Project name was not substituted in pubspec.yaml.',
  );
  final log = File(tools.logPath).readAsStringSync();
  _expect(log.contains('flutter create'), log);
  _expect(log.contains('flutter pub get'), log);
  _expect(log.contains('git init'), log);

  for (final entity in destination.listSync(recursive: true)) {
    if (entity is! File) continue;
    final contents = entity.readAsStringSync();
    _expect(!contents.contains('{{PROJECT_NAME}}'), entity.path);
    _expect(!contents.contains('{{BACKEND_BASE_URL}}'), entity.path);
    _expect(!contents.contains('flutter-otp-scaffold'), entity.path);
  }
}

Future<void> _defaults(Directory repoRoot, Directory sandbox) async {
  final work = _caseDirectory(sandbox, 'defaults');
  final tools = _fakeTools(work);
  final workingDirectory = Directory('${work.path}/cwd')..createSync();
  final result = await _runWizard(
    repoRoot,
    <String>[
      'default_app',
      '',
      'http://localhost:8080',
      '',
      '',
      '',
      '',
      '',
      '',
      'n',
    ],
    workingDirectory: workingDirectory,
    environment: tools.environment,
  );
  _expect(result.exitCode == 0, result.output);
  final destination = Directory('${work.path}/default_app');
  final environment = File('${destination.path}/.env').readAsStringSync();
  _expect(
    environment.contains('OTP_REQUEST_PATH=/api/auth/request-otp\n'),
    environment,
  );
  _expect(
    environment.contains('OTP_VERIFY_PATH=/api/auth/verify-otp\n'),
    environment,
  );
  _expect(environment.contains('SIGNUP_ENABLED=false\n'), environment);
  _expect(environment.contains('REFRESH_PATH=\n'), environment);
  _expect(environment.contains('LOGOUT_PATH=\n'), environment);
  _expect(environment.contains('SESSION_VALIDATE_PATH=\n'), environment);
  final log = File(tools.logPath).readAsStringSync();
  _expect(!log.contains('git init'), 'Git ran despite answering no.\n$log');
}

Future<void> _validation(Directory repoRoot, Directory sandbox) async {
  final work = _caseDirectory(sandbox, 'validation');
  final tools = _fakeTools(work);
  final result = await _runWizard(
      repoRoot,
      <String>[
        'Bad-Name',
        'valid_app',
        repoRoot.path,
        '${work.path}/generated',
        'ftp://api.example.com',
        'https://api.example.com',
        'invalid-path',
        '',
        '',
        '3',
        '',
        'invalid-refresh',
        '',
        '',
        '',
        'n',
      ],
      environment: tools.environment);
  _expect(result.exitCode == 0, result.output);
  _expect(result.output.contains('Usa snake_case'), result.output);
  _expect(
    result.output.contains(
      'El destino debe estar fuera del repositorio clonado.',
    ),
    result.output,
  );
  _expect(result.output.contains('http:// o https://'), result.output);
  _expect(result.output.contains('La ruta debe empezar por /.'), result.output);
  _expect(result.output.contains('Elige 1 o 2.'), result.output);
}

Future<void> _nonEmpty(Directory repoRoot, Directory sandbox) async {
  final work = _caseDirectory(sandbox, 'non_empty');
  File('${work.path}/occupied').writeAsStringSync('do not overwrite');
  final result = await _runWizard(repoRoot, <String>['my_app', work.path]);
  _expect(result.exitCode != 0, result.output);
  _expect(result.output.contains('ya existe y no está vacía'), result.output);
  _expect(
    File('${work.path}/occupied').readAsStringSync() == 'do not overwrite',
    'Existing destination contents changed.',
  );
}

Future<void> _fileDestination(Directory repoRoot, Directory sandbox) async {
  final work = _caseDirectory(sandbox, 'file_destination');
  final destination = File('${work.path}/not_a_directory')
    ..writeAsStringSync('keep');
  final result = await _runWizard(repoRoot, <String>[
    'my_app',
    destination.path,
  ]);
  _expect(result.exitCode != 0, result.output);
  _expect(result.output.contains('no es una carpeta'), result.output);
  _expect(
    destination.readAsStringSync() == 'keep',
    'Destination file changed.',
  );
}

Future<void> _symlinkEscape(Directory repoRoot, Directory sandbox) async {
  final work = _caseDirectory(sandbox, 'symlink');
  final link = Link('${work.path}/repository_link');
  try {
    link.createSync(repoRoot.path);
  } on FileSystemException {
    return;
  }
  final result = await _runWizard(repoRoot, <String>[
    'my_app',
    '${link.path}/inside_repository',
  ]);
  _expect(result.exitCode != 0, result.output);
  _expect(
    result.output.contains(
      'El destino debe estar fuera del repositorio clonado.',
    ),
    result.output,
  );
}

Future<void> _missingFlutter(Directory repoRoot, Directory sandbox) async {
  final work = _caseDirectory(sandbox, 'missing_flutter');
  final emptyPath = Directory('${work.path}/empty_bin')..createSync();
  final result = await _runWizard(
    repoRoot,
    <String>[
      'offline_app',
      '${work.path}/generated',
      'https://api.example.com',
      '',
      '',
      '',
      '',
      '',
      '',
      'n',
    ],
    environment: <String, String>{'PATH': emptyPath.path},
  );
  _expect(result.exitCode == 0, result.output);
  _expect(result.output.contains('flutter no está en PATH'), result.output);
  _expect(
    File('${work.path}/generated/lib/main.dart').existsSync(),
    result.output,
  );
  _expect(File('${work.path}/generated/.env').existsSync(), result.output);
}

Future<void> _toolFailure(
  Directory repoRoot,
  Directory sandbox,
  String failure,
) async {
  final work = _caseDirectory(sandbox, 'failure_$failure');
  final tools = _fakeTools(work, flutterFailure: failure);
  final result = await _runWizard(
      repoRoot,
      <String>[
        'failed_app',
        '${work.path}/generated',
        'https://api.example.com',
        '',
        '',
        '',
        '',
        '',
        '',
        'n',
      ],
      environment: tools.environment);
  _expect(result.exitCode != 0, result.output);
  _expect(result.output.contains('falló'), result.output);
}

Future<void> _gitFailure(Directory repoRoot, Directory sandbox) async {
  final work = _caseDirectory(sandbox, 'git_failure');
  final tools = _fakeTools(work, gitFailure: true);
  final result = await _runWizard(
      repoRoot,
      <String>[
        'failed_git_app',
        '${work.path}/generated',
        'https://api.example.com',
        '',
        '',
        '',
        '',
        '',
        '',
        's',
      ],
      environment: tools.environment);
  _expect(result.exitCode != 0, result.output);
  _expect(result.output.contains('git init falló'), result.output);
}

Future<_ProcessResult> _runWizard(
  Directory repoRoot,
  List<String> answers, {
  Directory? workingDirectory,
  Map<String, String>? environment,
}) async {
  final process = await Process.start(
    Platform.resolvedExecutable,
    <String>['${repoRoot.path}/tool/create.dart'],
    workingDirectory: (workingDirectory ?? repoRoot).path,
    environment: environment,
    runInShell: false,
  );
  final stdoutFuture = process.stdout.transform(utf8.decoder).join();
  final stderrFuture = process.stderr.transform(utf8.decoder).join();
  process.stdin.write('${answers.join('\n')}\n');
  await process.stdin.close();
  final exitCode = await process.exitCode;
  return _ProcessResult(exitCode, '${await stdoutFuture}${await stderrFuture}');
}

_FakeTools _fakeTools(
  Directory work, {
  String? flutterFailure,
  bool gitFailure = false,
}) {
  final bin = Directory('${work.path}/bin')..createSync();
  final logPath = '${work.path}/tools.log';
  final environment = <String, String>{
    'PATH': bin.path,
    'TEST_TOOL_LOG': logPath,
    if (flutterFailure != null) 'FAIL_FLUTTER': flutterFailure,
    if (gitFailure) 'FAIL_GIT': '1',
  };
  if (Platform.isWindows) {
    File('${bin.path}/flutter.bat').writeAsStringSync('''
@echo off
echo flutter %* >> "%TEST_TOOL_LOG%"
if "%FAIL_FLUTTER%"=="create" if "%1"=="create" exit /b 41
if "%FAIL_FLUTTER%"=="pub" if "%1"=="pub" exit /b 42
exit /b 0
''');
    File('${bin.path}/git.bat').writeAsStringSync('''
@echo off
echo git %* >> "%TEST_TOOL_LOG%"
if "%FAIL_GIT%"=="1" if "%1"=="init" exit /b 43
exit /b 0
''');
  } else {
    final flutter = File('${bin.path}/flutter')..writeAsStringSync('''
#!/bin/sh
echo "flutter \$*" >> "\$TEST_TOOL_LOG"
if [ "\$FAIL_FLUTTER" = "create" ] && [ "\$1" = "create" ]; then exit 41; fi
if [ "\$FAIL_FLUTTER" = "pub" ] && [ "\$1" = "pub" ]; then exit 42; fi
exit 0
''');
    final git = File('${bin.path}/git')..writeAsStringSync('''
#!/bin/sh
echo "git \$*" >> "\$TEST_TOOL_LOG"
if [ "\$FAIL_GIT" = "1" ] && [ "\$1" = "init" ]; then exit 43; fi
exit 0
''');
    Process.runSync('/bin/chmod', <String>['+x', flutter.path, git.path]);
  }
  return _FakeTools(environment, logPath);
}

Directory _caseDirectory(Directory sandbox, String name) {
  return Directory('${sandbox.path}/$name')..createSync();
}

void _expect(bool condition, String message) {
  if (!condition) throw StateError(message);
}

class _ProcessResult {
  const _ProcessResult(this.exitCode, this.output);

  final int exitCode;
  final String output;
}

class _FakeTools {
  const _FakeTools(this.environment, this.logPath);

  final Map<String, String> environment;
  final String logPath;
}
