import 'dart:async';

// #***! откладывает пока дёргают, поиск печатает и прочее
class Debouncer {
  Debouncer(this.duration);

  final Duration duration;
  Timer? _timer;
  void Function()? _pending;

  void run(void Function() action) {
    _timer?.cancel();
    _pending = action;
    _timer = Timer(duration, _fire);
  }

  void flush() {
    if (_pending == null) return;
    _timer?.cancel();
    _fire();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
  }

  void _fire() {
    final action = _pending;
    _timer = null;
    _pending = null;
    action?.call();
  }

  void dispose() => cancel();
}
