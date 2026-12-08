import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../utils/logger.dart';

enum ToneKind { message, call }

sealed class TonePick {
  const TonePick();
}

class TonePicked extends TonePick {
  const TonePicked(this.uri);

  final String uri;
}

class ToneDefault extends TonePick {
  const ToneDefault();
}

class ToneCancelled extends TonePick {
  const ToneCancelled();
}

class TonePicker {
  TonePicker._();

  static final TonePicker instance = TonePicker._();

  static const _channel = MethodChannel('ru.komet.app/tones');

  @visibleForTesting
  static bool? debugSupported;

  bool get supported {
    final forced = debugSupported;
    if (forced != null) return forced;
    if (kIsWeb) return false;
    return Platform.isAndroid;
  }

  static TonePick pickOf(Object? reply) {
    if (reply is! Map) return const ToneCancelled();
    final uri = reply['uri'];
    return switch (reply['status']) {
      'picked' when uri is String && uri.isNotEmpty => TonePicked(uri),
      'default' => const ToneDefault(),
      _ => const ToneCancelled(),
    };
  }

  Future<TonePick> pick(ToneKind kind, {String? current, String? title}) async {
    if (!supported) return const ToneCancelled();
    try {
      return pickOf(
        await _channel.invokeMethod<Object?>('pick', {
          'kind': kind.name,
          'current': ?current,
          'title': ?title,
        }),
      );
    } on PlatformException catch (e) {
      logger.w('TonePicker.pick: $e');
      return const ToneCancelled();
    }
  }

  Future<String?> titleOf(String uri) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<String>('title', {'uri': uri});
    } on PlatformException catch (e) {
      logger.w('TonePicker.titleOf: $e');
      return null;
    }
  }
}
