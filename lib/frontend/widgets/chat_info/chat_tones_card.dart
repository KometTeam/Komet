import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/notifications/tone_picker.dart';
import '../../../core/storage/chat_tones_store.dart';
import '../../../l10n/app_localizations.dart';
import '../glossy_pill.dart';

class ChatTonesCard extends StatefulWidget {
  const ChatTonesCard({
    super.key,
    required this.accountId,
    required this.chatId,
    required this.allowCall,
    this.store,
    this.picker,
  });

  final int accountId;
  final int chatId;
  final bool allowCall;
  final ChatTonesStore? store;
  final TonePicker? picker;

  @override
  State<ChatTonesCard> createState() => _ChatTonesCardState();
}

class _ChatTonesCardState extends State<ChatTonesCard> {
  final Map<String, Future<String?>> _titles = {};
  bool _picking = false;

  ChatTonesStore get _store => widget.store ?? ChatTonesStore.instance;

  TonePicker get _picker => widget.picker ?? TonePicker.instance;

  @override
  void initState() {
    super.initState();
    _store.revision.addListener(_onChanged);
    unawaited(_store.load().then((_) => _onChanged()));
  }

  @override
  void dispose() {
    _store.revision.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _pick(ToneKind kind, String? current, String label) async {
    if (_picking) return;
    _picking = true;
    try {
      final pick = await _picker.pick(kind, current: current, title: label);
      final uri = switch (pick) {
        TonePicked(:final uri) => uri,
        ToneDefault() => null,
        ToneCancelled() => current,
      };
      if (uri == current) return;
      await _set(kind, uri);
    } finally {
      _picking = false;
    }
  }

  Future<void> _set(ToneKind kind, String? uri) => switch (kind) {
    ToneKind.message => _store.setMessageTone(
      widget.accountId,
      widget.chatId,
      uri,
    ),
    ToneKind.call => _store.setCallTone(widget.accountId, widget.chatId, uri),
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final tones = _store.isLoaded
        ? _store.tonesOf(widget.accountId, widget.chatId)
        : ChatTones.none;
    return GlossyPill(
      color: cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(14),
      padding: const EdgeInsets.symmetric(vertical: 4),
      depth: 6,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                l10n.chatTonesTitle,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              ),
            ),
            _row(
              cs,
              l10n,
              kind: ToneKind.message,
              icon: Symbols.music_note,
              label: l10n.chatTonesMessage,
              uri: tones.message,
            ),
            if (widget.allowCall)
              _row(
                cs,
                l10n,
                kind: ToneKind.call,
                icon: Symbols.ring_volume,
                label: l10n.chatTonesCall,
                uri: tones.call,
              ),
          ],
        ),
      ),
    );
  }

  Widget _row(
    ColorScheme cs,
    AppLocalizations l10n, {
    required ToneKind kind,
    required IconData icon,
    required String label,
    required String? uri,
  }) {
    return InkWell(
      key: ValueKey('tone-${kind.name}'),
      onTap: () => _pick(kind, uri, label),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
        child: Row(
          children: [
            Icon(icon, color: cs.primary),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: cs.onSurface,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  _toneName(cs, l10n, uri),
                ],
              ),
            ),
            if (uri != null)
              IconButton(
                tooltip: l10n.chatTonesReset,
                icon: Icon(Symbols.restart_alt, color: cs.onSurfaceVariant),
                onPressed: () => _set(kind, null),
              )
            else
              const SizedBox(height: 48),
          ],
        ),
      ),
    );
  }

  Widget _toneName(ColorScheme cs, AppLocalizations l10n, String? uri) {
    final style = TextStyle(color: cs.onSurfaceVariant, fontSize: 14);
    if (uri == null) return Text(l10n.chatTonesDefault, style: style);
    return FutureBuilder<String?>(
      future: _titles[uri] ??= _picker.titleOf(uri),
      builder: (context, snapshot) => Text(
        snapshot.data ?? l10n.chatTonesCustom,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );
  }
}
