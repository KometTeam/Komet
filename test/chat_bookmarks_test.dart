import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/core/protocol/opcode_map.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/core/security/app_lock.dart';
import 'package:komet/core/security/archive_lock.dart';
import 'package:komet/core/storage/archived_chats_store.dart';
import 'package:komet/core/storage/token_storage.dart';
import 'package:komet/frontend/screens/lock/archive_gate.dart';
import 'package:komet/frontend/screens/chats/chat/view/message_row_widgets.dart';
import 'package:komet/backend/modules/chats.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/core/storage/chat_bookmark_store.dart';
import 'package:komet/frontend/widgets/chat_bookmarks_dialog.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:komet/main.dart' show accountModule;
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

class _DepartureApi extends Api {
  _DepartureApi({this.fail = false, this.onSend});
  final bool fail;
  final Future<void> Function()? onSend;
  final List<int> opcodes = [];

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    beforeSend?.call();
    opcodes.add(opcode);
    if (fail) throw PacketError('Synthetic failure');
    await onSend?.call();
    return Packet(cmd: CmdType.ok, opcode: opcode, payload: {});
  }
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsOneWidget);
}

Widget _bookmarkApp(ChatBookmarkStore store, {bool guarded = false}) {
  final child = Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          await showChatBookmarksDialog(context, store, hidePreview: false);
        },
        child: const Text('Open bookmarks'),
      ),
    ),
  );
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: guarded
        ? ArchivedChatGate(
            chatId: store.chat,
            accountId: store.owner,
            onBack: () {},
            builder: (_) => child,
          )
        : child,
  );
}

const _owner = 730001;
const _other = 730002;
const _chat = 730010;
const _otherChat = 730020;
const _time = 1730000000000;
const _first = ChatBookmark(_chat, '1', _time);
const _second = ChatBookmark(_chat, '2', _time + 1);
const _another = ChatBookmark(_otherChat, '3', _time);

CachedMessage _message(
  String id,
  int time,
  String text, {
  int owner = _owner,
  int chat = _chat,
  bool deleted = false,
  int encrypted = 0,
  String status = 'sent',
}) => CachedMessage(
  id: id,
  accountId: owner,
  chatId: chat,
  senderId: 730030,
  text: text,
  time: time,
  status: status,
  deleted: deleted,
  e2ee: encrypted,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    accountModule.doubleTapReaction.value;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await TokenStorage.setActiveAccount(_owner);
    await ArchivedChatsStore.instance.clearAll();
    await ArchiveLock.instance.load();
    addTearDown(() async {
      await ArchiveLock.instance.disable();
      await ArchivedChatsStore.instance.clearAll();
      await TokenStorage.clearActiveAccount();
    });
    final directory = Directory.systemTemp.createTempSync(
      'synthetic_chat_bookmarks',
    );
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    addTearDown(() async {
      await AppDatabase.close();
      directory.deleteSync(recursive: true);
    });
    await AppDatabase.init();
    for (final account in [_owner, _other]) {
      await AppDatabase.saveProfile(ProfileData.stub(account));
      for (final chat in [0, _chat, _otherChat]) {
        await chats.cacheServerChat({
          'id': chat,
          'type': 'CHAT',
          'title': 'Synthetic chat',
          'status': 'ACTIVE',
          'participants': {'$account': 0},
        }, account);
      }
    }
    await AppDatabase.saveMessages([
      _message('1', _time, 'Synthetic first').toDbRow(),
      _message('2', _time + 1, 'Synthetic second', encrypted: 1).toDbRow(),
      _message('3', _time, 'Other chat', chat: _otherChat).toDbRow(),
      _message('1', _time, 'Other account', owner: _other).toDbRow(),
      _message('4', _time, 'Deleted', deleted: true).toDbRow(),
      _message('5', _time, 'Pending', status: 'pending').toDbRow(),
      _message('6', _time, 'Saved Messages example', chat: 0).toDbRow(),
    ]);
  });

  test(
    'references only, distinct account and chat scopes, idempotent add and remove',
    () async {
      final store = ChatBookmarkStore(_owner, _chat, () => true);
      final otherChat = ChatBookmarkStore(_owner, _otherChat, () => true);
      final other = ChatBookmarkStore(_other, _chat, () => true);
      await Future.wait([
        store.setSaved(_first, true),
        otherChat.setSaved(_another, true),
        store.setSaved(_second, true),
      ]);
      await store.setSaved(_first, true);
      expect(await store.list(), [_second, _first]);
      expect(await otherChat.list(), [_another]);
      expect(await other.list(), isEmpty);
      final raw = await AppDatabase.getSyncValue(_owner, ChatBookmarkStore.key);
      expect(raw, isNot(contains('Synthetic first')));
      expect(raw, isNot(contains('Synthetic second')));
      await store.setSaved(_first, false);
      expect(await store.list(), [_second]);
      expect(await otherChat.list(), [_another]);
    },
  );

  test(
    'a bookmark cannot open deleted, changed, foreign or unavailable messages',
    () async {
      final store = ChatBookmarkStore(_owner, _chat, () => true);
      await store.setSaved(_first, true);
      expect((await store.available(_first))?.text, 'Synthetic first');
      await AppDatabase.saveMessages([
        _message('1', _time, 'Synthetic first', deleted: true).toDbRow(),
      ]);
      expect(await store.available(_first), isNull);
      expect(await store.availableAll([_first]), isEmpty);
      await AppDatabase.saveMessages([
        _message('1', _time + 200, 'Changed').toDbRow(),
      ]);
      expect(await store.available(_first), isNull);
      expect(await store.available(_another), isNull);
      await expectLater(
        store.setSaved(const ChatBookmark(_chat, '4', _time), true),
        throwsStateError,
      );
      await expectLater(
        store.setSaved(const ChatBookmark(_chat, '5', _time), true),
        throwsStateError,
      );
      await expectLater(
        store.setSaved(const ChatBookmark(_chat, '01', _time), true),
        throwsStateError,
      );
      expect(await store.list(), [_first]);
    },
  );

  test('scope loss and corrupt data never overwrite bookmarks', () async {
    var current = true;
    final store = ChatBookmarkStore(_owner, _chat, () => current);
    current = false;
    await expectLater(store.setSaved(_first, true), throwsStateError);
    current = true;
    await AppDatabase.setSyncValue(
      _owner,
      ChatBookmarkStore.key,
      'corrupt synthetic',
    );
    await expectLater(store.list(), throwsFormatException);
    await expectLater(store.setSaved(_first, true), throwsFormatException);
    expect(
      await AppDatabase.getSyncValue(_owner, ChatBookmarkStore.key),
      'corrupt synthetic',
    );
  });

  test('removing the account removes local bookmark references', () async {
    final store = ChatBookmarkStore(_owner, _chat, () => true);
    await store.setSaved(_first, true);
    await AppDatabase.deleteAccount(_owner);
    expect(
      await AppDatabase.getSyncValue(_owner, ChatBookmarkStore.key),
      isNull,
    );
  });

  test(
    'confirmed chat deletion frees the account cap but cache clearing does not',
    () async {
      final refs = [
        for (var id = 1; id <= ChatBookmarkStore.limit; id++)
          {'chat': _chat, 'id': '$id', 'time': _time},
      ];
      await AppDatabase.setSyncValue(
        _owner,
        ChatBookmarkStore.key,
        jsonEncode({'version': 1, 'owner': _owner, 'refs': refs}),
      );
      final store = ChatBookmarkStore(_owner, _chat, () => true);
      final otherAccount = ChatBookmarkStore(_other, _chat, () => true);
      final otherChat = ChatBookmarkStore(_owner, _otherChat, () => true);
      await otherAccount.setSaved(_first, true);
      await expectLater(otherChat.setSaved(_another, true), throwsStateError);
      await AppDatabase.clearChatsCache(_owner);
      expect(await store.list(), hasLength(ChatBookmarkStore.limit));

      final failedApi = _DepartureApi(fail: true);
      expect(
        await chats.deleteChat(
          failedApi,
          chatId: _chat,
          lastEventTime: _time,
          forAll: false,
        ),
        isNotNull,
      );
      expect(await store.list(), hasLength(ChatBookmarkStore.limit));

      final api = _DepartureApi();
      expect(
        await chats.deleteChat(
          api,
          chatId: _chat,
          lastEventTime: _time,
          forAll: false,
        ),
        isNull,
      );
      expect(api.opcodes, [Opcode.chatDelete]);
      expect(await store.list(), isEmpty);
      expect(await otherAccount.list(), [_first]);
      await chats.cacheServerChat({
        'id': _otherChat,
        'type': 'CHAT',
        'title': 'Synthetic chat',
        'status': 'ACTIVE',
        'participants': {'$_owner': 0},
      }, _owner);
      await AppDatabase.saveMessages([
        _message('3', _time, 'Other chat', chat: _otherChat).toDbRow(),
      ]);
      await otherChat.setSaved(_another, true);
      expect(await otherChat.list(), [_another]);
    },
  );

  test('confirmed departure removes only references to that chat', () async {
    final store = ChatBookmarkStore(_owner, _chat, () => true);
    final otherChat = ChatBookmarkStore(_owner, _otherChat, () => true);
    final otherAccount = ChatBookmarkStore(_other, _chat, () => true);
    await store.setSaved(_first, true);
    await otherChat.setSaved(_another, true);
    await otherAccount.setSaved(_first, true);
    expect(
      await chats.leaveChat(_DepartureApi(fail: true), chatId: _chat),
      isFalse,
    );
    expect(await store.list(), [_first]);
    final api = _DepartureApi();
    expect(await chats.leaveChat(api, chatId: _chat), isTrue);
    expect(api.opcodes, [Opcode.chatLeave]);
    expect(await store.list(), isEmpty);
    expect(await otherChat.list(), [_another]);
    expect(await otherAccount.list(), [_first]);
  });

  test(
    'a departure response after account switch cannot delete either scope',
    () async {
      final store = ChatBookmarkStore(_owner, _chat, () => true);
      final otherAccount = ChatBookmarkStore(_other, _chat, () => true);
      await store.setSaved(_first, true);
      await otherAccount.setSaved(_first, true);
      final api = _DepartureApi(
        onSend: () => TokenStorage.setActiveAccount(_other),
      );
      expect(
        await chats.deleteChat(
          api,
          chatId: _chat,
          lastEventTime: _time,
          forAll: false,
        ),
        isNull,
      );
      expect(await store.list(), [_first]);
      expect(await otherAccount.list(), [_first]);
      expect(await store.available(_first), isNotNull);
      expect(await otherAccount.available(_first), isNotNull);
    },
  );

  testWidgets('Saved Messages accepts and displays bookmarks for chat zero', (
    tester,
  ) async {
    const ref = ChatBookmark(0, '6', _time);
    final store = ChatBookmarkStore(_owner, 0, () => true);
    await tester.runAsync(() async {
      expect(ref.valid, isTrue);
      await store.setSaved(ref, true);
      expect(await store.list(), [ref]);
      expect((await store.available(ref))?.text, 'Saved Messages example');
      expect(await ChatBookmarkStore(_other, 0, () => true).list(), isEmpty);
    });
    await tester.pumpWidget(_bookmarkApp(store));
    await tester.tap(find.text('Open bookmarks'));
    await tester.pump();
    await _waitFor(tester, find.text('Saved Messages example'));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'archive relock clears bookmark plaintext while app lock is disabled',
    (tester) async {
      final archive = ArchiveLock.instance;
      final store = ChatBookmarkStore(_owner, _chat, () => true);
      await tester.runAsync(() async {
        await store.setSaved(_first, true);
        await ArchivedChatsStore.instance.setArchived(_owner, _chat, true);
        await archive.setPin('1357');
        await archive.unlock('1357');
      });
      expect(AppLock.instance.enabled.value, isFalse);
      expect(AppLock.instance.locked.value, isFalse);
      await tester.pumpWidget(_bookmarkApp(store, guarded: true));
      await tester.tap(find.text('Open bookmarks'));
      await tester.pump();
      await _waitFor(tester, find.text('Synthetic first'));
      await tester.runAsync(() async {
        await archive.setRelockMinutes(0);
        archive.onLifecycle(AppLifecycleState.paused, external: false);
        archive.onLifecycle(AppLifecycleState.resumed, external: false);
      });
      await tester.pumpAndSettle();
      expect(archive.locked.value, isTrue);
      expect(find.text('Synthetic first'), findsNothing);
      expect(
        find.byType(ArchiveLockPanel, skipOffstage: false),
        findsOneWidget,
      );
      expect(find.byTooltip('Remove bookmark'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('owner change revokes an already visible bookmark dialog', (
    tester,
  ) async {
    final epoch = TokenStorage.accountEpoch;
    final store = ChatBookmarkStore(
      _owner,
      _chat,
      () =>
          TokenStorage.accountEpoch == epoch &&
          TokenStorage.knownActiveAccountId == _owner,
    );
    await tester.runAsync(() => store.setSaved(_first, true));
    await tester.pumpWidget(_bookmarkApp(store));
    await tester.tap(find.text('Open bookmarks'));
    await tester.pump();
    await _waitFor(tester, find.text('Synthetic first'));
    await tester.runAsync(() async {
      await TokenStorage.setActiveAccount(_other);
      await TokenStorage.setActiveAccount(_owner);
    });
    await tester.pumpAndSettle();
    expect(find.text('Synthetic first'), findsNothing);
    expect(find.byTooltip('Remove bookmark'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'dialog selects live message, hides encrypted text and removes unavailable reference',
    (tester) async {
      final store = ChatBookmarkStore(_owner, _chat, () => true);
      await tester.runAsync(() async {
        await store.setSaved(_first, true);
        await store.setSaved(_second, true);
      });
      ChatBookmark? selected;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selected = await showChatBookmarksDialog(
                    context,
                    store,
                    hidePreview: false,
                  );
                },
                child: const Text('Open bookmarks'),
              ),
            ),
          ),
        ),
      );
      Future<void> waitFor(Finder finder) async {
        for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(finder, findsOneWidget);
      }

      await tester.tap(find.text('Open bookmarks'));
      await tester.pump();
      await waitFor(find.text('Synthetic first'));
      expect(find.text('Synthetic second'), findsNothing);
      expect(find.text('Bookmarked message'), findsOneWidget);
      await tester.tap(find.text('Synthetic first'));
      await tester.pump();
      for (var i = 0; i < 40 && selected == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(selected, _first);
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => AppDatabase.saveMessages([
          _message('1', _time, 'Deleted', deleted: true).toDbRow(),
        ]),
      );
      await tester.tap(find.text('Open bookmarks'));
      await tester.pump();
      await waitFor(find.text('Message is not available in the local cache'));
      await tester.pumpAndSettle();
      final tile = find.ancestor(
        of: find.text('Message is not available in the local cache'),
        matching: find.byType(ListTile),
      );
      await tester.tap(
        find.descendant(of: tile, matching: find.byTooltip('Remove bookmark')),
      );
      await tester.pump();
      for (
        var i = 0;
        i < 40 &&
            find
                .text('Message is not available in the local cache')
                .evaluate()
                .isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        find.text('Message is not available in the local cache'),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('message menu reads live bookmark state and adds or removes it', (
    tester,
  ) async {
    final store = ChatBookmarkStore(_owner, _chat, () => true);
    final selected = ValueNotifier<Set<String>>(const {});
    addTearDown(selected.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => SizedBox(
                width: 340,
                child: SelectableMessageRow(
                  message: _message('1', _time, 'Synthetic first'),
                  outgoing: false,
                  selectedIds: selected,
                  selectionAnim: kAlwaysDismissedAnimation,
                  isSelectionActive: () => false,
                  onToggleSelection: () {},
                  onEnterSelection: () {},
                  onStartTextSelection: (_, _, _) {},
                  onDragTextSelection: (_) {},
                  onDelete: () {},
                  isPinned: () => false,
                  loadExtraAction: () =>
                      loadChatBookmarkAction(context, store, _first),
                  extraActionScopeChanges: bookmarkScopeChanges,
                  child: const SizedBox(
                    height: 72,
                    child: Center(child: Text('Bookmark source row')),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    Future<void> openMenu(String label, {bool desktop = false}) async {
      await tester.tap(
        find.text('Bookmark source row'),
        kind: desktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
        buttons: desktop ? kSecondaryMouseButton : kPrimaryButton,
      );
      await tester.pump(const Duration(milliseconds: 250));
      await _waitFor(tester, find.text(label));
      await tester.pump(const Duration(milliseconds: 350));
    }

    await openMenu('Add to local bookmarks');
    expect(find.text('Remove bookmark'), findsNothing);
    await tester.tap(find.text('Add to local bookmarks'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await _waitFor(tester, find.text('Saved in local bookmarks'));
    expect(await tester.runAsync(store.list), [_first]);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await openMenu('Remove bookmark');
    expect(find.text('Add to local bookmarks'), findsNothing);
    await tester.tap(find.text('Remove bookmark'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await _waitFor(tester, find.text('Bookmark removed'));
    expect(await tester.runAsync(store.list), isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.runAsync(() => store.setSaved(_first, true));
    await openMenu('Remove bookmark', desktop: true);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
