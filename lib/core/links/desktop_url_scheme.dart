import 'dart:io';

import '../utils/logger.dart';

// #***! схемы которые вешаем на себя
const List<String> _schemes = ['komet', 'max'];

// #***! регистрация схем в системе, на мобилках это манифест
abstract class DesktopUrlScheme {
  static Future<void> register() async {
    try {
      if (Platform.isWindows) {
        await _registerWindows();
      }
    } catch (e) {
      logger.w('DesktopUrlScheme: регистрация не удалась: $e');
    }
  }

  // #***! на винде пишем реестр текущего юзера
  static Future<void> _registerWindows() async {
    final exe = Platform.resolvedExecutable;
    for (final scheme in _schemes) {
      final capitalized = '${scheme[0].toUpperCase()}${scheme.substring(1)}';
      final base = 'HKCU\\Software\\Classes\\$scheme';

      await _run('reg', ['add', base, '/ve', '/d', 'URL:$capitalized', '/f']);
      await _run('reg', ['add', base, '/v', 'URL Protocol', '/d', '', '/f']);
      await _run('reg', [
        'add',
        '$base\\shell\\open\\command',
        '/ve',
        '/d',
        '"$exe" "%1"',
        '/f',
      ]);
    }
  }

  // #***! ошибки игнорим, без регистрации просто не будет диплинков
  static Future<void> _run(String executable, List<String> args) async {
    try {
      await Process.run(executable, args);
    } catch (_) {}
  }
}
