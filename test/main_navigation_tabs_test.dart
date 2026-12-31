import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/config/app_main_navigation_tabs.dart';
import 'package:komet/core/config/app_visual_style.dart';
import 'package:komet/core/utils/haptics.dart';
import 'package:komet/frontend/widgets/compact_bottom_navigation_bar.dart';
import 'package:komet/frontend/widgets/main_navigation_items.dart';
import 'package:komet/frontend/widgets/main_navigation_settings_card.dart';
import 'package:komet/frontend/widgets/sliding_pill_nav.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppMainNavigationTabs.current.value = MainNavigationTabs.all;
    AppVisualStyle.current.value = VisualStyle.materialYou;
    Haptics.enabled = false;
  });

  tearDown(() {
    AppMainNavigationTabs.current.value = MainNavigationTabs.all;
    AppVisualStyle.current.value = VisualStyle.glossy;
    Haptics.enabled = true;
  });

  test('default and invalid stored settings retain all tabs', () async {
    expect((await AppMainNavigationTabs.load()).visibleIndices(), [0, 1, 2, 3]);
    SharedPreferences.setMockInitialValues({
      AppMainNavigationTabs.prefKey: 'unknown',
    });
    expect(await AppMainNavigationTabs.load(), MainNavigationTabs.all);
  });

  test('each configuration persists and keeps chats and settings', () async {
    final expected = <MainNavigationTabs, List<int>>{
      MainNavigationTabs.all: [0, 1, 2, 3],
      MainNavigationTabs.withoutCalls: [0, 2, 3],
      MainNavigationTabs.withoutContacts: [0, 1, 3],
      MainNavigationTabs.minimal: [0, 3],
    };
    for (final entry in expected.entries) {
      await AppMainNavigationTabs.save(entry.key);
      AppMainNavigationTabs.current.value = MainNavigationTabs.all;
      final restored = await AppMainNavigationTabs.load();
      expect(restored, entry.key);
      expect(restored.visibleIndices(), entry.value);
      expect(restored.visibleIndices().first, 0);
      expect(restored.visibleIndices().last, 3);
    }
  });

  test(
    'hidden deep-linked tab is temporarily included without persisting it',
    () {
      const tabs = MainNavigationTabs.minimal;
      expect(tabs.visibleIndices(including: 1), [0, 1, 3]);
      expect(tabs.visibleIndices(including: 2), [0, 2, 3]);
      expect(tabs.visibleIndices(including: 3), [0, 3]);
      expect(tabs.visibleIndices(), [0, 3]);
    },
  );

  testWidgets('appearance switches independently hide and restore tabs', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: MainNavigationSettingsCard()),
      ),
    );
    Finder toggle(String label) => find.descendant(
      of: find
          .ancestor(of: find.text(label), matching: find.byType(InkWell))
          .first,
      matching: find.byType(Switch),
    );
    await tester.tap(toggle('Контакты'));
    await tester.pumpAndSettle();
    expect(AppMainNavigationTabs.current.value.visibleIndices(), [0, 1, 3]);
    await tester.tap(toggle('Звонки'));
    await tester.pumpAndSettle();
    expect(AppMainNavigationTabs.current.value.visibleIndices(), [0, 3]);
    await tester.tap(toggle('Контакты'));
    await tester.pumpAndSettle();
    expect(AppMainNavigationTabs.current.value.visibleIndices(), [0, 2, 3]);
    await tester.tap(toggle('Звонки'));
    await tester.pumpAndSettle();
    expect(AppMainNavigationTabs.current.value, MainNavigationTabs.all);
    expect(await AppMainNavigationTabs.load(), MainNavigationTabs.all);
  });

  for (final tabs in MainNavigationTabs.values) {
    testWidgets('compact bar maps settings tap and long press: ${tabs.name}', (
      tester,
    ) async {
      final indices = tabs.visibleIndices();
      final items = [for (final index in indices) mainNavigationItems[index]];
      int? selected;
      int? longPressed;
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.bottomCenter,
            child: CompactBottomNavigationBar(
              items: items,
              currentIndex: indices.indexOf(3),
              onTap: (index) => selected = indices[index],
              onItemLongPress: (index, _) => longPressed = indices[index],
            ),
          ),
        ),
      );
      expect(
        find.text('Звонки'),
        tabs.showCalls ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Контакты'),
        tabs.showContacts ? findsOneWidget : findsNothing,
      );
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      expect(selected, 3);
      await tester.longPress(find.text('Настройки'));
      await tester.pumpAndSettle();
      expect(longPressed, 3);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'floating bar fits visible tabs and maps final item: ${tabs.name}',
      (tester) async {
        final indices = tabs.visibleIndices();
        final items = [for (final index in indices) mainNavigationItems[index]];
        final geometry = PillNavGeometry.fromInnerWidth(320, items.length);
        int? selected;
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: 320,
                child: SlidingPillNav(
                  items: items,
                  geometry: geometry,
                  position: (items.length - 1).toDouble(),
                  onTap: (index) => selected = indices[index],
                ),
              ),
            ),
          ),
        );
        expect(
          find.text('Звонки'),
          tabs.showCalls ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('Контакты'),
          tabs.showContacts ? findsOneWidget : findsNothing,
        );
        await tester.tap(find.text('Настройки'));
        await tester.pumpAndSettle();
        expect(selected, 3);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
