import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/backend/api.dart';
import 'package:komet/backend/models/chat_folder.dart';
import 'package:komet/backend/modules/folders.dart';
import 'package:komet/core/protocol/opcode_map.dart';
import 'package:komet/core/protocol/packet.dart';
import 'package:komet/core/storage/app_database.dart';
import 'package:komet/core/storage/archived_chats_store.dart';
import 'package:komet/core/storage/token_storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _account = 900001;
const _archiveId = FoldersModule.archiveFolderId;

class _SyntheticPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String directory;

  _SyntheticPathProvider(this.directory);

  @override
  Future<String?> getApplicationSupportPath() async => directory;

  @override
  Future<String?> getTemporaryPath() async => directory;
}

class _FolderServer extends Api {
  final requests = <(int, Map<dynamic, dynamic>)>[];
  Map<String, dynamic>? archive;
  bool offline = false;
  Future<void> Function()? afterFetch;

  Iterable<Map<dynamic, dynamic>> get updates =>
      requests.where((r) => r.$1 == Opcode.foldersUpdate).map((r) => r.$2);

  @override
  Future<Packet> sendRequest(
    int opcode,
    Map<dynamic, dynamic> payload, {
    bool silent = false,
    void Function()? beforeSend,
  }) async {
    if (offline) throw StateError('offline');
    beforeSend?.call();
    requests.add((opcode, payload));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final Object answer;
    if (opcode == Opcode.foldersUpdate) {
      final folder = Map<String, dynamic>.from(payload);
      archive = folder;
      answer = {'folderSync': requests.length, 'folder': folder};
    } else {
      answer = {
        'folders': [?archive],
      };
      await afterFetch?.call();
    }
    return Packet(cmd: CmdType.ok, opcode: opcode, payload: answer);
  }
}

Map<String, dynamic> _archive(List<int> include, {List<int>? favorites}) => {
  'id': _archiveId,
  'title': _archiveId,
  'include': include,
  'favorites': ?favorites,
  'options': [0, 1, 2, 6, 3, 5],
};

Map<String, dynamic> _folder(String id) => {
  'id': id,
  'title': id,
  'filters': [FolderFilter.chat],
};

void main() {
  late Directory directory;
  late _FolderServer server;
  final store = ArchivedChatsStore.instance;

  Future<void> receive(
    List<Map<String, dynamic>> folders, {
    List<String>? order,
    bool replace = true,
  }) => FoldersModule.applyPayload(_account, {
    'folders': folders,
    'foldersOrder': ?order,
  }, replace: replace);

  Future<List<String>> tabs() async => [
    for (final folder in await FoldersModule.loadFolders(_account)) folder.id,
  ];

  Future<void> setArchived(List<int> ids, bool archived) =>
      FoldersModule.setChatsArchived(server, _account, ids, archived: archived);

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('komet_archive_folder_');
    PathProviderPlatform.instance = _SyntheticPathProvider(directory.path);
    SharedPreferences.setMockInitialValues({});
    await AppDatabase.init();
    for (final id in const [_account, _account + 1]) {
      await AppDatabase.saveProfile(
        ProfileData(
          id: id,
          firstName: 'Synthetic owner',
          phone: 100000,
          country: 'ZZ',
          accountStatus: 0,
          updateTime: 1,
        ),
      );
    }
  });

  tearDownAll(() async {
    await AppDatabase.close();
    await directory.delete(recursive: true);
  });

  setUp(() async {
    server = _FolderServer();
    await TokenStorage.setActiveAccount(_account);
    await store.clearAll();
    await receive(const []);
  });

  group('the archive folder from the server', () {
    test('is not a tab and fills the archive', () async {
      await receive([
        _folder(FoldersModule.allChatsFolderId),
        _archive([11, -22]),
        _folder('synthetic-work'),
      ]);

      expect(await tabs(), [FoldersModule.allChatsFolderId, 'synthetic-work']);
      expect(store.archivedChatIds(_account), {11, -22});
    });

    test('any folder marked as hidden is not a tab', () async {
      await receive([
        {
          ..._folder('synthetic-service'),
          'options': [FolderOption.hidden],
        },
        _folder('synthetic-work'),
      ]);

      expect(await tabs(), ['synthetic-work']);
    });

    test('stays out of the order Komet sends back', () async {
      await receive(
        [
          _archive([11]),
          _folder('synthetic-a'),
          _folder('synthetic-b'),
        ],
        order: ['synthetic-b', 'synthetic-a'],
      );

      expect(await FoldersModule.loadFoldersOrder(_account), [
        'synthetic-b',
        'synthetic-a',
      ]);
    });

    test('survives an order that does not mention it', () async {
      await receive([
        _archive([11]),
        _folder('synthetic-a'),
      ]);
      await receive(const [], order: ['synthetic-a'], replace: false);

      expect(store.archivedChatIds(_account), {11});
    });

    test('a chat returned elsewhere leaves the archive here', () async {
      await receive([
        _archive([11, 12]),
      ]);
      await receive([
        _archive([12]),
      ], replace: false);

      expect(store.archivedChatIds(_account), {12});
    });

    test('chats archived on this device before stay archived', () async {
      await store.setArchived(_account, 7, true);
      await receive([
        _archive([11]),
      ]);
      await receive(const []);

      expect(store.archivedChatIds(_account), {7});
    });

    test('does not touch the archive of another account', () async {
      await store.syncServerArchive(_account + 1, {5});
      await receive([
        _archive([11]),
      ]);

      expect(store.archivedChatIds(_account + 1), {5});
    });
  });

  group('archiving', () {
    test('creates the folder the way the official client does', () async {
      await setArchived([-43, 7], true);

      expect(server.updates.single, {
        'id': _archiveId,
        'title': _archiveId,
        'include': [-43, 7],
        'options': [0, 1, 2, 6],
      });
      expect(store.archivedChatIds(_account), {-43, 7});
      expect(await tabs(), isEmpty);
    });

    test(
      'adds to what the server holds now, keeping pins and options',
      () async {
        server.archive = _archive([7, 8], favorites: [8]);

        await setArchived([9, 7], true);

        expect(server.updates.single, {
          'id': _archiveId,
          'title': _archiveId,
          'include': [7, 8, 9],
          'options': [0, 1, 2, 6, 3, 5],
          'favorites': [8],
        });
        expect(store.archivedChatIds(_account), {7, 8, 9});
      },
    );

    test('sends nothing when the chat is already there', () async {
      server.archive = _archive([7]);

      await setArchived([7], true);

      expect(server.updates, isEmpty);
      expect(store.archivedChatIds(_account), {7});
    });

    test('returning a chat drops it from the folder and its pins', () async {
      server.archive = _archive([7, 9], favorites: [7]);
      await receive([server.archive!]);

      await setArchived([7], false);

      expect(server.updates.single, {
        'id': _archiveId,
        'title': _archiveId,
        'include': [9],
        'options': [0, 1, 2, 6, 3, 5],
      });
      expect(store.archivedChatIds(_account), {9});
    });

    test('an undo right after archiving does not lose either change', () async {
      server.archive = _archive([1]);

      await Future.wait([
        setArchived([2], true),
        setArchived([3], true),
        setArchived([2], false),
      ]);

      expect(server.archive!['include'], [1, 3]);
      expect(store.archivedChatIds(_account), {1, 3});
    });

    test(
      'a failed request changes nothing and does not block the next',
      () async {
        server.offline = true;
        await expectLater(setArchived([7], true), throwsStateError);
        expect(store.archivedChatIds(_account), isEmpty);

        server.offline = false;
        await setArchived([7], true);
        expect(store.archivedChatIds(_account), {7});
      },
    );

    test(
      'an undo after switching accounts leaves the other archive alone',
      () async {
        await setArchived([7], true);
        server.archive = _archive([7, 50]);
        server.requests.clear();
        await TokenStorage.setActiveAccount(_account + 1);

        await expectLater(setArchived([7], false), throwsStateError);
        await expectLater(setArchived([8], true), throwsStateError);

        expect(server.requests, isEmpty);
        expect(server.archive!['include'], [7, 50]);
        expect(store.archivedChatIds(_account), {7});
      },
    );

    test(
      'switching accounts halfway stops before the change is sent',
      () async {
        server.archive = _archive([7]);
        server.afterFetch = () => TokenStorage.setActiveAccount(_account + 1);

        await expectLater(setArchived([8], true), throwsStateError);

        expect(server.updates, isEmpty);
        expect(store.archivedChatIds(_account), {7});
      },
    );

    test(
      'a chat archived only on this device returns without the server',
      () async {
        await store.setArchived(_account, 7, true);
        server.offline = true;

        await setArchived([7], false);

        expect(store.archivedChatIds(_account), isEmpty);
      },
    );

    test('saved messages are archived on this device only', () async {
      await setArchived([0, 7], true);

      expect(server.updates.single['include'], [7]);
      expect(store.archivedChatIds(_account), {0, 7});

      await setArchived([0], false);
      expect(server.updates, hasLength(1));
      expect(store.archivedChatIds(_account), {7});
    });
  });
}
