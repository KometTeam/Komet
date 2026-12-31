import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/modules/account.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/core/config/komet_settings.dart';
import 'package:komet/core/storage/token_storage.dart';
import 'package:komet/core/utils/haptics.dart';
import 'package:komet/frontend/widgets/chat_info/anti_read_exception_card.dart';
import 'package:komet/frontend/widgets/custom_notification.dart';
import 'package:komet/frontend/widgets/hint_bubble.dart';
import 'package:komet/frontend/widgets/settings_card.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _SyntheticPathProvider(this.directory);
  final String directory;

  @override
  Future<String?> getApplicationSupportPath() async => directory;

  @override
  Future<String?> getTemporaryPath() async => directory;
}

const _account = 1;
const _chat = -100;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await TokenStorage.setActiveAccount(_account);
    await KometSettings.load();
    Haptics.enabled = false;
  });

  tearDown(() {
    Haptics.enabled = true;
  });

  test('exceptions are opt-in and account and chat specific', () async {
    expect(KometSettings.readReceiptsStayLocalFor(_account, _chat), isFalse);
    await KometSettings.setAntiRead(true);
    expect(KometSettings.readReceiptsStayLocalFor(_account, _chat), isTrue);
    expect(
      await KometSettings.setAntiReadException(_account, _chat, true),
      isTrue,
    );

    expect(KometSettings.readReceiptsStayLocalFor(_account, _chat), isFalse);
    expect(KometSettings.readReceiptsStayLocalFor(_account + 1, _chat), isTrue);
    expect(KometSettings.readReceiptsStayLocalFor(_account, _chat + 1), isTrue);
    expect(KometSettings.antiRead.value, isTrue);

    await KometSettings.setGhostMode(true);
    expect(KometSettings.readsHeldLocallyFor(_account, _chat), isTrue);
    expect(KometSettings.readReceiptsStayLocalFor(_account, _chat), isFalse);
    expect(KometSettings.ghostMode.value, isTrue);
  });

  test(
    'unknown active account fails closed unless a dedicated session matches',
    () async {
      await KometSettings.setAntiRead(true);
      await KometSettings.setAntiReadException(_account, _chat, true);
      await TokenStorage.clearActiveAccount();
      expect(KometSettings.readReceiptsStayLocalFor(_account, _chat), isTrue);
      expect(KometSettings.readsHeldLocallyFor(_account, _chat), isTrue);
      expect(
        KometSettings.readReceiptsStayLocalFor(
          _account,
          _chat,
          authenticatedSessionAccountId: _account,
        ),
        isFalse,
      );
      expect(
        KometSettings.readReceiptsStayLocalFor(
          _account,
          _chat,
          authenticatedSessionAccountId: _account + 1,
        ),
        isTrue,
      );
    },
  );

  test(
    'persisted exception reloads and removal is immediately durable',
    () async {
      await KometSettings.setAntiRead(true);
      await KometSettings.setAntiReadException(_account, _chat, true);
      await KometSettings.load();
      expect(KometSettings.isAntiReadException(_account, _chat), isTrue);
      expect(
        await KometSettings.readReceiptsStayLocalFromPrefs(_account, _chat),
        isFalse,
      );

      final removal = KometSettings.setAntiReadException(
        _account,
        _chat,
        false,
      );
      expect(KometSettings.isAntiReadException(_account, _chat), isFalse);
      expect(await removal, isTrue);
      await KometSettings.load();
      expect(KometSettings.isAntiReadException(_account, _chat), isFalse);
      expect(
        await KometSettings.readReceiptsStayLocalFromPrefs(_account, _chat),
        isTrue,
      );
    },
  );

  test('an overlapping removal wins over an unfinished enable', () async {
    await KometSettings.setAntiRead(true);
    final addition = KometSettings.setAntiReadException(_account, _chat, true);
    final removal = KometSettings.setAntiReadException(_account, _chat, false);
    expect(KometSettings.isAntiReadException(_account, _chat), isFalse);
    expect(await addition, isTrue);
    expect(await removal, isTrue);
    expect(KometSettings.isAntiReadException(_account, _chat), isFalse);
    expect(
      await KometSettings.readReceiptsStayLocalFromPrefs(_account, _chat),
      isTrue,
    );
  });

  test('background read policy checks disk rather than stale memory', () async {
    await KometSettings.setAntiRead(true);
    await KometSettings.setAntiReadException(_account, _chat, true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('komet_anti_read_exception_1_-100');

    expect(KometSettings.isAntiReadException(_account, _chat), isTrue);
    expect(
      await KometSettings.readReceiptsStayLocalFromPrefs(_account, _chat),
      isTrue,
    );

    await prefs.setString('komet_anti_read_exception_1_-100', 'true');
    expect(
      await KometSettings.readReceiptsStayLocalFromPrefs(_account, _chat),
      isTrue,
    );

    await prefs.setString('komet_anti_read', 'false');
    expect(
      await KometSettings.readReceiptsStayLocalFromPrefs(_account, _chat),
      isTrue,
    );
  });

  test('invalid account or chat cannot become an exception', () async {
    await KometSettings.setAntiRead(true);
    for (final (account, chat) in [(0, _chat), (-1, _chat), (_account, 0)]) {
      expect(
        await KometSettings.setAntiReadException(account, chat, true),
        isFalse,
      );
      expect(KometSettings.isAntiReadException(account, chat), isFalse);
      expect(KometSettings.readReceiptsStayLocalFor(account, chat), isTrue);
      expect(
        await KometSettings.readReceiptsStayLocalFromPrefs(account, chat),
        isTrue,
      );
    }
  });

  test(
    'removing an account erases all its exceptions before relogin',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'synthetic_anti_read_account',
      );
      final oldPathProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
      FlutterSecureStorage.setMockInitialValues({});
      final api = Api();
      addTearDown(() async {
        await api.dispose();
        await AppDatabase.close();
        PathProviderPlatform.instance = oldPathProvider;
        directory.deleteSync(recursive: true);
      });
      await AppDatabase.init();
      await AppDatabase.saveProfile(ProfileData.stub(_account));
      await AppDatabase.saveProfile(ProfileData.stub(10));
      await KometSettings.setAntiRead(true);
      await KometSettings.setAntiReadException(_account, _chat, true);
      await KometSettings.setAntiReadException(_account, _chat - 1, true);
      await KometSettings.setAntiReadException(10, _chat, true);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('unrelated_1_-100', 'keep');
      await prefs.setString('komet_anti_read_exception_1_invalid', 'old');

      await AccountModule(api).removeAccount(_account);
      expect(TokenStorage.knownActiveAccountId, isNull);
      expect(KometSettings.isAntiReadException(_account, _chat), isFalse);
      expect(KometSettings.isAntiReadException(_account, _chat - 1), isFalse);
      expect(KometSettings.isAntiReadException(10, _chat), isTrue);
      expect(prefs.get('unrelated_1_-100'), 'keep');
      expect(prefs.get('komet_anti_read'), isTrue);
      await prefs.reload();
      expect(
        prefs.getKeys().where(
          (key) => key.startsWith('komet_anti_read_exception_1_'),
        ),
        isEmpty,
      );
      expect(prefs.get('komet_anti_read_exception_10_-100'), isTrue);
      await TokenStorage.setActiveAccount(_account);
      await KometSettings.load();
      expect(KometSettings.readReceiptsStayLocalFor(_account, _chat), isTrue);
      expect(
        await KometSettings.readReceiptsStayLocalFromPrefs(_account, _chat),
        isTrue,
      );
      await prefs.setBool('komet_anti_read_exception_1_-100', true);
      await KometSettings.load();
      expect(KometSettings.readReceiptsStayLocalFor(_account, _chat), isTrue);
      expect(
        await KometSettings.readReceiptsStayLocalFromPrefs(_account, _chat),
        isTrue,
      );
      expect(
        await KometSettings.setAntiReadException(_account, _chat, true),
        isTrue,
      );
      expect(KometSettings.readReceiptsStayLocalFor(_account, _chat), isFalse);
    },
  );

  test('account erasure wins over pending and newly queued writes', () async {
    await KometSettings.setAntiRead(true);
    await KometSettings.setAntiReadException(_account, _chat, true);
    final pending = KometSettings.setAntiReadException(
      _account,
      _chat - 1,
      true,
    );
    final erasure = KometSettings.eraseAntiReadExceptions(_account);
    expect(KometSettings.isAntiReadException(_account, _chat), isFalse);
    expect(
      await KometSettings.setAntiReadException(_account, _chat - 2, true),
      isFalse,
    );
    final other = KometSettings.setAntiReadException(10, _chat, true);
    await Future.wait([
      erasure,
      KometSettings.eraseAntiReadExceptions(_account),
    ]);
    await pending;
    expect(await other, isTrue);
    await KometSettings.load();
    expect(KometSettings.antiReadExceptions.value, {
      'komet_anti_read_exception_10_-100',
    });
    expect(
      await KometSettings.readReceiptsStayLocalFromPrefs(_account, _chat - 1),
      isTrue,
    );
  });

  testWidgets('card reacts to the global anti read setting without spacing', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: Column(
            children: [
              AntiReadExceptionCard(accountId: _account, chatId: _chat),
              Text('Following card'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SettingsCard), findsNothing);
    final initial = tester.getTopLeft(find.text('Following card'));

    await KometSettings.setAntiRead(true);
    await tester.pumpAndSettle();
    expect(find.text('Anti read exception'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(KometSettings.isAntiReadException(_account, _chat), isTrue);

    await KometSettings.setAntiRead(false);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsCard), findsNothing);
    expect(tester.getTopLeft(find.text('Following card')), initial);

    await KometSettings.setAntiRead(true);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
  });

  testWidgets('an exception card from an erased account cannot write again', (
    tester,
  ) async {
    await KometSettings.setAntiRead(true);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: AntiReadExceptionCard(accountId: _account, chatId: _chat),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await KometSettings.eraseAntiReadExceptions(_account);
    await TokenStorage.clearActiveAccount();
    await TokenStorage.setActiveAccount(_account);
    await tester.pumpAndSettle();
    final tile = tester.widget<SettingsToggleTile>(
      find.byType(SettingsToggleTile),
    );
    expect(tile.enabled, isFalse);
    tile.onChanged(true);
    await tester.pumpAndSettle();
    expect(KometSettings.isAntiReadException(_account, _chat), isFalse);
    expect(
      await KometSettings.readReceiptsStayLocalFromPrefs(_account, _chat),
      isTrue,
    );
  });

  testWidgets('chat info switch persists only its own chat', (tester) async {
    await KometSettings.setAntiRead(true);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: AntiReadExceptionCard(accountId: _account, chatId: _chat),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Anti read exception'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    expect(KometSettings.isAntiReadException(_account, _chat), isTrue);
    expect(KometSettings.isAntiReadException(_account + 1, _chat), isFalse);
    expect(KometSettings.antiRead.value, isTrue);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    expect(KometSettings.readReceiptsStayLocalFor(_account, _chat), isTrue);
  });

  testWidgets('save failure is anchored to the exception toggle tile', (
    tester,
  ) async {
    await KometSettings.setAntiRead(true);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: Center(
            child: SizedBox(
              width: 600,
              height: 160,
              child: AntiReadExceptionCard(accountId: _account, chatId: 0),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final tile = tester.getRect(find.byType(SettingsToggleTile));
    final hint = find.text(
      'Could not save the exception. The background setting or the setting after restart may remain unchanged.',
    );
    expect(hint, findsOneWidget);
    final bubble = tester.getRect(
      find.ancestor(of: hint, matching: find.byType(Padding)).first,
    );
    expect(bubble.bottom, tile.top - HintBubbleStyle.anchorGap);
    expect(find.byType(CustomNotification), findsNothing);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
