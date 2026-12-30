import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';

enum FileOpenOutcome { done, noAppToOpen, fileNotFound, permissionDenied, error }

class FileOpenResult {
  final FileOpenOutcome outcome;
  final String? message;

  const FileOpenResult(this.outcome, {this.message});

  bool get opened => outcome == FileOpenOutcome.done;
}

abstract final class FileOpener {
  static const MethodChannel _channel = MethodChannel(
    'ru.komet.app/file_opener',
  );

  @visibleForTesting
  static bool? debugNative;

  static bool get _native => debugNative ?? Platform.isAndroid;

  static Future<FileOpenResult> open(String path, {String? type}) async {
    if (_native) return _openNative(path, type);
    final result = await OpenFilex.open(path, type: type);
    return FileOpenResult(
      switch (result.type) {
        ResultType.done => FileOpenOutcome.done,
        ResultType.noAppToOpen => FileOpenOutcome.noAppToOpen,
        ResultType.fileNotFound => FileOpenOutcome.fileNotFound,
        ResultType.permissionDenied => FileOpenOutcome.permissionDenied,
        ResultType.error => FileOpenOutcome.error,
      },
      message: result.message,
    );
  }

  static Future<FileOpenResult> _openNative(String path, String? type) async {
    try {
      final code = await _channel.invokeMethod<String>('open', {
        'path': path,
        'type': ?type,
      });
      return FileOpenResult(outcomeOf(code), message: code);
    } on PlatformException catch (e) {
      return FileOpenResult(FileOpenOutcome.error, message: e.message);
    } on MissingPluginException catch (e) {
      return FileOpenResult(FileOpenOutcome.error, message: e.message);
    }
  }

  @visibleForTesting
  static FileOpenOutcome outcomeOf(String? code) => switch (code) {
    'done' => FileOpenOutcome.done,
    'noAppToOpen' => FileOpenOutcome.noAppToOpen,
    'fileNotFound' => FileOpenOutcome.fileNotFound,
    'permissionDenied' => FileOpenOutcome.permissionDenied,
    _ => FileOpenOutcome.error,
  };
}
