import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import '../utils/logger.dart';

// #***! канал к нативному FKM, своё фоновое уведомление вместо фаербейза
/// Канал к нативному сервису FKM (foreground komet messaging).
class FkmBridge {
  FkmBridge._();
  static final FkmBridge instance = FkmBridge._();

  static const _method = MethodChannel('ru.komet.app/fkm');

  VoidCallback? _onDisabled;
  VoidCallback? _onDismissed;
  bool _handlerSet = false;

  // #***! только андроид
  bool get isSupported {
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  // #***! юзер может выключить FKM прямо из уведомления или смахнуть его
  void setCallbacks({
    required VoidCallback onDisabled,
    required VoidCallback onDismissed,
  }) {
    _onDisabled = onDisabled;
    _onDismissed = onDismissed;
    if (_handlerSet || !isSupported) return;
    _handlerSet = true;
    _method.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'disabled':
          _onDisabled?.call();
        case 'dismissed':
          _onDismissed?.call();
      }
      return null;
    });
  }

  // #***! дальше по методу на операцию натива
  Future<bool> isEnabled() async {
    if (!isSupported) return false;
    return await _invoke<bool>('isEnabled') ?? false;
  }

  Future<bool> wasEverEnabled() async {
    if (!isSupported) return false;
    return await _invoke<bool>('wasEverEnabled') ?? false;
  }

  Future<bool> isDismissed() async {
    if (!isSupported) return false;
    return await _invoke<bool>('isDismissed') ?? false;
  }

  Future<void> restoreNotification() => _invoke<void>('restoreNotification');

  Future<void> setEnabled(bool enabled) =>
      _invoke<void>('setEnabled', {'enabled': enabled});

  Future<void> setConnected(bool connected) =>
      _invoke<void>('setConnected', {'connected': connected});

  Future<void> setUnread(int count) =>
      _invoke<void>('setUnread', {'count': count});

  Future<void> showMessage(Map<String, String> data) =>
      _invoke<void>('showMessage', {'data': data});

  Future<void> showCall(Map<String, String> data) =>
      _invoke<void>('showCall', {'data': data});

  Future<void> editMessage(Map<String, String> data) =>
      _invoke<void>('editMessage', {'data': data});

  Future<void> removeMessage(Map<String, String> data) =>
      _invoke<void>('removeMessage', {'data': data});

  Future<bool> hasNotificationPermission() async {
    if (!isSupported) return false;
    return await _invoke<bool>('hasNotificationPermission') ?? false;
  }

  Future<bool> requestNotificationPermission() async {
    if (!isSupported) return false;
    return await _invoke<bool>('requestNotificationPermission') ?? false;
  }

  // #***! без отключённой оптимизации батареи андроид прибьёт сервис
  Future<bool> isIgnoringBatteryOptimizations() async {
    if (!isSupported) return true;
    return await _invoke<bool>('isIgnoringBatteryOptimizations') ?? true;
  }

  Future<void> requestIgnoreBatteryOptimizations() =>
      _invoke<void>('requestIgnoreBatteryOptimizations');

  Future<void> openBatteryOptimizationSettings() =>
      _invoke<void>('openBatteryOptimizationSettings');

  // #***! ошибки канала не пробрасываем, без FKM просто не будет пушей
  Future<T?> _invoke<T>(String method, [Map<String, dynamic>? args]) async {
    if (!isSupported) return null;
    try {
      return await _method.invokeMethod<T>(method, args);
    } catch (e) {
      logger.w('FkmBridge.$method: $e');
      return null;
    }
  }
}
