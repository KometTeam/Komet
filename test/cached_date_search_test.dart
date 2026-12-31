import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/modules/chats.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/core/storage/token_storage.dart';
import 'package:komet/frontend/screens/chats/chat/chat_search_controller.dart';
import 'package:komet/frontend/screens/chats/chat/view/search_view.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _SyntheticPathProvider(this.directory);
  final String directory;

  @override
  Future<String?> getApplicationSupportPath() async => directory;
}

const _account = 700001;
const _other = 700002;
const _chat = 700010;
const _otherChat = 700020;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final today = DateUtils.dateOnly(DateTime.now());
  final midnight = today.millisecondsSinceEpoch;
  final tomorrow = DateTime(
    today.year,
    today.month,
    today.day + 1,
  ).millisecondsSinceEpoch;

  Map<String, dynamic> row(
    String id,
    int time,
    String text, {
    int account = _account,
    int chat = _chat,
    bool deleted = false,
    int encrypted = 0,
  }) => CachedMessage(
    id: id,
    accountId: account,
    chatId: chat,
    senderId: 700030,
    text: text,
    time: time,
    status: 'sent',
    deleted: deleted,
    e2ee: encrypted,
  ).toDbRow();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final directory = Directory.systemTemp.createTempSync(
      'cached_date_search_test',
    );
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    addTearDown(() async {
      await TokenStorage.clearActiveAccount();
      await AppDatabase.close();
      directory.deleteSync(recursive: true);
    });
    await AppDatabase.init();
    for (final account in [_account, _other]) {
      await AppDatabase.saveProfile(ProfileData.stub(account));
      for (final chat in [_chat, _otherChat]) {
        await chats.cacheServerChat({
          'id': chat,
          'type': 'CHAT',
          'title': 'Synthetic chat',
          'status': 'ACTIVE',
          'participants': {'$account': 0},
        }, account);
      }
    }
    await AppDatabase.setActiveAccount(_account);
    await TokenStorage.setActiveAccount(_account);
    await AppDatabase.saveMessages([
      row('1', midnight, 'ПрИвЕт'),
      row('2', tomorrow - 1, 'СИНТЕТИЧЕСКИЙ Привет'),
      row('3', midnight - 1, 'Привет вчера'),
      row('4', tomorrow, 'Привет завтра'),
      row('5', midnight + 100, 'Привет другой аккаунт', account: _other),
      row('6', midnight + 100, 'Привет другой чат', chat: _otherChat),
      row('7', midnight + 100, 'Привет удалённый', deleted: true),
      row('8', midnight + 100, 'Привет защищённый', encrypted: 1),
      row('9', midnight + 100, 'Other text'),
      row('10', midnight + 100, '   '),
    ]);
  });

  test(
    'local-day boundaries, Unicode matching and account isolation',
    () async {
      final rows = await AppDatabase.loadCachedTextOnDay(
        _account,
        _chat,
        day: today,
        query: ' привет ',
      );
      expect(rows.map((row) => row['id']), ['2', '1']);
      final all = await AppDatabase.loadCachedTextOnDay(
        _account,
        _chat,
        day: today,
        query: '',
      );
      expect(all.map((row) => row['id']), ['2', '9', '1']);
      expect(
        await AppDatabase.loadCachedTextOnDay(0, _chat, day: today, query: ''),
        isEmpty,
      );
    },
  );

  test(
    'search finds matching text past the first cache page and caps results',
    () async {
      await AppDatabase.saveMessages([
        for (var i = 0; i < 250; i++)
          row('bulk$i', midnight + 1000 + i, 'No match'),
      ]);
      final rows = await AppDatabase.loadCachedTextOnDay(
        _account,
        _chat,
        day: today,
        query: 'привет',
        limit: 2,
      );
      expect(rows.map((row) => row['id']), ['2', '1']);
      final capped = await AppDatabase.loadCachedTextOnDay(
        _account,
        _chat,
        day: today,
        query: '',
        limit: 2,
      );
      expect(capped, hasLength(2));
    },
  );

  for (final insert in [true, false]) {
    test(
      'same-time pages remain stable during concurrent ${insert ? 'insert' : 'delete'}',
      () async {
        const matchIds = {221, 220, 20};
        await AppDatabase.saveMessages([
          for (var i = 0; i < 420; i++)
            row(
              'tie${i.toString().padLeft(3, '0')}',
              midnight + 1000,
              matchIds.contains(i) ? 'Test match' : 'Different text',
            ),
        ]);
        var checks = 0;
        Future<void>? write;
        final rows = await AppDatabase.loadCachedTextOnDay(
          _account,
          _chat,
          day: today,
          query: 'Test match',
          stillCurrent: () {
            if (++checks == 2) {
              write = insert
                  ? AppDatabase.saveMessages([
                      row('newer', midnight + 1001, 'Test match'),
                    ])
                  : AppDatabase.deleteMessage(_account, _chat, 'tie419');
            }
            return true;
          },
        );
        expect(write, isNotNull);
        await write!;
        if (!insert) {
          expect(
            await AppDatabase.loadMessage(_account, _chat, 'tie419'),
            isNull,
          );
        }
        expect(rows.map((row) => row['id']), ['tie221', 'tie220', 'tie020']);
        final updated = await AppDatabase.loadCachedTextOnDay(
          _account,
          _chat,
          day: today,
          query: 'Test match',
        );
        expect(updated.map((row) => row['id']), [
          if (insert) 'newer',
          'tie221',
          'tie220',
          'tie020',
        ]);
      },
    );
  }

  test('cancelled searches do not return matches', () async {
    var calls = 0;
    final rows = await AppDatabase.loadCachedTextOnDay(
      _account,
      _chat,
      day: today,
      query: '',
      stillCurrent: () => calls++ == 0,
    );
    expect(rows, isEmpty);
  });

  test('controller searches a day and refuses a stale account', () async {
    final controller = ChatSearchController(
      chatId: _chat,
      accountId: () => _account,
      isMounted: () => true,
    );
    addTearDown(controller.dispose);
    controller.date.value = today;
    await controller.runSearch('привет');
    expect(controller.results.value.map((r) => r.id), ['2', '1']);
    await TokenStorage.setActiveAccount(_other);
    await controller.runSearch('привет');
    expect(controller.results.value, isEmpty);
    expect(controller.loading.value, isFalse);
    controller.reset();
    expect(controller.date.value, isNull);
  });

  testWidgets(
    'date picker shows cached results and opens the selected message',
    (tester) async {
      final controller = ChatSearchController(
        chatId: _chat,
        accountId: () => _account,
        isMounted: () => true,
      );
      final focus = FocusNode();
      final opened = <String>[];
      controller.searchMode.value = true;
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                final cs = Theme.of(context).colorScheme;
                return Column(
                  children: [
                    SearchTopBar(
                      cs: cs,
                      glossy: false,
                      search: controller,
                      focusNode: focus,
                      onClose: controller.reset,
                    ),
                    Expanded(
                      child: Stack(
                        children: [
                          SearchOverlay(
                            cs: cs,
                            searchAnim: const AlwaysStoppedAnimation(1),
                            search: controller,
                            onOpenResult: (r) => opened.add(r.id),
                            senderName: (_) => 'Synthetic sender',
                            senderAvatar: (_) => null,
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Select date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      for (var i = 0; i < 30 && controller.loading.value; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      expect(find.text('Cached text only, up to 200 matches'), findsOneWidget);
      expect(find.text('СИНТЕТИЧЕСКИЙ Привет'), findsOneWidget);
      expect(find.text('Привет другой аккаунт'), findsNothing);
      await tester.tap(find.text('СИНТЕТИЧЕСКИЙ Привет'));
      expect(opened, ['2']);
      await tester.tap(find.byTooltip('Clear date filter'));
      await tester.pumpAndSettle();
      expect(controller.date.value, isNull);
      expect(find.text('Cached text only, up to 200 matches'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
