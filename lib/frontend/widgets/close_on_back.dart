import 'package:flutter/widgets.dart';

class CloseOnBack extends PopEntry<Object?> {
  CloseOnBack(this.onBack);

  final VoidCallback onBack;
  ModalRoute<Object?>? _route;

  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier<bool>(false);

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (!didPop) onBack();
  }

  void attach(BuildContext context) {
    final route = _topRouteOf(context);
    _route = route;
    route?.registerPopEntry(this);
  }

  void detach() {
    _route?.unregisterPopEntry(this);
    _route = null;
    canPopNotifier.dispose();
  }

  static ModalRoute<Object?>? _topRouteOf(BuildContext context) {
    ModalRoute<Object?>? top;
    Navigator.maybeOf(context, rootNavigator: true)?.popUntil((route) {
      if (route is ModalRoute<Object?>) top = route;
      return true;
    });
    return top;
  }
}
