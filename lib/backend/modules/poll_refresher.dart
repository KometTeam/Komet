import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

typedef PollRef = ({int messageId, int pollId});

class PollRefresher {
  PollRefresher({
    required this.refresh,
    required this.intervalOf,
    required this.isOpen,
  });

  final Future<bool> Function(int chatId, List<PollRef> polls) refresh;
  final Duration Function(int chatId) intervalOf;
  final bool Function(int pollId) isOpen;

  static const int _maxBackoffSteps = 3;

  final Map<int, _WatchedChat> _chats = {};
  AppLifecycleListener? _lifecycle;
  bool _visible = true;

  VoidCallback watch(int chatId, PollRef poll, {bool stale = false}) {
    if (_chats.isEmpty) _startLifecycle();
    final chat = _chats.putIfAbsent(chatId, _WatchedChat.new);
    chat.viewers.update(poll, (count) => count + 1, ifAbsent: () => 1);
    _schedule(chatId, chat, now: stale);
    var active = true;
    return () {
      if (!active) return;
      active = false;
      _unwatch(chatId, chat, poll);
    };
  }

  void _unwatch(int chatId, _WatchedChat chat, PollRef poll) {
    final left = (chat.viewers[poll] ?? 1) - 1;
    if (left > 0) {
      chat.viewers[poll] = left;
      return;
    }
    chat.viewers.remove(poll);
    if (chat.viewers.isNotEmpty) return;
    chat.stop();
    if (identical(_chats[chatId], chat)) _chats.remove(chatId);
    if (_chats.isEmpty) {
      _lifecycle?.dispose();
      _lifecycle = null;
    }
  }

  void _startLifecycle() {
    final state = WidgetsBinding.instance.lifecycleState;
    _visible =
        state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _lifecycle ??= AppLifecycleListener(
      onHide: () {
        _visible = false;
        for (final chat in _chats.values) {
          chat.stop();
        }
      },
      onShow: () {
        _visible = true;
        _chats.forEach((id, chat) => _schedule(id, chat, now: true));
      },
    );
  }

  void _schedule(int chatId, _WatchedChat chat, {bool now = false}) {
    if (!_visible || chat.busy) return;
    if (!chat.viewers.keys.any((poll) => isOpen(poll.pollId))) return;
    final immediate = now && chat.failures == 0;
    if (chat.timer != null && !immediate) return;
    chat.stop();
    final backoff = 1 << math.min(chat.failures, _maxBackoffSteps);
    chat.timer = Timer(
      immediate ? Duration.zero : intervalOf(chatId) * backoff,
      () => unawaited(_run(chatId, chat)),
    );
  }

  Future<void> _run(int chatId, _WatchedChat chat) async {
    chat.timer = null;
    final open = [
      for (final poll in chat.viewers.keys)
        if (isOpen(poll.pollId)) poll,
    ];
    if (open.isEmpty) return;
    chat.busy = true;
    try {
      final ok = await refresh(chatId, open);
      chat.failures = ok ? 0 : chat.failures + 1;
    } finally {
      chat.busy = false;
    }
    if (identical(_chats[chatId], chat)) _schedule(chatId, chat);
  }
}

class _WatchedChat {
  final Map<PollRef, int> viewers = {};
  Timer? timer;
  bool busy = false;
  int failures = 0;

  void stop() {
    timer?.cancel();
    timer = null;
  }
}
