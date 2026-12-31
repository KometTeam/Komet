import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/config/app_shape.dart';
import '../../core/storage/quick_reply_store.dart';
import '../../l10n/app_localizations.dart';
import 'confirm_dialog.dart';
import 'custom_notification.dart';
import 'hint_bubble.dart';

Future<String?> showQuickRepliesDialog(
  BuildContext context,
  QuickReplyStore store,
) => showDialog<String>(
  context: context,
  builder: (_) => _QuickRepliesDialog(store: store),
);

class _QuickRepliesDialog extends StatefulWidget {
  const _QuickRepliesDialog({required this.store});
  final QuickReplyStore store;
  @override
  State<_QuickRepliesDialog> createState() => _QuickRepliesDialogState();
}

class _QuickRepliesDialogState extends State<_QuickRepliesDialog> {
  QuickReplySnapshot? _snapshot;
  bool _busy = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final loaded = await widget.store.load();
      if (!mounted) return;
      setState(() {
        _snapshot = loaded;
        _failed = false;
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _snapshot = null;
        _failed = true;
        _busy = false;
      });
    }
  }

  Future<void> _save(
    QuickReplySnapshot expected,
    List<QuickReply> items,
  ) async {
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    try {
      final result = await widget.store.save(expected, items);
      if (!mounted) return;
      setState(() {
        _snapshot = result;
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.quickRepliesError,
      );
      await _reload();
    }
  }

  Future<void> _edit([int? index]) async {
    final snapshot = _snapshot;
    if (_busy || snapshot == null || !widget.store.stillCurrent()) return;
    final item = await showDialog<QuickReply>(
      context: context,
      builder: (_) => _QuickReplyEditor(
        initial: index == null ? null : snapshot.items[index],
      ),
    );
    if (!mounted || item == null) return;
    final items = List<QuickReply>.of(snapshot.items);
    if (index == null) {
      items.add(item);
    } else {
      items[index] = item;
    }
    await _save(snapshot, items);
  }

  Future<void> _delete(int index) async {
    final snapshot = _snapshot;
    if (_busy || snapshot == null || !widget.store.stillCurrent()) return;
    final l10n = AppLocalizations.of(context)!;
    final yes = await showConfirmDialog(
      context,
      message: l10n.quickRepliesDeleteConfirm,
      confirmLabel: l10n.quickRepliesDelete,
      destructive: true,
    );
    if (!mounted || !yes) return;
    final items = List<QuickReply>.of(snapshot.items)..removeAt(index);
    await _save(snapshot, items);
  }

  Future<void> _choose(int index) async {
    final snapshot = _snapshot;
    if (_busy || snapshot == null) return;
    setState(() => _busy = true);
    try {
      final text = await widget.store.select(snapshot, index);
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route?.isCurrent != true) {
        if (route?.isActive == true) {
          setState(() => _busy = false);
        }
        return;
      }
      if (widget.store.stillCurrent()) {
        Navigator.pop(context, text);
      } else {
        setState(() {
          _failed = true;
          _busy = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route?.isActive != true) return;
      if (route?.isCurrent == true) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.quickRepliesError,
        );
      }
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final items = _snapshot?.items ?? const <QuickReply>[];
    final allowed = widget.store.stillCurrent();
    final canEdit = allowed && !_busy && !_failed;
    return AlertDialog(
      shape: AppShape.dialogBorder,
      scrollable: true,
      title: Text(l10n.quickRepliesTitle),
      content: SizedBox(
        width: 440,
        child: !allowed || _failed
            ? Text(l10n.quickRepliesError)
            : _busy && _snapshot == null
            ? const Center(
                widthFactor: 1,
                heightFactor: 1,
                child: CircularProgressIndicator(),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l10n.quickRepliesHint),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(l10n.quickRepliesEmpty),
                    ),
                  for (var index = 0; index < items.length; index++)
                    ListTile(
                      title: Text(
                        items[index].title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        items[index].text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: canEdit ? () => _choose(index) : null,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: l10n.quickRepliesEdit,
                            icon: const Icon(Symbols.edit),
                            onPressed: canEdit ? () => _edit(index) : null,
                          ),
                          IconButton(
                            tooltip: l10n.quickRepliesDelete,
                            icon: const Icon(Symbols.delete),
                            onPressed: canEdit ? () => _delete(index) : null,
                          ),
                        ],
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
        if (_failed && allowed)
          TextButton(onPressed: _reload, child: Text(l10n.quickRepliesRetry)),
        FilledButton(
          onPressed: canEdit && items.length < QuickReplyStore.maxItems
              ? () => _edit()
              : null,
          child: Text(l10n.quickRepliesAdd),
        ),
      ],
    );
  }
}

class _QuickReplyEditor extends StatefulWidget {
  const _QuickReplyEditor({required this.initial});
  final QuickReply? initial;
  @override
  State<_QuickReplyEditor> createState() => _QuickReplyEditorState();
}

class _QuickReplyEditorState extends State<_QuickReplyEditor> {
  late final _name = TextEditingController(text: widget.initial?.title);
  late final _text = TextEditingController(text: widget.initial?.text);
  final _nameKey = GlobalKey();
  final _textKey = GlobalKey();

  @override
  void dispose() {
    _name.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      shape: AppShape.dialogBorder,
      title: Text(
        widget.initial == null ? l10n.quickRepliesAdd : l10n.quickRepliesEdit,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: _nameKey,
              controller: _name,
              autofocus: true,
              decoration: InputDecoration(labelText: l10n.quickRepliesName),
            ),
            const SizedBox(height: 8),
            TextField(
              key: _textKey,
              controller: _text,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(labelText: l10n.quickRepliesText),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.chatInfoActionCancel),
        ),
        FilledButton(
          onPressed: () {
            if (!QuickReply.validTitle(_name.text)) {
              showHintBubble(
                _nameKey.currentContext!,
                l10n.quickRepliesInvalidName,
              );
              return;
            }
            if (!QuickReply.validText(_text.text)) {
              showHintBubble(
                _textKey.currentContext!,
                l10n.quickRepliesInvalidText,
              );
              return;
            }
            Navigator.pop(context, QuickReply(_name.text.trim(), _text.text));
          },
          child: Text(l10n.quickRepliesSave),
        ),
      ],
    );
  }
}
