import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/security/archive_lock.dart';
import 'package:komet/core/storage/archived_chats_store.dart';
import 'package:komet/frontend/screens/lock/archive_gate.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _prompt = 'Введите пароль архива';
const int _account = 900001;
const int _savedMessages = 0;
const int _other = 900301;

final _lock = ArchiveLock.instance;
final _archive = ArchivedChatsStore.instance;

int _builds = 0;

Future<void> _pumpChat(WidgetTester tester, int chatId) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ArchivedChatGate(
        chatId: chatId,
        accountId: _account,
        onBack: () {},
        builder: (_) {
          _builds++;
          return const Scaffold(body: Text('synthetic chat'));
        },
      ),
    ),
  );
  await tester.pump();
}

Future<void> _enter(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    await tester.tap(find.text(digit));
    await tester.pump();
  }
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 400)),
  );
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(_lock.disable);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    _builds = 0;
    await _archive.clearAll();
    await _archive.load();
    await _lock.load();
  });

  tearDown(() async {
    await _lock.disable();
    await _archive.clearAll();
  });

  testWidgets('an archived chat opened from anywhere asks for the passcode', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await _archive.setArchived(_account, _savedMessages, true);
      await _lock.setPin('1357');
    });
    await _pumpChat(tester, _savedMessages);

    expect(find.text(_prompt), findsOneWidget);
    expect(find.text('synthetic chat'), findsNothing);
    expect(_builds, 0);

    await _enter(tester, '1357');
    expect(find.text(_prompt), findsNothing);
    expect(find.text('synthetic chat'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('a wrong passcode keeps the chat closed', (tester) async {
    await tester.runAsync(() async {
      await _archive.setArchived(_account, _savedMessages, true);
      await _lock.setPin('1357');
    });
    await _pumpChat(tester, _savedMessages);

    await _enter(tester, '1111');
    expect(find.text('synthetic chat'), findsNothing);
    expect(_builds, 0);
    await _close(tester);
  });

  testWidgets('a chat outside the archive opens without a passcode', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await _archive.setArchived(_account, _savedMessages, true);
      await _lock.setPin('1357');
    });
    await _pumpChat(tester, _other);

    expect(find.text(_prompt), findsNothing);
    expect(find.text('synthetic chat'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('an archived chat opens freely without an archive passcode', (
    tester,
  ) async {
    await tester.runAsync(
      () => _archive.setArchived(_account, _savedMessages, true),
    );
    await _pumpChat(tester, _savedMessages);

    expect(find.text(_prompt), findsNothing);
    expect(find.text('synthetic chat'), findsOneWidget);
  });

  testWidgets('taking the chat out of the archive lifts the gate', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await _archive.setArchived(_account, _savedMessages, true);
      await _lock.setPin('1357');
    });
    await _pumpChat(tester, _savedMessages);
    expect(find.text(_prompt), findsOneWidget);

    await tester.runAsync(
      () => _archive.setArchived(_account, _savedMessages, false),
    );
    await tester.pump();
    expect(find.text('synthetic chat'), findsOneWidget);
    await _close(tester);
  });
}
