import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/config/server_limits.dart';
import '../../l10n/app_localizations.dart';
import 'hint_bubble.dart';
import 'rich_message_controller.dart';

class MessageLengthFormatter extends TextInputFormatter {
  const MessageLengthFormatter({this.controller, this.maxLength});

  final RichMessageController? controller;
  final int? maxLength;

  static const Duration _hintInterval = Duration(seconds: 2);
  static DateTime? _lastHintAt;

  static void _showLimit(BuildContext? anchor, int max) {
    if (anchor == null || !anchor.mounted) return;
    final l10n = AppLocalizations.of(anchor);
    if (l10n == null) return;
    final now = DateTime.now();
    final last = _lastHintAt;
    if (last != null && now.difference(last).abs() < _hintInterval) return;
    _lastHintAt = now;
    showHintBubble(anchor, l10n.limitMessageLength(max));
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final max = maxLength ?? ServerLimits.active.maxTextLength;
    if (max == null) return newValue;
    final room = max - (controller?.hiddenLength ?? 0);
    final length = newValue.text.length;
    if (length <= room || length <= oldValue.text.length) return newValue;
    _showLimit(FocusManager.instance.primaryFocus?.context, max);
    return _trimInsertion(oldValue, newValue, room);
  }

  static bool _isHighSurrogate(int unit) => unit & 0xFC00 == 0xD800;

  static bool _isLowSurrogate(int unit) => unit & 0xFC00 == 0xDC00;

  static TextEditingValue _trimInsertion(
    TextEditingValue oldValue,
    TextEditingValue newValue,
    int room,
  ) {
    final before = oldValue.text;
    final after = newValue.text;
    final shorter = math.min(before.length, after.length);

    var prefix = 0;
    while (prefix < shorter &&
        before.codeUnitAt(prefix) == after.codeUnitAt(prefix)) {
      prefix++;
    }
    if (prefix > 0 && _isHighSurrogate(after.codeUnitAt(prefix - 1))) prefix--;

    var suffix = 0;
    while (suffix < shorter - prefix &&
        before.codeUnitAt(before.length - 1 - suffix) ==
            after.codeUnitAt(after.length - 1 - suffix)) {
      suffix++;
    }
    if (suffix > 0 &&
        _isLowSurrogate(after.codeUnitAt(after.length - suffix))) {
      suffix--;
    }

    final insertedEnd = after.length - suffix;
    final budget = insertedEnd - prefix - (after.length - room);
    var kept = 0;
    for (final character in after.substring(prefix, insertedEnd).characters) {
      if (kept + character.length > budget) break;
      kept += character.length;
    }
    if (kept == 0) return oldValue;
    return TextEditingValue(
      text: after.replaceRange(prefix + kept, insertedEnd, ''),
      selection: TextSelection.collapsed(offset: prefix + kept),
    );
  }
}
