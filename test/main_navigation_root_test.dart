import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/config/app_main_navigation_tabs.dart';
import 'package:komet/core/config/app_motion.dart';
import 'package:komet/core/config/app_visual_style.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/core/utils/haptics.dart';
import 'package:komet/frontend/screens/chats/chat_list_screen.dart';
import 'package:komet/frontend/widgets/compact_bottom_navigation_bar.dart';
import 'package:komet/frontend/widgets/sliding_pill_nav.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _SyntheticPathProvider(this.directory);
  final String directory;

  @override
  Future<String?> getApplicationSupportPath() async => directory;

  @override
  Future<String?> getTemporaryPath() async => directory;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('synthetic_main_nav');
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Komet',
      packageName: 'test',
      version: '0.1.0',
      buildNumber: '1',
      buildSignature: '',
    );
    await AppDatabase.init();
    await AppDatabase.loadActiveProfile();
    AppMotion.enabled.value = false;
    Haptics.enabled = false;
    activeNavTab.value = 0;
    AppMainNavigationTabs.current.value = MainNavigationTabs.all;
    AppVisualStyle.current.value = VisualStyle.materialYou;
  });

  tearDown(() async {
    AppMainNavigationTabs.current.value = MainNavigationTabs.all;
    AppMotion.enabled.value = true;
    Haptics.enabled = true;
    AppVisualStyle.current.value = VisualStyle.glossy;
    await AppDatabase.close();
    directory.deleteSync(recursive: true);
  });

  testWidgets(
    'root keeps canonical tab IDs when compact and floating layouts change',
    (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const ChatListScreen(),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pump();
      CompactBottomNavigationBar compact() =>
          tester.widget(find.byType(CompactBottomNavigationBar));
      SlidingPillNav floating() => tester.widget(find.byType(SlidingPillNav));

      expect(compact().items.length, 4);
      expect(ChatListScreen.selectTab(3), isTrue);
      await tester.pump(const Duration(milliseconds: 400));
      expect(compact().currentIndex, 3);
      expect(activeNavTab.value, 3);

      await AppMainNavigationTabs.save(MainNavigationTabs.minimal);
      await tester.pump(const Duration(milliseconds: 400));
      expect(compact().items.map((item) => item.label), ['Чаты', 'Настройки']);
      expect(compact().currentIndex, 1);
      expect(activeNavTab.value, 3);

      expect(ChatListScreen.selectTab(2), isTrue);
      await tester.pump(const Duration(milliseconds: 400));
      expect(compact().items.map((item) => item.label), [
        'Чаты',
        'Контакты',
        'Настройки',
      ]);
      expect(compact().currentIndex, 1);
      expect(activeNavTab.value, 2);
      expect(AppMainNavigationTabs.current.value, MainNavigationTabs.minimal);

      compact().onTap(2);
      await tester.pump(const Duration(milliseconds: 400));
      expect(compact().items.length, 2);
      expect(compact().currentIndex, 1);
      expect(activeNavTab.value, 3);

      AppVisualStyle.current.value = VisualStyle.glossy;
      await tester.pump(const Duration(milliseconds: 400));
      expect(floating().items.length, 2);
      expect(floating().position, 1);
      floating().onTap(0);
      await tester.pump(const Duration(milliseconds: 400));
      expect(floating().position, 0);
      expect(activeNavTab.value, 0);

      final chatsLabel = find.descendant(
        of: find.byType(SlidingPillNav),
        matching: find.text('Чаты'),
      );
      await tester.dragFrom(
        tester.getCenter(chatsLabel),
        Offset(floating().geometry.inactiveWidth * 0.9, 0),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(floating().position, 1);
      expect(activeNavTab.value, 3);

      expect(ChatListScreen.selectTab(2), isTrue);
      await tester.pump(const Duration(milliseconds: 400));
      expect(floating().items.length, 3);
      await AppMainNavigationTabs.save(MainNavigationTabs.withoutContacts);
      await tester.pump(const Duration(milliseconds: 400));
      expect(floating().items.map((item) => item.label), [
        'Чаты',
        'Звонки',
        'Настройки',
      ]);
      expect(floating().position, 0);
      expect(activeNavTab.value, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
