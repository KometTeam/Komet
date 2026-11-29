import 'dart:async';

import 'models.dart';

class IosAutomationScheduler {
  IosAutomationScheduler({required this.onDue});

  final Future<void> Function() onDue;
  Timer? _timer;
  DateTime? _next;

  DateTime? get nextRun => _next;

  void schedule(
    IosAutomationSettings settings, {
    required DateTime? lastRun,
    DateTime? retryAt,
    DateTime? nextAt,
  }) {
    cancel();
    if (!settings.enabled) return;
    final base = lastRun ?? DateTime.now();
    final next =
        retryAt ?? nextAt ?? base.add(Duration(hours: settings.intervalHours));
    _next = next;
    final delay = next.difference(DateTime.now());
    _timer = Timer(delay.isNegative ? Duration.zero : delay, () {
      _timer = null;
      _next = null;
      unawaited(onDue());
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _next = null;
  }

  void dispose() => cancel();
}
