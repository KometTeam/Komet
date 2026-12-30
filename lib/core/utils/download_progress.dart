import 'package:flutter/foundation.dart';

import 'media_cache.dart';

// #***! прогресс скачивания, ключ это имя в кэше
/// Прогресс активных загрузок вложений, ключ — имя в кэше.
///
/// Значение: `null` — не загружается; `0..1` — доля загруженного.
class MediaDownloadProgress {
  static final Map<String, ValueNotifier<double?>> _notifiers = {};

  static ValueNotifier<double?> notifier(String key) =>
      _notifiers.putIfAbsent(key, () => ValueNotifier<double?>(null));

  static void set(String key, double? value) {
    notifier(key).value = value;
  }

  static void Function(double? value) reporter(String key) {
    final ticket = MediaCache.cancellationTicket(key);
    return (value) {
      if (!MediaCache.isCancelled(key, ticket)) set(key, value);
    };
  }

  static void cancel(String key) {
    MediaCache.cancelDownload(key);
    set(key, null);
  }
}
