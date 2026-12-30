import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/chats.dart';
import 'package:komet/core/config/server_limits.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/core/storage/search_history_store.dart';
import 'package:komet/frontend/screens/chats/search_screen.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/main.dart' show api;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String directory;

  _SyntheticPathProvider(this.directory);

  @override
  Future<String?> getApplicationSupportPath() async => directory;
}

const int _me = 650001;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => api.state);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final directory = Directory.systemTemp.createTempSync(
      'synthetic_search_screen_test',
    );
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    addTearDown(() async {
      await AppDatabase.close();
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    await AppDatabase.init();
    await AppDatabase.saveProfile(ProfileData.stub(_me));
    await AppDatabase.setActiveAccount(_me);
    for (var i = 0; i < 7; i++) {
      await chats.cacheServerChat({
        'id': 650100 + i,
        'type': 'CHANNEL',
        'status': 'ACTIVE',
        'title': 'Канал $i',
        'lastEventTime': 1000 - i,
        'participants': {'$_me': 0},
      }, _me);
    }
    await SearchHistoryStore.instance.remember(
      _me,
      const SearchHistoryEntry(
        kind: SearchHistoryKind.chat,
        id: 650200,
        name: 'Недавняя группа',
        chatType: 'CHAT',
      ),
    );
    await SearchHistoryStore.instance.remember(
      _me,
      const SearchHistoryEntry(
        kind: SearchHistoryKind.chat,
        id: 650100,
        name: 'Канал 0',
        chatType: 'CHANNEL',
      ),
    );
  });

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('ru'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SearchScreen(),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('recent results show up and can be cleared', (tester) async {
    await pumpScreen(tester);

    expect(find.text('Недавние'), findsOneWidget);
    expect(find.text('Недавняя группа'), findsOneWidget);
    expect(find.text('Канал 0'), findsOneWidget);

    await tester.tap(find.text('Очистить'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Недавние'), findsNothing);
    expect(await SearchHistoryStore.instance.load(_me), isEmpty);
  });

  testWidgets('one recent result can be removed', (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byTooltip('Убрать из недавних').first);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();

    expect((await SearchHistoryStore.instance.load(_me)).map((e) => e.id), [
      650200,
    ]);
  });

  testWidgets('the channels tab lists our channels and expands', (
    tester,
  ) async {
    await pumpScreen(tester);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Каналы'));
    await tester.pumpAndSettle();

    expect(find.text('Недавняя группа'), findsNothing);
    expect(find.text('Каналы в списке чатов'), findsOneWidget);
    expect(find.text('Канал 6'), findsNothing);

    await tester.ensureVisible(find.text('Показать больше'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Показать больше'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Канал 6'),
      200,
      scrollable: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );

    expect(find.text('Канал 6'), findsOneWidget);
    expect(find.text('Свернуть'), findsOneWidget);
  });

  testWidgets('saved messages are found by a server alias', (tester) async {
    await tester.runAsync(
      () => ServerLimits.save(_me, {
        'saved-messages-aliases': ['заметки'],
      }),
    );
    await pumpScreen(tester);

    await tester.enterText(find.byType(TextField), 'замет');
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 20 && find.text('Избранное').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    expect(find.text('Избранное'), findsOneWidget);
  });

  testWidgets('the messages tab asks for a query', (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Сообщения'));
    await tester.pumpAndSettle();

    expect(find.text('Введите запрос, чтобы найти сообщения'), findsOneWidget);
    expect(find.text('Недавние'), findsNothing);
  });
}
