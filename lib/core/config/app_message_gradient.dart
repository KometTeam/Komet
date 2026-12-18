import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'persisted_setting.dart';

@immutable
class MessageGradientColors {
  const MessageGradientColors({required this.top, required this.bottom});

  static const defaults = MessageGradientColors(
    top: Color(0xFF9C5CF2),
    bottom: Color(0xFF2F7CF6),
  );

  static const Color darkText = Color(0xFF212121);
  static const Color lightText = Color(0xFFFFFFFF);
  static const double _blackTextLightness = 0.705;

  final Color top;
  final Color bottom;

  Color get average => Color.lerp(top, bottom, 0.5)!;

  bool get usesDarkText =>
      _lightness(average) > _blackTextLightness ||
      _lightness(bottom) > _blackTextLightness;

  Color get textColor => usesDarkText ? darkText : lightText;

  List<Color> get stops => [top, bottom];

  ColorScheme applyTo(ColorScheme scheme) =>
      scheme.copyWith(primaryContainer: average, onPrimaryContainer: textColor);

  static double _lightness(Color c) =>
      0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b;

  @override
  bool operator ==(Object other) =>
      other is MessageGradientColors &&
      other.top == top &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(top, bottom);
}

class AppMessageGradient {
  static const enabledKey = 'app_message_gradient';
  static const topKey = 'app_message_gradient_top';
  static const bottomKey = 'app_message_gradient_bottom';

  static final _enabled = PersistedSetting<bool>(
    prefKey: enabledKey,
    defaultValue: false,
    read: (prefs, key) => prefs.getBool(key),
    write: (prefs, key, value) => prefs.setBool(key, value),
  );

  static final _top = _colorSetting(topKey, MessageGradientColors.defaults.top);

  static final _bottom = _colorSetting(
    bottomKey,
    MessageGradientColors.defaults.bottom,
  );

  static PersistedSetting<Color> _colorSetting(String key, Color fallback) =>
      PersistedSetting<Color>(
        prefKey: key,
        defaultValue: fallback,
        read: (prefs, key) {
          final raw = prefs.getInt(key);
          return raw == null ? null : Color(raw);
        },
        write: (prefs, key, value) => prefs.setInt(key, value.toARGB32()),
        sanitize: (value) => value.withValues(alpha: 1),
      );

  static ValueNotifier<bool> get enabled => _enabled.current;

  static ValueNotifier<Color> get top => _top.current;

  static ValueNotifier<Color> get bottom => _bottom.current;

  static final ValueListenable<MessageGradientColors> colors =
      DerivedSetting<MessageGradientColors>(
        [_top.current, _bottom.current],
        () => MessageGradientColors(
          top: _top.current.value,
          bottom: _bottom.current.value,
        ),
      );

  static final ValueListenable<MessageGradientColors?> active =
      DerivedSetting<MessageGradientColors?>([
        _enabled.current,
        colors,
      ], () => _enabled.current.value ? colors.value : null);

  static Future<void> load() =>
      Future.wait<Object>([_enabled.load(), _top.load(), _bottom.load()]);

  static Future<void> saveEnabled(bool value) => _enabled.save(value);

  static Future<void> saveTop(Color value) => _top.save(value);

  static Future<void> saveBottom(Color value) => _bottom.save(value);

  static Future<void> reset() => Future.wait<void>([
    _top.save(MessageGradientColors.defaults.top),
    _bottom.save(MessageGradientColors.defaults.bottom),
  ]);
}
