import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/security/app_lock.dart';
import 'package:komet/core/security/archive_lock.dart';
import 'package:komet/core/storage/archived_chats_store.dart';
import 'package:komet/core/storage/chat_personal_note_store.dart';
import 'package:komet/core/storage/token_storage.dart';
import 'package:komet/frontend/widgets/chat_personal_note_dialog.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _owner = 720001;
const _other = 720002;
const _chat = 720010;
const _otherChat = 720020;
const _key = 'personal_chat_note_v1_720001_720010';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    AppLock.instance.locked.value = false;
    ArchiveLock.instance.enabled.value = false;
    ArchiveLock.instance.locked.value = false;
  });

  test(
    'private note is scoped to account and chat and not in preferences',
    () async {
      final store = ChatPersonalNoteStore(_owner, _chat, () => true);
      final saved = await store.save(
        'Synthetic private note',
        await store.load(),
      );
      expect(saved.text, 'Synthetic private note');
      expect((await store.load()).text, saved.text);
      expect(
        (await ChatPersonalNoteStore(_other, _chat, () => true).load()).text,
        isNull,
      );
      expect(
        (await ChatPersonalNoteStore(
          _owner,
          _otherChat,
          () => true,
        ).load()).text,
        isNull,
      );
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
      expect(
        await TokenStorage.readSecure(_key),
        contains('Synthetic private note'),
      );
    },
  );

  test(
    'Saved Messages notes use a valid account-scoped chat ID of zero',
    () async {
      final savedMessages = ChatPersonalNoteStore(_owner, 0, () => true);
      final ordinaryChat = ChatPersonalNoteStore(_owner, _chat, () => true);
      final anotherAccount = ChatPersonalNoteStore(_other, 0, () => true);
      final saved = await savedMessages.save(
        'Synthetic saved message note',
        await savedMessages.load(),
      );
      expect((await savedMessages.load()).text, saved.text);
      expect((await ordinaryChat.load()).text, isNull);
      expect((await anotherAccount.load()).text, isNull);
      await savedMessages.delete(saved, confirmed: true);
      expect((await savedMessages.load()).text, isNull);
      await savedMessages.save(
        'Another saved note',
        await savedMessages.load(),
      );
      await ChatPersonalNoteStore.eraseAccount(_owner);
      expect((await savedMessages.load()).text, isNull);
    },
  );

  test(
    'empty, oversized and unconfirmed deletion do not modify note',
    () async {
      final store = ChatPersonalNoteStore(_owner, _chat, () => true);
      final initial = await store.load();
      await expectLater(store.save(' ', initial), throwsFormatException);
      await expectLater(store.save('я' * 8193, initial), throwsFormatException);
      final saved = await store.save('Synthetic note', initial);
      await expectLater(
        store.delete(saved, confirmed: false),
        throwsStateError,
      );
      expect((await store.load()).text, 'Synthetic note');
      await store.delete(saved, confirmed: true);
      expect((await store.load()).text, isNull);
      expect(
        await TokenStorage.readSecure(_key),
        isNot(contains('Synthetic note')),
      );
      await expectLater(store.save('stale', initial), throwsStateError);
    },
  );

  test(
    'same-text revision changes reject stale editor and concurrent save',
    () async {
      final store = ChatPersonalNoteStore(_owner, _chat, () => true);
      final initial = await store.load();
      final saved = await store.save('Same', initial);
      final other = await store.save('Other', saved);
      final same = await store.save('Same', other);
      await expectLater(store.save('Unsafe stale', saved), throwsStateError);
      Future<bool> save(String text) async {
        try {
          await store.save(text, same);
          return true;
        } catch (_) {
          return false;
        }
      }

      expect(
        (await Future.wait([save('A'), save('B')])).where((x) => x),
        hasLength(1),
      );
    },
  );

  test(
    'scope loss and corruption fail without overwriting existing bytes',
    () async {
      var current = true;
      final store = ChatPersonalNoteStore(_owner, _chat, () => current);
      final initial = await store.load();
      current = false;
      await expectLater(store.save('Stale', initial), throwsStateError);
      current = true;
      await TokenStorage.writeSecure(_key, '{"bad":"synthetic"}');
      await expectLater(store.load(), throwsFormatException);
      await expectLater(store.save('New', initial), throwsFormatException);
      expect(await TokenStorage.readSecure(_key), '{"bad":"synthetic"}');
    },
  );

  test('removing an account erases all its note records only', () async {
    final a = ChatPersonalNoteStore(_owner, _chat, () => true);
    final b = ChatPersonalNoteStore(_owner, _otherChat, () => true);
    final c = ChatPersonalNoteStore(_other, _chat, () => true);
    await a.save('A', await a.load());
    await b.save('B', await b.load());
    await c.save('C', await c.load());
    await ChatPersonalNoteStore.eraseAccount(_owner);
    expect((await a.load()).text, isNull);
    expect((await b.load()).text, isNull);
    expect((await c.load()).text, 'C');
  });

  testWidgets(
    'note dialog saves, deletes, preserves background drafts, invalidates locks, and safely completes covered saves',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final store = ChatPersonalNoteStore(_owner, _chat, () => true);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showChatPersonalNoteDialog(context, store),
                child: const Text('Open note'),
              ),
            ),
          ),
        ),
      );
      Future<void> waitFor(Finder finder) async {
        for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(finder, findsOneWidget);
      }

      Future<void> open() async {
        await tester.tap(find.text('Open note'));
        await tester.pump();
        await waitFor(find.byType(TextField));
        await tester.pumpAndSettle();
      }

      await open();
      await tester.tap(find.text('Save note'));
      await tester.pumpAndSettle();
      expect(find.text('Enter non-empty text up to 16 KB.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Enter non-empty text up to 16 KB.'), findsNothing);
      await tester.enterText(find.byType(TextField), 'Synthetic note');
      await tester.tap(find.text('Save note'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await open();
      expect(find.text('Synthetic note'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Unsaved change');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await open();
      expect(find.text('Synthetic note'), findsOneWidget);
      AppLock.instance.locked.value = true;
      await tester.pumpAndSettle();
      expect(find.text('Synthetic note'), findsNothing);
      expect(find.text('This chat is no longer available.'), findsOneWidget);
      AppLock.instance.locked.value = false;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reload saved note'));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic note'), findsOneWidget);
      await tester.tap(find.text('Delete note'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete note'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await open();
      expect(find.text('Synthetic note'), findsNothing);
      expect(find.text('Delete note'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await _backgroundDraftScenario(tester);
      await _archiveLockScenario(tester);
      await _scopeInvalidationScenario(tester);
      await _coveredSaveScenario(tester);
      await _savedMessagesScenario(tester);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> _backgroundDraftScenario(WidgetTester tester) async {
  final store = ChatPersonalNoteStore(_owner, _chat, () => true);
  await _mountNote(tester, store);
  await tester.enterText(find.byType(TextField), 'Saved note');
  await _saveAndReopen(tester);
  await tester.enterText(find.byType(TextField), 'Draft while switching apps');

  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  await tester.pumpAndSettle();
  expect(find.byType(TextField), findsOneWidget);
  expect(find.text('Draft while switching apps'), findsOneWidget);
  expect(find.text('This chat is no longer available.'), findsNothing);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpAndSettle();
  expect(find.text('Draft while switching apps'), findsOneWidget);

  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.scheduleForcedFrame();
  await tester.pumpAndSettle();
  expect(find.byType(TextField), findsNothing);
  expect(find.text('Draft while switching apps'), findsNothing);
  expect(
    find.text('This note is hidden while the app is in the background.'),
    findsOneWidget,
  );
  expect(find.text('This chat is no longer available.'), findsNothing);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  tester.binding.scheduleForcedFrame();
  await tester.pump();
  expect(find.byType(TextField), findsNothing);
  expect(
    find.text('This note is hidden while the app is in the background.'),
    findsOneWidget,
  );
  _resume(tester);
  await tester.pumpAndSettle();

  expect(find.text('Draft while switching apps'), findsOneWidget);
  expect(find.text('Saved note'), findsNothing);
  await tester.tap(find.text('Cancel'));
  await tester.pumpAndSettle();
  await _openNote(tester);
  expect(find.text('Saved note'), findsOneWidget);

  await tester.enterText(find.byType(TextField), 'Draft while switching apps');
  await _background(tester);
  _resume(tester);
  await tester.pumpAndSettle();
  await _saveAndReopen(tester);
  expect(find.text('Draft while switching apps'), findsOneWidget);
  await tester.tap(find.text('Cancel'));
  await tester.pumpAndSettle();
}

Future<void> _archiveLockScenario(WidgetTester tester) async {
  final archive = ArchivedChatsStore.instance;
  await tester.runAsync(() async {
    await archive.setArchived(_owner, _chat, true);
    await archive.flush();
  });
  ArchiveLock.instance.enabled.value = true;
  final store = ChatPersonalNoteStore(_owner, _chat, () => true);
  await _mountNote(tester, store);
  await tester.enterText(find.byType(TextField), 'Saved note');
  await _saveAndReopen(tester);
  await tester.enterText(find.byType(TextField), 'Uncommitted secret');

  await _background(tester);
  ArchiveLock.instance.locked.value = true;
  _resume(tester);
  await tester.pumpAndSettle();
  expect(find.byType(TextField), findsNothing);
  expect(find.text('Uncommitted secret'), findsNothing);
  expect(find.text('This chat is no longer available.'), findsOneWidget);

  ArchiveLock.instance.locked.value = false;
  await tester.pumpAndSettle();
  expect(find.text('Uncommitted secret'), findsNothing);
  await tester.tap(find.text('Reload saved note'));
  await tester.pumpAndSettle();
  expect(find.text('Saved note'), findsOneWidget);

  ArchiveLock.instance.locked.value = true;
  await tester.pumpAndSettle();
  expect(find.byType(TextField), findsNothing);
  expect(find.text('Saved note'), findsNothing);
  await tester.tap(find.text('Cancel'));
  await tester.pumpAndSettle();
  ArchiveLock.instance.locked.value = false;
  ArchiveLock.instance.enabled.value = false;
  await tester.runAsync(archive.clearAll);
}

Future<void> _scopeInvalidationScenario(WidgetTester tester) async {
  await tester.runAsync(() => TokenStorage.setActiveAccount(_owner));
  final epoch = TokenStorage.accountEpoch;
  final store = ChatPersonalNoteStore(
    _owner,
    _chat,
    () =>
        TokenStorage.knownActiveAccountId == _owner &&
        TokenStorage.accountEpoch == epoch,
  );
  await _mountNote(tester, store);
  await tester.enterText(find.byType(TextField), 'Previous owner draft');

  final switchAccount = TokenStorage.setActiveAccount(_other);
  await tester.pumpAndSettle();
  await switchAccount;
  expect(find.byType(TextField), findsNothing);
  expect(find.text('Previous owner draft'), findsNothing);
  expect(find.text('This chat is no longer available.'), findsOneWidget);

  await _background(tester);
  final returnToOwner = TokenStorage.setActiveAccount(_owner);
  await tester.pump();
  await returnToOwner;
  _resume(tester);
  await tester.pumpAndSettle();
  expect(find.byType(TextField), findsNothing);
  expect(find.text('Previous owner draft'), findsNothing);
  expect(find.text('This chat is no longer available.'), findsOneWidget);
  await tester.tap(find.text('Cancel'));
  await tester.pumpAndSettle();
  await tester.runAsync(TokenStorage.clearActiveAccount);
}

Future<void> _coveredSaveScenario(WidgetTester tester) async {
  final store = _DelayedNoteStore();
  final navigator = GlobalKey<NavigatorState>();
  await _mountNote(tester, store, navigator: navigator);
  await tester.enterText(find.byType(TextField), 'Saved beneath a call');
  await tester.tap(find.text('Save note'));
  await tester.pump();
  expect(store.started.isCompleted, isTrue);
  expect(store.release.isCompleted, isFalse);

  unawaited(
    navigator.currentState!.push<void>(
      MaterialPageRoute(
        builder: (_) => const Scaffold(body: Text('Incoming call')),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.text('Incoming call'), findsOneWidget);
  store.release.complete();
  await tester.pumpAndSettle();
  expect(find.text('Incoming call'), findsOneWidget);
  expect(find.byType(AlertDialog, skipOffstage: false), findsNothing);

  navigator.currentState!.pop();
  await tester.pumpAndSettle();
  expect(find.text('Open note'), findsOneWidget);
  expect(find.byType(AlertDialog), findsNothing);
  await tester.pump(const Duration(seconds: 4));
  await tester.pumpAndSettle();
  await _openNote(tester);
  expect(find.text('Saved beneath a call'), findsOneWidget);
  await tester.tap(find.text('Cancel'));
  await tester.pumpAndSettle();
}

Future<void> _savedMessagesScenario(WidgetTester tester) async {
  final store = ChatPersonalNoteStore(_owner, 0, () => true);
  await _mountNote(tester, store);
  await tester.enterText(find.byType(TextField), 'Note in Saved Messages');
  await _saveAndReopen(tester);
  expect(find.text('Note in Saved Messages'), findsOneWidget);
  await tester.tap(find.text('Delete note'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Delete note'));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 4));
  await tester.pumpAndSettle();
  await _openNote(tester);
  expect(find.text('Note in Saved Messages'), findsNothing);
  expect(find.text('Delete note'), findsNothing);
  await tester.tap(find.text('Cancel'));
  await tester.pumpAndSettle();
}

Future<void> _saveAndReopen(WidgetTester tester) async {
  await tester.tap(find.text('Save note'));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 4));
  await tester.pumpAndSettle();
  await _openNote(tester);
}

Future<void> _mountNote(
  WidgetTester tester,
  ChatPersonalNoteStore store, {
  GlobalKey<NavigatorState>? navigator,
}) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpWidget(const SizedBox.shrink());
  FlutterSecureStorage.setMockInitialValues({});
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showChatPersonalNoteDialog(context, store),
            child: const Text('Open note'),
          ),
        ),
      ),
    ),
  );
  await _openNote(tester);
}

Future<void> _openNote(WidgetTester tester) async {
  await tester.tap(find.text('Open note'));
  await tester.pump();
  final editor = find.byType(TextField);
  for (var i = 0; i < 40 && editor.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(editor, findsOneWidget);
  await tester.pumpAndSettle();
}

Future<void> _background(WidgetTester tester) async {
  final binding = tester.binding;
  binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  await tester.pump();
  binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  await tester.pump();
}

void _resume(WidgetTester tester) {
  final binding = tester.binding;
  binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

class _DelayedNoteStore extends ChatPersonalNoteStore {
  _DelayedNoteStore() : super(_owner, _chat, () => true);

  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<ChatPersonalNoteSnapshot> save(
    String text,
    ChatPersonalNoteSnapshot expected,
  ) async {
    started.complete();
    await release.future;
    return super.save(text, expected);
  }
}
