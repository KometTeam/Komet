import 'per_chat_json_store.dart';

enum ArchivePlace { device, server }

class ArchivedChatsStore extends PerChatJsonStore<ArchivePlace> {
  ArchivedChatsStore._()
    : super(
        prefsKey: 'archived_chats',
        fromJson: (raw) => switch (raw) {
          true => ArchivePlace.device,
          _serverMark => ArchivePlace.server,
          _ => null,
        },
        toJson: (value) => switch (value) {
          ArchivePlace.device => true,
          ArchivePlace.server => _serverMark,
        },
      );

  static const String _serverMark = 'server';

  static final ArchivedChatsStore instance = ArchivedChatsStore._();

  bool isArchived(int accountId, int chatId) => read(accountId, chatId) != null;

  bool isArchivedOnServer(int accountId, int chatId) =>
      read(accountId, chatId) == ArchivePlace.server;

  Future<void> setArchived(int accountId, int chatId, bool archived) =>
      write(accountId, chatId, archived ? ArchivePlace.device : null);

  Future<void> syncServerArchive(int accountId, Set<int> chatIds) async {
    await load();
    await writeAll(accountId, {
      for (final entry in _entriesOf(accountId))
        if (entry.value == ArchivePlace.server && !chatIds.contains(entry.key))
          entry.key: null,
      for (final id in chatIds) id: ArchivePlace.server,
    });
  }

  Set<int> archivedChatIds(int accountId) => {
    for (final entry in _entriesOf(accountId)) entry.key,
  };

  Iterable<MapEntry<int, ArchivePlace>> _entriesOf(int accountId) sync* {
    if (accountId == 0) return;
    final prefix = '$accountId/';
    for (final entry in allEntries) {
      if (!entry.key.startsWith(prefix)) continue;
      final id = int.tryParse(entry.key.substring(prefix.length));
      if (id != null) yield MapEntry(id, entry.value);
    }
  }
}
