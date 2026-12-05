import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/utils/desktop_file_selection.dart';

void main() {
  test('multiple file selection is enabled only on native desktop', () {
    for (final platform in [
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    ]) {
      expect(
        useDesktopMultiFileSelection(platform: platform, isWeb: false),
        isTrue,
      );
    }
    expect(
      useDesktopMultiFileSelection(
        platform: TargetPlatform.android,
        isWeb: false,
      ),
      isFalse,
    );
    expect(
      useDesktopMultiFileSelection(
        platform: TargetPlatform.windows,
        isWeb: true,
      ),
      isFalse,
    );
  });

  test('all selected desktop files with paths are retained for upload', () {
    final files = uploadablePickedFiles(
      FilePickerResult([
        PlatformFile(name: 'one.txt', size: 1, path: '/tmp/one.txt'),
        PlatformFile(name: 'two.txt', size: 2, path: '/tmp/two.txt'),
        PlatformFile(name: 'unavailable.txt', size: 3),
      ]),
    );

    expect(files.map((file) => file.name), ['one.txt', 'two.txt']);
  });
}
