import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'update_checker.dart';

// #***! чем кончилась установка
enum UpdateInstallStatus {
  done,
  noAsset,
  downloadFailed,
  corrupted,
  installFailed,
}

class UpdateInstallResult {
  final UpdateInstallStatus status;
  final String? error;

  const UpdateInstallResult(this.status, {this.error});

  bool get ok => status == UpdateInstallStatus.done;
}

class DesktopInstallCommand {
  final String executable;
  final List<String> arguments;

  const DesktopInstallCommand({
    required this.executable,
    required this.arguments,
  });

  @override
  bool operator ==(Object other) =>
      other is DesktopInstallCommand &&
      other.executable == executable &&
      listEquals(other.arguments, arguments);

  @override
  int get hashCode => Object.hash(executable, Object.hashAll(arguments));
}

// #***! приёмник для потокового sha256, хэшируем прямо при скачивании
class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

// #***! скачивание, проверка и запуск системного установщика
abstract class UpdateInstaller {
  static bool get isSupported =>
      Platform.isAndroid ||
      Platform.isWindows ||
      Platform.isMacOS ||
      Platform.isLinux;

  // #***! весь путь, выбрать скачать проверить отдать установщику
  static Future<UpdateInstallResult> downloadAndInstall(
    AppUpdateInfo info, {
    void Function(double progress)? onProgress,
  }) async {
    final asset = Platform.isAndroid
        ? await resolveApk(info)
        : resolveDesktopAssetFor(
            info,
            platform: defaultTargetPlatform,
            isWeb: kIsWeb,
          );
    if (asset == null) {
      return const UpdateInstallResult(UpdateInstallStatus.noAsset);
    }
    if (!Platform.isAndroid &&
        (asset.size <= 0 ||
            !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(asset.sha256))) {
      return const UpdateInstallResult(
        UpdateInstallStatus.corrupted,
        error: 'Installer metadata is incomplete',
      );
    }
    final assetUri = Uri.tryParse(asset.url);
    if (!Platform.isAndroid &&
        (assetUri == null || assetUri.scheme.toLowerCase() != 'https')) {
      return const UpdateInstallResult(
        UpdateInstallStatus.corrupted,
        error: 'Installer URL must use HTTPS',
      );
    }

    File file;
    try {
      file = await _download(asset, info.tag, onProgress);
    } on _ChecksumMismatch catch (e) {
      return UpdateInstallResult(
        UpdateInstallStatus.corrupted,
        error: e.toString(),
      );
    } catch (e) {
      return UpdateInstallResult(
        UpdateInstallStatus.downloadFailed,
        error: e.toString(),
      );
    }

    if (Platform.isAndroid) {
      final opened = await OpenFilex.open(
        file.path,
        type: 'application/vnd.android.package-archive',
      );
      if (opened.type != ResultType.done) {
        return UpdateInstallResult(
          UpdateInstallStatus.installFailed,
          error: opened.message,
        );
      }
      return const UpdateInstallResult(UpdateInstallStatus.done);
    }

    if (Platform.isWindows) {
      try {
        await _launchWindowsMsi(file);
        unawaited(Future<void>.delayed(
          const Duration(milliseconds: 400),
          () => exit(0),
        ));
        return const UpdateInstallResult(UpdateInstallStatus.done);
      } catch (error) {
        return UpdateInstallResult(
          UpdateInstallStatus.installFailed,
          error: error.toString(),
        );
      }
    }

    final command = desktopCommandFor(defaultTargetPlatform, file.path);
    if (command == null) {
      return const UpdateInstallResult(UpdateInstallStatus.noAsset);
    }
    try {
      await Process.start(
        command.executable,
        command.arguments,
        mode: ProcessStartMode.detached,
      );
      return const UpdateInstallResult(UpdateInstallStatus.done);
    } catch (error) {
      if (Platform.isLinux) {
        try {
          await Process.start(
            'xdg-open',
            [file.path],
            mode: ProcessStartMode.detached,
          );
          return const UpdateInstallResult(UpdateInstallStatus.done);
        } catch (_) {}
      }
      return UpdateInstallResult(
        UpdateInstallStatus.installFailed,
        error: error.toString(),
      );
    }
  }

  static UpdateAsset? resolveDesktopAssetFor(
    AppUpdateInfo info, {
    required TargetPlatform platform,
    required bool isWeb,
  }) {
    if (isWeb) return null;
    final suffix = switch (platform) {
      TargetPlatform.windows => '-windows-x64.msi',
      TargetPlatform.macOS => '-macos.pkg',
      TargetPlatform.linux => '-linux-amd64.deb',
      _ => null,
    };
    return suffix == null ? null : info.assetWithSuffix(suffix);
  }

  static DesktopInstallCommand? desktopCommandFor(
    TargetPlatform platform,
    String path,
  ) => switch (platform) {
    TargetPlatform.windows => DesktopInstallCommand(
      executable: 'msiexec.exe',
      arguments: ['/i', path, '/passive', '/norestart'],
    ),
    TargetPlatform.macOS => DesktopInstallCommand(
      executable: 'open',
      arguments: [path],
    ),
    TargetPlatform.linux => DesktopInstallCommand(
      executable: 'pkexec',
      arguments: ['dpkg', '-i', path],
    ),
    _ => null,
  };

  static Future<void> _launchWindowsMsi(File msi) async {
    final temp = await getTemporaryDirectory();
    final helper = File('${temp.path}/komet-update-installer.ps1');
    final log = '${temp.path}/komet-msi-update.log';
    final localAppData = Platform.environment['LOCALAPPDATA'];
    if (localAppData == null || localAppData.isEmpty) {
      throw StateError('LOCALAPPDATA is unavailable');
    }
    final restart = '${localAppData}\\Programs\\Komet\\Komet.exe';
    await helper.writeAsString(r'''
param(
  [int]$ParentPid,
  [string]$Msi,
  [string]$RestartExe,
  [string]$Log
)
$ErrorActionPreference = "Stop"
Wait-Process -Id $ParentPid -ErrorAction SilentlyContinue
$process = Start-Process -FilePath "$env:SystemRoot\System32\msiexec.exe" `
  -ArgumentList @("/i", "`"$Msi`"", "/passive", "/norestart", "/L*v", "`"$Log`"") `
  -Wait -PassThru
if ($process.ExitCode -in @(0, 1641, 3010)) {
  if (Test-Path $RestartExe) { Start-Process -FilePath $RestartExe }
}
exit $process.ExitCode
''');
    await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        helper.path,
        '-ParentPid',
        pid.toString(),
        '-Msi',
        msi.path,
        '-RestartExe',
        restart,
        '-Log',
        log,
      ],
      mode: ProcessStartMode.detached,
    );
  }

  // #***! APK под ABI устройства и флейвор, иначе универсальный
  static Future<UpdateAsset?> resolveApk(AppUpdateInfo info) async {
    if (!Platform.isAndroid || info.assets.isEmpty) return null;

    final packageInfo = await PackageInfo.fromPlatform();
    final flavor = packageInfo.packageName == 'ru.oneme.app' ? 'oneme' : 'komet';

    final androidInfo = await DeviceInfoPlugin().androidInfo;
    final abis = androidInfo.supportedAbis;

    for (final abi in abis) {
      final asset = info.assetWithSuffix('-$flavor-$abi.apk');
      if (asset != null) return asset;
    }
    return info.assetWithSuffix('-$flavor-universal.apk');
  }

  // #***! качаем в .part и переименовываем после проверки
  static Future<File> _download(
    UpdateAsset asset,
    String tag,
    void Function(double progress)? onProgress,
  ) async {
    final dir = await getTemporaryDirectory();
    final safeTag = tag.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final safeName = asset.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final file = File('${dir.path}/komet-update-$safeTag-$safeName');
    final part = File('${file.path}.part');

    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(asset.url));
      request.headers.set(HttpHeaders.userAgentHeader, 'KometUpdateInstaller');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw HttpException(
          'HTTP ${response.statusCode}',
          uri: Uri.parse(asset.url),
        );
      }

      // #***! хэш на лету чтоб не читать файл второй раз
      final total = response.contentLength > 0
          ? response.contentLength
          : asset.size;
      var received = 0;
      final digestSink = _DigestSink();
      final hasher = sha256.startChunkedConversion(digestSink);
      final sink = part.openWrite();
      await for (final chunk in response) {
        received += chunk.length;
        if (asset.size > 0 && received > asset.size) {
          throw _ChecksumMismatch('size ${asset.size}', 'size > $received');
        }
        hasher.add(chunk);
        sink.add(chunk);
        if (onProgress != null && total > 0) {
          onProgress(received / total);
        }
      }
      await sink.close();
      hasher.close();

      // #***! размер или sha не сошлись, файл битый установщику не отдаём
      if (asset.size > 0 && received != asset.size) {
        throw _ChecksumMismatch('size ${asset.size}', 'size $received');
      }
      final actual = digestSink.value?.toString() ?? '';
      if (asset.sha256.isNotEmpty && actual != asset.sha256.toLowerCase()) {
        throw _ChecksumMismatch(asset.sha256, actual);
      }

      if (await file.exists()) await file.delete();
      await part.rename(file.path);
      return file;
    // #***! при любой ошибке недокачанное удаляем
    } catch (e) {
      if (await part.exists()) {
        try {
          await part.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      client.close();
    }
  }
}

class _ChecksumMismatch implements Exception {
  final String expected;
  final String actual;

  const _ChecksumMismatch(this.expected, this.actual);

  @override
  String toString() => 'Update payload mismatch: expected $expected, got $actual';
}
