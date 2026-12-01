import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'models.dart';

class SignerExecutable {
  static const String binaryName = 'komet-ios-signer';
  static const String executableEnvironment = 'KOMET_IOS_SIGNER';

  static String get _arch =>
      Abi.current().toString().toLowerCase().contains('arm64')
      ? 'arm64'
      : 'x64';

  static String get _extension => Platform.isWindows ? '.exe' : '';

  static Future<String?> locate() async {
    final override = Platform.environment[executableEnvironment];
    if (override != null && override.isNotEmpty) {
      return File(override).existsSync() ? override : null;
    }
    final executable = File(Platform.resolvedExecutable);
    final base = executable.parent.path;
    final name = '$binaryName$_extension';
    final candidates = <String>[
      '$base${Platform.pathSeparator}$name',
      '$base${Platform.pathSeparator}lib${Platform.pathSeparator}'
          'komet_ios_installer${Platform.pathSeparator}$name',
      '$base${Platform.pathSeparator}..${Platform.pathSeparator}lib'
          '${Platform.pathSeparator}komet_ios_installer${Platform.pathSeparator}$name',
      '$base${Platform.pathSeparator}..${Platform.pathSeparator}..'
          '${Platform.pathSeparator}lib${Platform.pathSeparator}komet_ios_installer'
          '${Platform.pathSeparator}$name',
      '${Directory.current.path}${Platform.pathSeparator}native'
          '${Platform.pathSeparator}komet_ios_installer${Platform.pathSeparator}bin'
          '${Platform.pathSeparator}$_arch${Platform.pathSeparator}$name',
    ];
    for (final candidate in candidates) {
      final file = File(candidate);
      if (await file.exists()) return file.absolute.path;
    }
    return null;
  }
}

class SignerProcess {
  SignerProcess._(this._process, this.executable);

  final Process _process;
  final String executable;
  final StreamController<Map<String, Object?>> _events =
      StreamController<Map<String, Object?>>();
  final StringBuffer _stderr = StringBuffer();
  final Completer<int> _exit = Completer<int>();
  final Completer<void> _stdoutClosed = Completer<void>();
  StreamSubscription<String>? _stdout;
  StreamSubscription<String>? _stderrSubscription;

  Stream<Map<String, Object?>> get events => _events.stream;
  Future<int> get exitCode => _exit.future;
  Future<void> get stdoutClosed => _stdoutClosed.future;
  String get stderrTail {
    final text = _stderr.toString();
    return text.length <= 4096 ? text : text.substring(text.length - 4096);
  }

  static Future<SignerProcess> start(
    String executable,
    Map<String, Object?> request,
  ) async {
    final process = await Process.start(
      executable,
      const [],
      runInShell: false,
    );
    final signer = SignerProcess._(process, executable);
    signer._stdout = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          signer._onLine,
          onDone: () {
            if (!signer._stdoutClosed.isCompleted) {
              signer._stdoutClosed.complete();
            }
          },
        );
    signer._stderrSubscription = process.stderr
        .transform(utf8.decoder)
        .listen(signer._onStderr);
    process.stdin.add(utf8.encode('${jsonEncode(request)}\n'));
    await process.stdin.flush();
    unawaited(() async {
      final code = await process.exitCode;
      await signer._stdoutClosed.future;
      if (!signer._exit.isCompleted) signer._exit.complete(code);
      await signer._events.close();
    }());
    return signer;
  }

  Future<void> send(Map<String, Object?> message) async {
    if (_exit.isCompleted) return;
    _process.stdin.add(utf8.encode('${jsonEncode(message)}\n'));
    await _process.stdin.flush();
  }

  Future<void> kill() async {
    if (_exit.isCompleted) return;
    try {
      await _process.stdin.close();
    } on Object {
      _process.kill(ProcessSignal.sigterm);
    }
    _process.kill(ProcessSignal.sigterm);
    try {
      await _exit.future.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      _process.kill(ProcessSignal.sigkill);
    } on Object {
      return;
    }
  }

  Future<void> dispose() async {
    await _stdout?.cancel();
    await _stderrSubscription?.cancel();
    await _events.close();
  }

  void _onLine(String line) {
    if (line.isEmpty || _events.isClosed) return;
    try {
      _events.add(decodeJsonObject(line));
    } on FormatException {
      _events.add({
        'ev': 'error',
        'kind': 'protocol',
        'message': 'The signing helper sent a malformed line',
      });
    }
  }

  void _onStderr(String chunk) {
    if (_stderr.length > 16384) {
      _stderr.clear();
    }
    _stderr.write(chunk);
  }
}
