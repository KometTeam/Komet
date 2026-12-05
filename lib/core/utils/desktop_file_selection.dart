import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

bool useDesktopMultiFileSelection({
  required TargetPlatform platform,
  required bool isWeb,
}) =>
    !isWeb &&
    (platform == TargetPlatform.windows ||
        platform == TargetPlatform.macOS ||
        platform == TargetPlatform.linux);

List<PlatformFile> uploadablePickedFiles(FilePickerResult? result) => [
  if (result != null)
    for (final file in result.files)
      if (file.path != null) file,
];
