import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/utils/save_file_as.dart';

void main() {
  test('desktop Save As suggests a name and writes to the exact chosen path', () async {
    final temp = await Directory.systemTemp.createTemp('komet-save-as-');
    addTearDown(() => temp.delete(recursive: true));
    final source = File('${temp.path}/cached-image.bin');
    await source.writeAsBytes([1, 2, 3, 4]);
    final target = '${temp.path}/renamed-photo.jpg';
    String? suggestedName;
    String? shownTitle;

    final result = await saveFileToSelectedPath(
      source: source,
      fileName: 'photo.jpg',
      dialogTitle: 'Save as…',
      initialDirectory: temp.path,
      pickPath: ({
        required dialogTitle,
        required fileName,
        initialDirectory,
      }) async {
        suggestedName = fileName;
        shownTitle = dialogTitle;
        expect(initialDirectory, temp.path);
        return target;
      },
    );

    expect(result.saved, isTrue);
    expect(result.path, target);
    expect(suggestedName, 'photo.jpg');
    expect(shownTitle, 'Save as…');
    expect(await File(target).readAsBytes(), [1, 2, 3, 4]);
  });

  test('desktop Save As reports cancellation without copying', () async {
    final temp = await Directory.systemTemp.createTemp('komet-save-as-');
    addTearDown(() => temp.delete(recursive: true));
    final source = File('${temp.path}/source.jpg');
    await source.writeAsBytes([1]);

    final result = await saveFileToSelectedPath(
      source: source,
      fileName: 'photo.jpg',
      dialogTitle: 'Save as…',
      pickPath: ({
        required dialogTitle,
        required fileName,
        initialDirectory,
      }) async => null,
    );

    expect(result.saved, isFalse);
    expect(result.cancelled, isTrue);
    expect(await temp.list().length, 1);
  });
}
