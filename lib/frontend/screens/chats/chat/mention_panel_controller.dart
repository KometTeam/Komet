import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../../backend/modules/chats.dart' show ChatMembersPage, chats;
import '../../../../main.dart' show api;

typedef MentionPageLoader =
    Future<ChatMembersPage?> Function(int chatId, int marker, int count);

class MentionCandidate {
  final int id;
  final String name;
  final String? avatarUrl;
  final bool isContact;
  final bool verified;
  final bool isSelf;

  const MentionCandidate({
    required this.id,
    required this.name,
    this.avatarUrl,
    this.isContact = false,
    this.verified = false,
    this.isSelf = false,
  });

  MentionCandidate asSelf() => MentionCandidate(
    id: id,
    name: name,
    avatarUrl: avatarUrl,
    isContact: isContact,
    verified: verified,
    isSelf: true,
  );

  @override
  bool operator ==(Object other) =>
      other is MentionCandidate &&
      other.id == id &&
      other.name == name &&
      other.avatarUrl == avatarUrl &&
      other.isContact == isContact &&
      other.verified == verified &&
      other.isSelf == isSelf;

  @override
  int get hashCode =>
      Object.hash(id, name, avatarUrl, isContact, verified, isSelf);
}

class MentionQuery {
  final int start;
  final int end;
  final String text;

  const MentionQuery({
    required this.start,
    required this.end,
    required this.text,
  });
}

MentionQuery? mentionQueryAt(String text, int cursor) {
  if (cursor <= 0 || cursor > text.length) return null;
  const maxQueryLength = 32;

  var index = cursor - 1;
  while (index >= 0) {
    final code = text.codeUnitAt(index);
    if (code == 0x40) break;
    if (code == 0x20 || code == 0x0A || code == 0x09) return null;
    if (cursor - index > maxQueryLength) return null;
    index--;
  }
  if (index < 0) return null;
  if (index > 0) {
    final before = text.codeUnitAt(index - 1);
    if (before != 0x20 && before != 0x0A && before != 0x09) return null;
  }

  return MentionQuery(
    start: index,
    end: cursor,
    text: text.substring(index + 1, cursor),
  );
}

class MentionPanelController {
  MentionPanelController({
    required TickerProvider vsync,
    required this.chatId,
    required this.enabled,
    required this.selfId,
    required this.valueOf,
    required this.onSelected,
    MentionPageLoader? loadPage,
    this.loadSelf,
  }) : _loadPage = loadPage ?? _serverPage {
    anim = AnimationController(
      vsync: vsync,
      duration: const Duration(milliseconds: 200),
    );
  }

  static const int _pageSize = 50;
  static const int _desiredMatches = 30;
  static const int _autoFetchLimit = 300;

  final int chatId;
  final bool Function() enabled;
  final int Function() selfId;
  final TextEditingValue Function() valueOf;
  final void Function(MentionCandidate candidate, MentionQuery query)
  onSelected;
  final Future<MentionCandidate?> Function()? loadSelf;
  final MentionPageLoader _loadPage;

  static Future<ChatMembersPage?> _serverPage(
    int chatId,
    int marker,
    int count,
  ) => chats.getChatMembers(api, chatId, marker: marker, count: count);

  late final AnimationController anim;
  final ValueNotifier<List<MentionCandidate>> matches = ValueNotifier(const []);
  final ValueNotifier<bool> loadingMore = ValueNotifier(false);

  final List<MentionCandidate> _members = [];
  final Set<int> _seen = {};
  int _marker = 0;
  bool _end = false;
  bool _fetching = false;
  bool _visible = false;
  bool _selfRequested = false;
  bool _disposed = false;
  MentionCandidate? _self;
  MentionQuery? _query;

  bool get hasMore => !_end;

  void update() {
    final query = enabled() ? _queryAt(valueOf()) : null;
    _query = query;

    if (query == null) {
      _setVisible(false);
      return;
    }

    if (!_selfRequested) unawaited(_loadSelf());
    if (_members.isEmpty && !_end) unawaited(_fetchPage());

    final found = _match(query.text);
    if (!listEquals(matches.value, found)) matches.value = found;
    if (found.length < _desiredMatches && _members.length < _autoFetchLimit) {
      unawaited(_fetchPage());
    }

    _setVisible(found.isNotEmpty || (_members.isEmpty && !_end));
  }

  void select(MentionCandidate candidate) {
    final query = _query;
    if (query == null) return;
    onSelected(candidate, query);
  }

  Future<void> loadMore() => _fetchPage();

  MentionQuery? _queryAt(TextEditingValue value) {
    final selection = value.selection;
    if (!selection.isValid || !selection.isCollapsed) return null;
    return mentionQueryAt(value.text, selection.baseOffset);
  }

  List<MentionCandidate> _match(String raw) {
    final me = selfId();
    final query = raw.toLowerCase().trim();
    bool fits(MentionCandidate c) =>
        query.isEmpty || _matchesQuery(c.name, query);
    final others = _members.where((c) => c.id != me).where(fits);
    final self =
        _members.where((c) => c.id == me).firstOrNull?.asSelf() ?? _self;
    return [
      ...others.where((c) => c.isContact),
      ...others.where((c) => !c.isContact),
      if (self != null && fits(self)) self,
    ];
  }

  Future<void> _loadSelf() async {
    _selfRequested = true;
    final load = loadSelf;
    if (load == null) return;
    final self = await load();
    if (self == null || self.id != selfId()) return;
    _self = self.asSelf();
    _refresh();
  }

  void _refresh() {
    final query = _query;
    if (query == null || _disposed) return;
    final found = _match(query.text);
    if (!listEquals(matches.value, found)) matches.value = found;
    _setVisible(found.isNotEmpty || (_members.isEmpty && !_end));
  }

  bool _matchesQuery(String name, String query) {
    final lower = name.toLowerCase();
    if (lower.startsWith(query)) return true;
    for (final word in lower.split(' ')) {
      if (word.startsWith(query)) return true;
    }
    return lower.contains(query);
  }

  Future<void> _fetchPage() async {
    if (_fetching || _end) return;
    _fetching = true;
    loadingMore.value = true;
    try {
      final page = await _loadPage(chatId, _marker, _pageSize);
      if (page == null) {
        _end = true;
        return;
      }

      var added = 0;
      for (final member in page.members) {
        final name = member.fullName ?? member.name;
        if (name == null || name.isEmpty) continue;
        if (member.blocked) continue;
        if (!_seen.add(member.id)) continue;
        _members.add(
          MentionCandidate(
            id: member.id,
            name: name,
            avatarUrl: member.avatarUrl,
            isContact: member.isContact,
            verified: member.verified,
          ),
        );
        added++;
      }

      if (added == 0 || page.members.isEmpty || page.marker == _marker) {
        _end = true;
      }
      _marker = page.marker;

      if (added > 0) _refresh();
    } finally {
      _fetching = false;
      if (!_disposed) loadingMore.value = false;
    }
  }

  void _setVisible(bool show) {
    if (_disposed) return;
    if (show == _visible) return;
    _visible = show;
    if (show) {
      anim.forward();
    } else {
      anim.reverse();
    }
  }

  void dispose() {
    _disposed = true;
    anim.dispose();
    matches.dispose();
    loadingMore.dispose();
  }
}
