import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/build_profile.dart';
import 'fkm_bridge.dart';
import 'fkm_controller.dart';

class NotificationNudge {
  NotificationNudge({
    required ValueListenable<bool> enabled,
    required bool applies,
    required Future<void> Function() ready,
    required Future<bool> Function() wasEverEnabled,
    DateTime Function()? clock,
  }) : _enabled = enabled,
       _applies = applies,
       _ready = ready,
       _wasEverEnabled = wasEverEnabled,
       _clock = clock ?? DateTime.now;

  static final NotificationNudge instance = NotificationNudge(
    enabled: FkmController.instance.enabled,
    applies: FkmController.instance.isSupported && !BuildProfile.firebasePush,
    ready: () => FkmController.instance.ready,
    wasEverEnabled: FkmBridge.instance.wasEverEnabled,
  );

  static const everEnabledKey = 'notification_nudge_ever_enabled';
  static const neverAgainKey = 'notification_nudge_never_again';
  static const lastShownKey = 'notification_nudge_last_shown_ms';
  static const interval = Duration(days: 1);

  final ValueListenable<bool> _enabled;
  final bool _applies;
  final Future<void> Function() _ready;
  final Future<bool> Function() _wasEverEnabled;
  final DateTime Function() _clock;

  final ValueNotifier<bool> showsDot = ValueNotifier(false);
  final ValueNotifier<bool> dotPreview = ValueNotifier(false);

  Future<void>? _loading;
  bool _loaded = false;
  bool _everEnabled = false;
  bool _neverAgain = false;
  DateTime? _lastShown;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    if (!_applies) return;
    await _ready();
    final prefs = await SharedPreferences.getInstance();
    _everEnabled = prefs.getBool(everEnabledKey) ?? false;
    if (!_everEnabled && await _wasEverEnabled()) {
      _everEnabled = true;
      await prefs.setBool(everEnabledKey, true);
    }
    _neverAgain = prefs.getBool(neverAgainKey) ?? false;
    final shownMs = prefs.getInt(lastShownKey);
    _lastShown = shownMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(shownMs);
    _loaded = true;
    _enabled.addListener(_onEnabledChanged);
    _onEnabledChanged();
  }

  void _onEnabledChanged() {
    if (_enabled.value && !_everEnabled) {
      _everEnabled = true;
      unawaited(_persist((prefs) => prefs.setBool(everEnabledKey, true)));
    }
    showsDot.value =
        dotPreview.value || _loaded && !_enabled.value && !_everEnabled;
  }

  void previewDot(bool on) {
    dotPreview.value = on;
    _onEnabledChanged();
  }

  bool get shouldOffer {
    if (!_loaded || _enabled.value || _everEnabled || _neverAgain) {
      return false;
    }
    final last = _lastShown;
    if (last == null) return true;
    final elapsed = _clock().difference(last);
    return elapsed.isNegative || elapsed >= interval;
  }

  Future<void> markShown() {
    final now = _clock();
    _lastShown = now;
    return _persist(
      (prefs) => prefs.setInt(lastShownKey, now.millisecondsSinceEpoch),
    );
  }

  Future<void> neverAgain() {
    _neverAgain = true;
    return _persist((prefs) => prefs.setBool(neverAgainKey, true));
  }

  Future<void> _persist(Future<bool> Function(SharedPreferences) write) async {
    final prefs = await SharedPreferences.getInstance();
    await write(prefs);
  }

  @visibleForTesting
  void dispose() {
    if (_loaded) _enabled.removeListener(_onEnabledChanged);
    showsDot.dispose();
    dotPreview.dispose();
  }
}
