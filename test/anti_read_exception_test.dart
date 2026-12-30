import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/config/komet_settings.dart';
import 'package:komet/core/storage/token_storage.dart';
import 'package:komet/core/utils/haptics.dart';
import 'package:komet/frontend/widgets/chat_info/anti_read_exception_card.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
}
