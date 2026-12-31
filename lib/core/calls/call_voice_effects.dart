import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum CallVoiceEffect { original, robot }

class CallVoiceEffects {
  static const _channel = MethodChannel('ru.komet.app/call_voice_effects');
  static const _responseTimeout = Duration(seconds: 1);
  static int _nextLease = 0;
  static CallVoiceEffects? _active;

  final _state = ValueNotifier<(CallVoiceEffect?, bool)>((null, false));

  ValueListenable<(CallVoiceEffect?, bool)> get state => _state;
  CallVoiceEffect? get selected => _state.value.$1;

  int? _lease;
  bool _ended = false;

  Future<void> start() async {
    if (_ended ||
        _lease != null ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    _active?._state.value = (null, false);
    _active = this;
    final lease = _lease = ++_nextLease;
    try {
      final result = await _channel
          .invokeMethod<bool>('begin', {'lease': lease})
          .timeout(_responseTimeout);
      if (!_ended && identical(_active, this) && result == true) {
        _state.value = (CallVoiceEffect.original, false);
      }
    } on TimeoutException {
      unawaited(end());
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<bool> select(CallVoiceEffect preset) async {
    final current = selected;
    final lease = _lease;
    if (_ended ||
        !identical(_active, this) ||
        lease == null ||
        current == null ||
        _state.value.$2) {
      return false;
    }
    if (preset == current) return true;
    _state.value = (current, true);
    try {
      final applied = await _channel
          .invokeMethod<bool>('select', {'lease': lease, 'preset': preset.name})
          .timeout(_responseTimeout);
      if (_ended || !identical(_active, this) || applied != true) return false;
      _state.value = (preset, false);
      return true;
    } on TimeoutException {
      unawaited(end());
      return false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } finally {
      if (!_ended && identical(_active, this) && _state.value.$2) {
        _state.value = (current, false);
      }
    }
  }

  Future<void> end() async {
    if (_ended) return;
    _ended = true;
    if (identical(_active, this)) _active = null;
    _state.value = (null, false);
    final lease = _lease;
    if (lease == null) return;
    try {
      await _channel
          .invokeMethod<bool>('end', {'lease': lease})
          .timeout(_responseTimeout);
    } on TimeoutException {
      return;
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }
}
