import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/utils/update_checker.dart';
import 'package:komet/core/utils/update_installer.dart';

const _assets = [
  UpdateAsset(
    name: 'Komet-windows-x64.msi',
    url: 'https://updates.example/windows.msi',
    size: 10,
    sha256: 'aa',
  ),
  UpdateAsset(
    name: 'Komet-macos.pkg',
    url: 'https://updates.example/macos.pkg',
    size: 20,
    sha256: 'bb',
  ),
  UpdateAsset(
    name: 'Komet-linux-amd64.deb',
    url: 'https://updates.example/linux.deb',
    size: 30,
    sha256: 'cc',
  ),
];

const _update = AppUpdateInfo(
  version: '0.5.25',
  build: 25,
  tag: 'v0.5.0-dev.25',
  url: 'https://example.invalid/release',
  notes: '',
  assets: _assets,
);

void main() {
  test('selects the native installer for each desktop platform', () {
    expect(
      UpdateInstaller.resolveDesktopAssetFor(
        _update,
        platform: TargetPlatform.windows,
        isWeb: false,
      )?.name,
      'Komet-windows-x64.msi',
    );
    expect(
      UpdateInstaller.resolveDesktopAssetFor(
        _update,
        platform: TargetPlatform.macOS,
        isWeb: false,
      )?.name,
      'Komet-macos.pkg',
    );
    expect(
      UpdateInstaller.resolveDesktopAssetFor(
        _update,
        platform: TargetPlatform.linux,
        isWeb: false,
      )?.name,
      'Komet-linux-amd64.deb',
    );
  });

  test('does not expose desktop installers to mobile or web', () {
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      expect(
        UpdateInstaller.resolveDesktopAssetFor(
          _update,
          platform: platform,
          isWeb: false,
        ),
        isNull,
      );
    }
    expect(
      UpdateInstaller.resolveDesktopAssetFor(
        _update,
        platform: TargetPlatform.windows,
        isWeb: true,
      ),
      isNull,
    );
  });

  test('builds the native installer command without a shell', () {
    expect(
      UpdateInstaller.desktopCommandFor(
        TargetPlatform.windows,
        r'C:\Temp\Komet.msi',
      ),
      const DesktopInstallCommand(
        executable: 'msiexec.exe',
        arguments: ['/i', r'C:\Temp\Komet.msi', '/passive', '/norestart'],
      ),
    );
    expect(
      UpdateInstaller.desktopCommandFor(
        TargetPlatform.macOS,
        '/tmp/Komet.pkg',
      ),
      const DesktopInstallCommand(
        executable: 'open',
        arguments: ['/tmp/Komet.pkg'],
      ),
    );
    expect(
      UpdateInstaller.desktopCommandFor(
        TargetPlatform.linux,
        '/tmp/Komet.deb',
      ),
      const DesktopInstallCommand(
        executable: 'pkexec',
        arguments: ['dpkg', '-i', '/tmp/Komet.deb'],
      ),
    );
  });
}
