import '../backend/modules/messages.dart' show CachedMessage;

class ChatPins {
  final List<CachedMessage> messages;
  final int total;
  final bool hasOlder;
  final Map<String, int> _changed;

  ChatPins({
    required this.messages,
    int? total,
    this.hasOlder = false,
    Map<String, int> changed = const {},
  }) : total = hasOlder && total != null && total > messages.length
           ? total
           : messages.length,
       _changed = changed;

  static int compare(CachedMessage a, CachedMessage b) {
    final byTime = a.time.compareTo(b.time);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  bool get isEmpty => messages.isEmpty;

  int numberAt(int index) => total - messages.length + index + 1;

  int indexOf(String messageId) =>
      messages.indexWhere((message) => message.id == messageId);

  int indexAt(int? bottomTime) {
    if (bottomTime == null) return messages.length - 1;
    final index = messages.lastIndexWhere((m) => m.time <= bottomTime);
    return index == -1 ? 0 : index;
  }

  bool reachesBefore(int time) =>
      hasOlder && messages.isNotEmpty && time < messages.first.time;

  int pinOptionsOf(CachedMessage message) {
    final index = indexOf(message.id);
    if (index != -1) return messages[index].pinOptions;
    final changed = _changed[message.id];
    if (changed != null) return changed;
    final covered =
        !hasOlder ||
        (messages.isNotEmpty && message.time >= messages.first.time);
    return covered ? 0 : message.pinOptions;
  }
}
