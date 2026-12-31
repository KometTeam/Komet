import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/config/app_shape.dart';
import '../../core/security/app_lock.dart';
import '../../core/security/archive_lock.dart';
import '../../core/storage/archived_chats_store.dart';
import '../../core/storage/token_storage.dart';
import 'hint_bubble.dart';
import 'custom_notification.dart';
import 'message_actions_overlay.dart';
import '../../core/storage/chat_bookmark_store.dart';
import '../../backend/modules/messages.dart';
import '../../l10n/app_localizations.dart';

bool bookmarkScopeOpen(int owner, int chat) =>
    !AppLock.instance.locked.value &&
    !(ArchiveLock.instance.enabled.value &&
        ArchiveLock.instance.locked.value &&
        ArchivedChatsStore.instance.isArchived(owner, chat));

final bookmarkScopeChanges = Listenable.merge([
  AppLock.instance.locked,
  ArchiveLock.instance.enabled,
  ArchiveLock.instance.locked,
  ArchivedChatsStore.instance.revision,
  TokenStorage.accountScopeChanges,
]);

Future<MessageActionItem?> loadChatBookmarkAction(
  BuildContext context,
  ChatBookmarkStore store,
  ChatBookmark ref,
) async {
  bool current() =>
      context.mounted &&
      store.stillCurrent() &&
      bookmarkScopeOpen(store.owner, store.chat);

  if (!ref.valid || ref.chat != store.chat || !current()) return null;
  try {
    final saved = (await store.list()).contains(ref);
    if (!context.mounted || !current()) return null;
    final l10n = AppLocalizations.of(context)!;
    Future<void> update() async {
      if (!current()) return;
      try {
        await store.setSaved(ref, !saved);
        if (context.mounted && current()) {
          showCustomNotification(
            context,
            saved ? l10n.localBookmarksRemoved : l10n.localBookmarksSaved,
          );
        }
      } catch (_) {
        if (context.mounted && current()) {
          showCustomNotification(context, l10n.localBookmarksError);
        }
      }
    }

    return MessageActionItem(
      saved ? Symbols.bookmark_remove : Symbols.bookmark_add,
      saved ? l10n.localBookmarksRemove : l10n.localBookmarksAdd,
      () => unawaited(update()),
    );
  } catch (_) {
    return null;
  }
}

Future<ChatBookmark?> showChatBookmarksDialog(
  BuildContext context,
  ChatBookmarkStore store, {
  required bool hidePreview,
}) => showDialog<ChatBookmark>(
  context: context,
  builder: (_) => _ChatBookmarksDialog(store: store, hidePreview: hidePreview),
);

class _ChatBookmarksDialog extends StatefulWidget {
  const _ChatBookmarksDialog({required this.store, required this.hidePreview});
  final ChatBookmarkStore store;
  final bool hidePreview;
  @override
  State<_ChatBookmarksDialog> createState() => _ChatBookmarksDialogState();
}

class _ChatBookmarksDialogState extends State<_ChatBookmarksDialog> {
  List<ChatBookmark> _refs = const [];
  Map<ChatBookmark, CachedMessage> _available = const {};
  bool _busy = true;
  bool _failed = false;
  int _generation = 0;
  bool _revoked = false;
  bool get _current =>
      !_revoked &&
      widget.store.stillCurrent() &&
      bookmarkScopeOpen(widget.store.owner, widget.store.chat);

  @override
  void initState() {
    super.initState();
    bookmarkScopeChanges.addListener(_scopeChanged);
    _reload();
  }

  @override
  void dispose() {
    bookmarkScopeChanges.removeListener(_scopeChanged);
    super.dispose();
  }

  void _scopeChanged() {
    if (!mounted || _current || _revoked) return;
    _generation++;
    setState(() {
      _revoked = true;
      _refs = const [];
      _available = const {};
      _busy = false;
      _failed = true;
    });
  }

  Future<void> _reload() async {
    if (!mounted || !_current) return;
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final refs = await widget.store.list();
      final available = await widget.store.availableAll(refs);
      if (!mounted || !_current || _generation != generation) return;
      setState(() {
        _refs = refs;
        _available = available;
        _busy = false;
      });
    } catch (_) {
      if (!mounted || _generation != generation) return;
      setState(() {
        _refs = const [];
        _available = const {};
        _busy = false;
        _failed = true;
      });
    }
  }

  Future<void> _remove(ChatBookmark ref, BuildContext anchor) async {
    if (_busy || !_current) return;
    final generation = ++_generation;
    setState(() => _busy = true);
    try {
      await widget.store.setSaved(ref, false);
      if (mounted && _current && _generation == generation) await _reload();
    } catch (_) {
      if (!mounted || _generation != generation) return;
      setState(() => _busy = false);
      if (anchor.mounted) {
        showHintBubble(
          anchor,
          AppLocalizations.of(context)!.localBookmarksError,
        );
      } else {
        setState(() => _failed = true);
      }
    }
  }

  Future<void> _choose(ChatBookmark ref) async {
    if (_busy || !_current) return;
    final generation = ++_generation;
    setState(() => _busy = true);
    try {
      final refs = await widget.store.list();
      if (!refs.contains(ref) || await widget.store.available(ref) == null) {
        if (mounted && _current && _generation == generation) await _reload();
        return;
      }
      if (mounted &&
          _current &&
          _generation == generation &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, ref);
      }
    } catch (_) {
      if (mounted && _generation == generation) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final current = _current;
    return AlertDialog(
      shape: AppShape.dialogBorder,
      title: Text(l10n.localBookmarksTitle),
      content: SizedBox(
        width: 440,
        height: MediaQuery.sizeOf(context).height * .45,
        child: !current || _failed
            ? Center(child: Text(l10n.localBookmarksError))
            : _busy && _refs.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : _refs.isEmpty
            ? Center(child: Text(l10n.localBookmarksEmpty))
            : ListView.builder(
                itemCount: _refs.length,
                itemBuilder: (context, index) {
                  final ref = _refs[index];
                  final message = _available[ref];
                  final date = DateTime.fromMillisecondsSinceEpoch(ref.time);
                  final material = MaterialLocalizations.of(context);
                  final stamp =
                      '${material.formatCompactDate(date)} · ${material.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
                  final preview = message == null
                      ? l10n.localBookmarksUnavailable
                      : !widget.hidePreview &&
                            message.e2ee == CachedMessage.e2eeNone &&
                            (message.text?.trim().isNotEmpty ?? false)
                      ? message.text!
                      : l10n.localBookmarksMessage;
                  return ListTile(
                    title: Text(stamp),
                    subtitle: Text(
                      preview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: message == null || _busy ? null : () => _choose(ref),
                    trailing: Builder(
                      builder: (anchor) => IconButton(
                        tooltip: l10n.localBookmarksRemove,
                        icon: const Icon(Icons.delete_outline),
                        onPressed: _busy ? null : () => _remove(ref, anchor),
                      ),
                    ),
                  );
                },
              ),
      ),
      actions: [
        if (_failed && current)
          TextButton(onPressed: _reload, child: Text(l10n.localBookmarksRetry)),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.chatInfoActionCancel),
        ),
      ],
    );
  }
}
