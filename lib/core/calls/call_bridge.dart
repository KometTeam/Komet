import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import '../utils/logger.dart';
import 'call_controller.dart';

// #***! мост к нативному экрану входящего, андроид
class CallBridge {
  CallBridge._();
  static final CallBridge instance = CallBridge._();

  static const _method = MethodChannel('ru.komet.app/calls');
  static const _events = EventChannel('ru.komet.app/calls_events');

  bool _started = false;

  bool get _android {
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  // #***! события с натива, приняли сбросили закончился
  void init() {
    if (_started || !_android) return;
    _started = true;
    _events.receiveBroadcastStream().listen(
      _handle,
      onError: (e) => logger.w('CallBridge.init: events stream error: $e'),
    );
  }

  // #***! звонок мог прийти пока приложение не запущено
  Future<void> checkInitialCall() async {
    if (!_android) return;
    try {
      _handle(await _method.invokeMethod<dynamic>('consumeInitialCall'));
    } catch (e) {
      logger.w('CallBridge.checkInitialCall: $e');
    }
  }

  // #***! hangup и ended без данных, остальное несёт payload
  void _handle(Object? event) {
    if (event is! Map) return;
    final action = event['action']?.toString();
    if (action == 'hangup') {
      unawaited(CallController.instance.endActive());
      return;
    }
    if (action == 'ended') {
      CallController.instance.dismissIncoming();
      return;
    }
    final dataStr = event['data'];
    if (dataStr is! String) return;
    Object? decoded;
    try {
      decoded = jsonDecode(dataStr);
    } catch (e) {
      logger.w('CallBridge._handle: action=$action jsonDecode failed: $e');
      return;
    }
    if (decoded is! Map) return;
    CallController.instance.injectFromNative(
      decoded,
      autoAccept: action == 'answer',
    );
  }

  // #***! дальше управление нативным уведомлением
  Future<void> notifyAccepted({String? caller, String? conversationId}) async {
    if (!_android) return;
    try {
      await _method.invokeMethod<void>('notifyAccepted', {
        'caller': caller,
        'conversationId': conversationId,
      });
    } catch (e) {
      logger.w('CallBridge.notifyAccepted: caller=$caller $e');
    }
  }

  Future<void> ensureOngoing({String? caller}) async {
    if (!_android) return;
    try {
      await _method.invokeMethod<void>('ensureOngoing', {'caller': caller});
    } catch (e) {
      logger.w('CallBridge.ensureOngoing: $e');
    }
  }

  Future<bool> setScreenShare(bool enabled, {String? caller}) async {
    if (!_android) return true;
    try {
      return await _method.invokeMethod<bool>('setScreenShare', {
            'enabled': enabled,
            'caller': caller,
          }) ??
          true;
    } catch (e) {
      logger.w('CallBridge.setScreenShare: enabled=$enabled $e');
      return !enabled;
    }
  }

  Future<void> setProximity(bool enabled) async {
    if (!_android) return;
    try {
      await _method.invokeMethod<void>('setProximity', {'enabled': enabled});
    } catch (e) {
      logger.w('CallBridge.setProximity: enabled=$enabled $e');
    }
  }

  Future<void> setRingback(bool on) async {
    if (!_android) return;
    try {
      await _method.invokeMethod<void>('setRingback', {'on': on});
    } catch (e) {
      logger.w('CallBridge.setRingback: $e');
    }
  }

  Future<void> ringIncoming({
    required String conversationId,
    String? tone,
  }) async {
    if (!_android) return;
    try {
      await _method.invokeMethod<void>('ringIncoming', {
        'conversationId': conversationId,
        'tone': ?tone,
      });
    } catch (e) {
      logger.w('CallBridge.ringIncoming: $e');
    }
  }

  Future<void> dropOngoing() async {
    if (!_android) return;
    try {
      await _method.invokeMethod<void>('dropOngoing');
    } catch (e) {
      logger.w('CallBridge.dropOngoing: $e');
    }
  }

  // #***! id звонка натив запоминает, чтобы поздний пуш его не поднял снова
  Future<void> notifyEnded({String? conversationId}) async {
    if (!_android) return;
    try {
      await _method.invokeMethod<void>('notifyEnded', {
        'conversationId': conversationId,
      });
    } catch (e) {
      logger.w('CallBridge.notifyEnded: $e');
    }
  }

  Future<void> cancelIncoming({String? conversationId}) async {
    if (!_android) return;
    try {
      await _method.invokeMethod<void>('cancelIncoming', {
        'conversationId': conversationId,
      });
    } catch (e) {
      logger.w('CallBridge.cancelIncoming: $e');
    }
  }

  // #***! с андроида 14 полноэкранное уведомление требует отдельного разрешения
  Future<bool> canUseFullScreenIntent() async {
    if (!_android) return true;
    try {
      return await _method.invokeMethod<bool>('canUseFullScreenIntent') ?? true;
    } catch (e) {
      logger.w('CallBridge.canUseFullScreenIntent: $e');
      return true;
    }
  }

  Future<void> openFullScreenIntentSettings() async {
    if (!_android) return;
    try {
      await _method.invokeMethod<void>('openFullScreenIntentSettings');
    } catch (e) {
      logger.w('CallBridge.openFullScreenIntentSettings: $e');
    }
  }
}
