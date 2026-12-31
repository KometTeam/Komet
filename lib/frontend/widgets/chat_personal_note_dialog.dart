import 'package:flutter/material.dart';

import '../../core/config/app_shape.dart';
import '../../core/security/app_lock.dart';
import '../../core/security/archive_lock.dart';
import '../../core/storage/archived_chats_store.dart';
import '../../core/storage/chat_personal_note_store.dart';
import '../../core/storage/token_storage.dart';
import '../../l10n/app_localizations.dart';
import 'confirm_dialog.dart';
import 'custom_notification.dart';
import 'hint_bubble.dart';

Future<void> showChatPersonalNoteDialog(
  BuildContext context,
  ChatPersonalNoteStore store,
) async {
  final updated = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ChatPersonalNoteDialog(store: store),
  );
  if (updated == true && context.mounted) {
    showCustomNotification(
      context,
      AppLocalizations.of(context)!.personalChatNoteSaved,
    );
  }
}

class _ChatPersonalNoteDialog extends StatefulWidget {
  const _ChatPersonalNoteDialog({required this.store});
  final ChatPersonalNoteStore store;
  @override
  State<_ChatPersonalNoteDialog> createState() =>
      _ChatPersonalNoteDialogState();
}

class _ChatPersonalNoteDialogState extends State<_ChatPersonalNoteDialog> {
  final _editor = TextEditingController();
  ChatPersonalNoteSnapshot? _snapshot;
  bool _busy = true;
  bool _failed = false;
  bool _backgrounded = false;
  final _editorAnchor = GlobalKey();
  int _generation = 0;
  late final AppLifecycleListener _lifecycle;
  final _accessChanges = Listenable.merge([
    AppLock.instance.locked,
    ArchiveLock.instance.enabled,
    ArchiveLock.instance.locked,
    ArchivedChatsStore.instance.revision,
    TokenStorage.accountScopeChanges,
  ]);

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _backgrounded = _isBackgrounded(state);
    _accessChanges.addListener(_accessChanged);
    _lifecycle = AppLifecycleListener(onStateChange: _lifecycleChanged);
    _load();
  }

  @override
  void dispose() {
    _accessChanges.removeListener(_accessChanged);
    _lifecycle.dispose();
    _editor.dispose();
    super.dispose();
  }

  bool get _archiveBlocked =>
      ArchiveLock.instance.enabled.value &&
      ArchiveLock.instance.locked.value &&
      ArchivedChatsStore.instance.isArchived(
        widget.store.owner,
        widget.store.chat,
      );

  bool get _allowed =>
      widget.store.stillCurrent() &&
      !AppLock.instance.locked.value &&
      !_archiveBlocked;

  void _accessChanged() {
    if (!mounted) return;
    if (!_allowed) {
      _invalidateDraft();
    } else {
      setState(() {});
    }
  }

  bool _isBackgrounded(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden || state == AppLifecycleState.paused;

  void _lifecycleChanged(AppLifecycleState state) {
    if (!mounted) return;
    final backgrounded = _isBackgrounded(state);
    if (!_allowed) {
      _backgrounded = backgrounded;
      _invalidateDraft();
    } else if (_backgrounded != backgrounded) {
      setState(() => _backgrounded = backgrounded);
    }
  }

  void _invalidateDraft() {
    if (!mounted) return;
    _generation++;
    _editor.clear();
    setState(() {
      _snapshot = null;
      _failed = true;
      _busy = false;
    });
  }

  Future<void> _load() async {
    if (!_allowed) return;
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final loaded = await widget.store.load();
      if (!mounted || !_allowed || _generation != generation) return;
      _editor.text = loaded.text ?? '';
      setState(() {
        _snapshot = loaded;
        _busy = false;
      });
    } catch (_) {
      if (!mounted || _generation != generation) return;
      setState(() {
        _failed = true;
        _busy = false;
      });
    }
  }

  Future<void> _save() async {
    final snapshot = _snapshot;
    if (_busy || snapshot == null || !_allowed || _backgrounded) return;
    final text = _editor.text;
    if (!ChatPersonalNoteStore.validText(text)) {
      final anchor = _editorAnchor.currentContext;
      if (anchor != null) {
        showHintBubble(
          anchor,
          AppLocalizations.of(context)!.personalChatNoteInvalid,
        );
      }
      return;
    }
    await _finish(() => widget.store.save(text, snapshot));
  }

  Future<void> _delete() async {
    final snapshot = _snapshot;
    if (_busy || snapshot?.text == null || !_allowed || _backgrounded) return;
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      message: l10n.personalChatNoteDeleteConfirm,
      confirmLabel: l10n.personalChatNoteDelete,
      destructive: true,
    );
    if (!mounted ||
        !confirmed ||
        !_allowed ||
        _backgrounded ||
        _snapshot != snapshot) {
      return;
    }
    await _finish(() => widget.store.delete(snapshot!, confirmed: true));
  }

  Future<void> _finish(
    Future<ChatPersonalNoteSnapshot> Function() action,
  ) async {
    final generation = ++_generation;
    setState(() {
      _busy = true;
    });
    try {
      await action();
      if (!mounted || !_allowed || _generation != generation) return;
      final route = ModalRoute.of(context);
      final navigator = route?.navigator;
      if (route == null || navigator == null || !route.isActive) return;
      if (route.isCurrent) {
        navigator.pop(true);
      } else {
        navigator.removeRoute(route, true);
      }
    } catch (_) {
      if (!mounted || _generation != generation) return;
      setState(() {
        _failed = true;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final allowed = _allowed && !_backgrounded;
    return AlertDialog(
      shape: AppShape.dialogBorder,
      scrollable: true,
      title: Text(l10n.personalChatNoteTitle),
      content: SizedBox(
        width: 440,
        child: !_allowed
            ? Text(l10n.personalChatNoteUnavailable)
            : _backgrounded
            ? Text(l10n.personalChatNoteHidden)
            : _snapshot == null && _busy
            ? const Center(
                widthFactor: 1,
                heightFactor: 1,
                child: CircularProgressIndicator(),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.personalChatNoteHint),
                  const SizedBox(height: 12),
                  if (_snapshot != null)
                    TextField(
                      key: _editorAnchor,
                      controller: _editor,
                      minLines: 3,
                      maxLines: 8,
                      enabled: !_busy && !_failed,
                      decoration: InputDecoration(
                        labelText: l10n.personalChatNoteText,
                      ),
                    ),
                  if (_failed)
                    Text(
                      l10n.personalChatNoteError,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.chatInfoActionCancel),
        ),
        if (allowed && _failed)
          TextButton(
            onPressed: _load,
            child: Text(l10n.personalChatNoteReload),
          ),
        if (allowed && _snapshot?.text != null)
          TextButton(
            onPressed: _busy || _failed ? null : _delete,
            child: Text(l10n.personalChatNoteDelete),
          ),
        FilledButton(
          onPressed: allowed && _snapshot != null && !_busy && !_failed
              ? _save
              : null,
          child: Text(l10n.personalChatNoteSave),
        ),
      ],
    );
  }
}
