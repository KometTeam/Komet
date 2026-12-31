import 'package:flutter/foundation.dart';

import 'persisted_setting.dart';

enum MainNavigationTabs {
  all(true, true),
  withoutCalls(false, true),
  withoutContacts(true, false),
  minimal(false, false);

  const MainNavigationTabs(this.showCalls, this.showContacts);

  final bool showCalls;
  final bool showContacts;

  List<int> visibleIndices({int? including}) => [
    0,
    if (showCalls || including == 1) 1,
    if (showContacts || including == 2) 2,
    3,
  ];

  MainNavigationTabs withCalls(bool show) => values.firstWhere(
    (tabs) => tabs.showCalls == show && tabs.showContacts == showContacts,
  );

  MainNavigationTabs withContacts(bool show) => values.firstWhere(
    (tabs) => tabs.showCalls == showCalls && tabs.showContacts == show,
  );
}

class AppMainNavigationTabs {
  static const prefKey = 'app_main_navigation_tabs';

  static final _setting = PersistedEnum<MainNavigationTabs>(
    prefKey: prefKey,
    defaultValue: MainNavigationTabs.all,
    encode: (tabs) => tabs.name,
    decode: (raw) =>
        enumFromName(MainNavigationTabs.values, raw, MainNavigationTabs.all),
  );

  static ValueNotifier<MainNavigationTabs> get current => _setting.current;

  static Future<MainNavigationTabs> load() => _setting.load();

  static Future<void> save(MainNavigationTabs tabs) => _setting.save(tabs);
}
