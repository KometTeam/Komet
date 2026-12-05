import 'package:flutter/foundation.dart';

class DesktopChatSelection {
  final int chatId;
  final String name;
  final String imageUrl;
  final String chatType;
  final String? initialMessageId;
  final int? initialMessageTime;
  final String? initialText;

  const DesktopChatSelection({
    required this.chatId,
    required this.name,
    required this.imageUrl,
    required this.chatType,
    this.initialMessageId,
    this.initialMessageTime,
    this.initialText,
  });
}

bool useDesktopChatSplit({
  required TargetPlatform platform,
  required bool isWeb,
  required double width,
}) =>
    !isWeb &&
    width >= 900 &&
    (platform == TargetPlatform.windows ||
        platform == TargetPlatform.macOS ||
        platform == TargetPlatform.linux);

class DesktopChatNavigation {
  Object? _owner;
  ValueChanged<DesktopChatSelection>? _handler;

  void attach(
    Object owner,
    ValueChanged<DesktopChatSelection> handler,
  ) {
    _owner = owner;
    _handler = handler;
  }

  void detach(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _handler = null;
  }

  bool open(DesktopChatSelection selection) {
    final handler = _handler;
    if (handler == null) return false;
    handler(selection);
    return true;
  }
}

final desktopChatNavigation = DesktopChatNavigation();
