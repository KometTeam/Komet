import 'package:flutter/foundation.dart';
import 'package:komet/backend/modules/chats.dart' show CachedChat;
import 'package:komet/backend/modules/messages.dart' show CachedMessage;
import 'package:komet/models/chat_pins.dart';

class PinnedBarEntry {
  final String id;
  final int time;
  final int number;
  final int total;
  final CachedMessage? message;
  final String? text;
  final bool isPreview;

  PinnedBarEntry.pinned(
    CachedMessage this.message, {
    required this.number,
    required this.total,
  }) : id = message.id,
       time = message.time,
       text = null,
       isPreview = false;

  const PinnedBarEntry._remembered({
    required this.id,
    required this.time,
    required this.text,
    required this.isPreview,
  }) : number = 1,
       total = 1,
       message = null;

  static PinnedBarEntry? remembered(CachedChat? chat) {
    final id = chat?.pinnedMsgId;
    if (chat == null || id == null) return null;
    return PinnedBarEntry._remembered(
      id: '$id',
      time: chat.pinnedMsgTime ?? 0,
      text: chat.pinnedMsgText,
      isPreview: chat.pinnedMsgIsPreview,
    );
  }
}

class PinnedBarController extends ChangeNotifier {
  PinnedBarController({required this.onNeedOlder});

  static const int _preloadDistance = 5;

  final VoidCallback onNeedOlder;

  ChatPins? _pins;
  int? _bottomTime;
  String? _heldId;
  bool _stepWhenLoaded = false;
  PinnedBarEntry? _entry;

  bool get loaded => _pins != null;

  PinnedBarEntry? get entry => _entry;

  bool get followsScroll => (_pins?.messages.length ?? 0) > 1;

  set pins(ChatPins? pins) {
    final loadedNow = _pins == null && pins != null;
    _pins = pins;
    if (_stepWhenLoaded) _step();
    _refresh(force: loadedNow);
  }

  void follow(int bottomTime, {required bool byUser}) {
    final pins = _pins;
    if (pins == null) return;
    if (byUser) _dropHold();
    _bottomTime = bottomTime;
    if (pins.reachesBefore(bottomTime)) onNeedOlder();
    _refresh();
  }

  void release() {
    _dropHold();
    _refresh();
  }

  void _dropHold() {
    _heldId = null;
    _stepWhenLoaded = false;
  }

  void stepBackFrom(String messageId) {
    if (!followsScroll) return;
    _heldId = messageId;
    _step();
    _refresh();
  }

  void _step() {
    final pins = _pins;
    final heldId = _heldId;
    if (pins == null || pins.isEmpty || heldId == null) {
      _stepWhenLoaded = false;
      return;
    }
    final index = pins.indexOf(heldId);
    _stepWhenLoaded = index == 0 && pins.hasOlder;
    if (!_stepWhenLoaded) {
      _heldId =
          pins.messages[index > 0 ? index - 1 : pins.messages.length - 1].id;
    }
    if (pins.hasOlder && index <= _preloadDistance) onNeedOlder();
  }

  void _refresh({bool force = false}) {
    final pins = _pins;
    final PinnedBarEntry? next;
    if (pins == null || pins.isEmpty) {
      next = null;
    } else {
      final heldId = _heldId;
      final held = heldId == null ? -1 : pins.indexOf(heldId);
      final index = held == -1 ? pins.indexAt(_bottomTime) : held;
      next = PinnedBarEntry.pinned(
        pins.messages[index],
        number: pins.numberAt(index),
        total: pins.total,
      );
    }
    final current = _entry;
    if (!force &&
        identical(next?.message, current?.message) &&
        next?.number == current?.number &&
        next?.total == current?.total) {
      return;
    }
    _entry = next;
    notifyListeners();
  }
}
