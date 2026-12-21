import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../main.dart';
import '../../../backend/modules/chats.dart';
import '../../../backend/modules/contacts.dart';
import '../../../backend/modules/messages.dart' show ContactCache;
import '../../../core/cache/info_cache.dart';
import '../../../core/config/server_limits.dart';
import '../../../core/storage/app_database.dart';
import '../../../core/storage/search_history_store.dart';
import '../../../core/contacts/contact_labels.dart';
import '../../../core/utils/debouncer.dart';
import '../../../l10n/app_localizations.dart';
import '../../widgets/komet_avatar.dart';
import '../../widgets/small_spinner.dart';
import '../../widgets/swipe_route.dart';
import '../contacts/open_contact_profile.dart';
import 'chat_screen.dart';
import 'search/search_downloads.dart';
import 'search/search_results.dart';
import '../../widgets/official_name.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    this.initialCategory = SearchCategory.all,
    this.highlightDownload,
  });

  final SearchCategory initialCategory;
  final String? highlightDownload;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  final _debounce = Debouncer(const Duration(milliseconds: 300));
  int _seq = 0;
  int? _accountId;

  static const int _listedPreview = 5;
  static const int _peerBatch = 100;

  bool _loading = false;
  SearchResults _results = SearchResults.empty;
  Map<int, Map<String, dynamic>> _msgChatMeta = const {};
  late SearchCategory _category = widget.initialCategory;
  bool _searchStale = false;
  List<SearchHistoryEntry> _history = const [];
  final Set<int> _bots = {};
  final Set<int> _checkedPeers = {};
  bool _listedExpanded = false;

  @override
  void initState() {
    super.initState();
    SearchHistoryStore.instance.revision.addListener(_loadHistory);
    AppDatabase.loadActiveProfile().then((p) {
      if (!mounted) return;
      _accountId = p?.id;
      unawaited(_loadHistory());
      unawaited(_checkPeers(_listedDialogPeers()));
    });
    if (widget.initialCategory != SearchCategory.files) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    SearchHistoryStore.instance.revision.removeListener(_loadHistory);
    _debounce.dispose();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final accountId = _accountId;
    if (accountId == null) return;
    final history = await SearchHistoryStore.instance.load(accountId);
    if (!mounted) return;
    setState(() => _history = history);
    unawaited(_checkPeers(_historyPeers(history)));
  }

  int _colorIdOf(int chatId, String? type) {
    if (type != 'DIALOG') return chatId;
    final peer = _peerOf(chatId);
    return peer == 0 ? chatId : peer;
  }

  int _peerOf(int chatId) {
    final me = _accountId ?? 0;
    if (me == 0 || chatId == 0) return 0;
    return chatId ^ me;
  }

  bool _isBot(int userId) => _bots.contains(userId);

  Iterable<int> _historyPeers(List<SearchHistoryEntry> history) sync* {
    for (final entry in history) {
      switch (entry.kind) {
        case SearchHistoryKind.contact:
          yield entry.id;
        case SearchHistoryKind.chat when entry.chatType == 'DIALOG':
          yield _peerOf(entry.id);
        case SearchHistoryKind.chat:
          break;
      }
    }
  }

  Iterable<int> _listedDialogPeers() =>
      _listedChats().where((c) => c.type == 'DIALOG').map((c) => _peerOf(c.id));

  Future<void> _checkPeers(Iterable<int> ids) async {
    final fresh = {
      for (final id in ids)
        if (id > 0 && !_checkedPeers.contains(id)) id,
    }.toList();
    for (var at = 0; at < fresh.length; at += _peerBatch) {
      final batch = fresh.sublist(
        at,
        at + _peerBatch > fresh.length ? fresh.length : at + _peerBatch,
      );
      final infos = await ContactInfoFetch.getMany(batch);
      if (!mounted) return;
      _checkedPeers.addAll(infos.keys);
      final bots = [
        for (final entry in infos.entries)
          if (entry.value.isBot) entry.key,
      ];
      if (bots.isNotEmpty) setState(() => _bots.addAll(bots));
    }
  }

  List<CachedChat> _listedChats() {
    final me = _accountId;
    if (me == null) return const [];
    return chats.chatsSnapshot().where((c) => c.accountId == me).toList();
  }

  void _selectCategory(SearchCategory category) {
    if (category == _category) return;
    setState(() {
      _category = category;
      _listedExpanded = false;
    });
    if (category != SearchCategory.files && _searchStale) {
      _searchStale = false;
      if (_controller.text.trim().isNotEmpty) unawaited(_runSearch());
    }
  }

  void _onChanged(String value) {
    if (value.trim().isEmpty) {
      _debounce.cancel();
      _seq++;
      setState(() {
        _loading = false;
        _results = SearchResults.empty;
        _msgChatMeta = const {};
      });
      return;
    }
    if (_category == SearchCategory.files) {
      _debounce.cancel();
      _seq++;
      setState(() {
        _searchStale = true;
        _loading = false;
      });
      return;
    }
    if (_results.phone != null) {
      setState(
        () => _results = SearchResults(
          contacts: _results.contacts,
          chats: _results.chats,
          messages: _results.messages,
          public: _results.public,
        ),
      );
    }
    _debounce.run(_runSearch);
  }

  Future<List<Map<String, dynamic>>> _findLocalChats(
    int accountId,
    String query,
  ) async {
    final savedTitle = AppLocalizations.of(context)!.searchScreenSavedMessages;
    final limits = await ServerLimits.load(accountId);
    final found = await AppDatabase.searchChatsByTitle(accountId, query);
    if (!limits.matchesSavedMessages(query, title: savedTitle)) return found;
    final saved = await AppDatabase.loadChatsByIds(accountId, const [0]);
    return [
      saved.firstOrNull ?? const {'id': 0, 'type': 'DIALOG'},
      ...found.where((row) => row['id'] != 0),
    ];
  }

  Future<void> _runSearch() async {
    final query = _controller.text.trim();
    if (query.isEmpty) return;
    final token = ++_seq;
    setState(() => _loading = true);

    final accountId = _accountId;
    final phoneQuery = _phoneCandidate(query);
    final results = await Future.wait([
      accountId == null
          ? Future.value(const <Map<String, dynamic>>[])
          : AppDatabase.searchContacts(accountId, query),
      accountId == null
          ? Future.value(const <Map<String, dynamic>>[])
          : _findLocalChats(accountId, query),
      chats.searchMessages(api, query),
      chats.searchPublic(api, query),
      phoneQuery == null
          ? Future<PhoneLookupResult?>.value(null)
          : ContactsModule.findByPhone(api, phoneQuery),
    ]);

    if (!mounted || token != _seq) return;

    final localChats = results[1] as List<Map<String, dynamic>>;
    final messages = results[2] as List<MessageSearchHit>;
    final localChatIds = localChats.map((c) => c['id'] as int).toSet();
    final public = (results[3] as List<ChatSearchHit>)
        .where((c) => !localChatIds.contains(c.id))
        .toList();

    var meta = <int, Map<String, dynamic>>{};
    if (accountId != null && messages.isNotEmpty) {
      final ids = messages.map((m) => m.chatId).toSet().toList();
      final rows = await AppDatabase.loadChatsByIds(accountId, ids);
      meta = {for (final r in rows) r['id'] as int: r};
      if (!mounted || token != _seq) return;
    }

    final found = SearchResults(
      phone: results[4] as PhoneLookupResult?,
      contacts: results[0] as List<Map<String, dynamic>>,
      chats: localChats,
      messages: messages,
      public: public,
    );
    setState(() {
      _results = found;
      _msgChatMeta = meta;
      _loading = false;
    });
    unawaited(
      _checkPeers([
        ...found.people,
        for (final row in localChats)
          if (row['type'] == 'DIALOG') _peerOf(row['id'] as int),
      ]),
    );
  }

  void _remember(SearchHistoryEntry entry) {
    final accountId = _accountId;
    if (accountId == null) return;
    unawaited(SearchHistoryStore.instance.remember(accountId, entry));
  }

  void _forget(SearchHistoryEntry entry) {
    final accountId = _accountId;
    if (accountId == null) return;
    unawaited(SearchHistoryStore.instance.forget(accountId, entry));
  }

  void _clearHistory() {
    final accountId = _accountId;
    if (accountId == null) return;
    unawaited(SearchHistoryStore.instance.clear(accountId));
  }

  ContactLabels _contactLabels(Map<String, dynamic> row) => contactLabels(
    idLabel: AppLocalizations.of(context)!.contactIdFallback('${row['id']}'),
    firstName: row['first_name'],
    lastName: row['last_name'],
    phone: row['phone'],
  );

  String _contactName(Map<String, dynamic> row) {
    final id = row['id'];
    if (id is int) {
      final cached = ContactCache.get(id);
      if (cached != null && cached.isNotEmpty) return cached;
    }
    return _contactLabels(row).title;
  }

  String _phoneResultName(PhoneLookupResult result) {
    return ContactCache.get(result.id) ??
        result.name ??
        AppLocalizations.of(context)!.userFallbackName(result.id);
  }

  ({String name, String? avatar, String type}) _chatIdentity(
    int chatId,
    String? type,
    String? title,
    String? iconUrl,
  ) {
    final fallbackType = type ?? 'CHAT';
    if (chatId == 0) {
      return (
        name: AppLocalizations.of(context)!.searchScreenSavedMessages,
        avatar: iconUrl,
        type: fallbackType,
      );
    }
    final me = _accountId ?? 0;
    final peer = me == 0 ? 0 : chatId ^ me;
    if ((type != null && type != 'DIALOG') || peer <= 0) {
      return (name: title ?? '', avatar: iconUrl, type: fallbackType);
    }
    final cachedName = ContactCache.get(peer);
    final cachedAvatar = ContactCache.getAvatar(peer);
    final known = cachedName != null && cachedName.isNotEmpty;
    return (
      name: known ? cachedName : (title ?? ''),
      avatar: (cachedAvatar != null && cachedAvatar.isNotEmpty)
          ? cachedAvatar
          : iconUrl,
      type: known ? 'DIALOG' : fallbackType,
    );
  }

  void _openChat(
    int chatId,
    String name,
    String? avatarUrl,
    String type, {
    bool remember = true,
  }) {
    if (remember) {
      _remember(
        SearchHistoryEntry(
          kind: SearchHistoryKind.chat,
          id: chatId,
          name: name,
          chatType: type,
          avatarUrl: avatarUrl,
        ),
      );
    }
    pushSwipeable(
      context,
      (_) => ChatScreen(
        chatId: chatId,
        name: name,
        imageUrl: avatarUrl ?? '',
        chatType: type,
      ),
    );
  }

  void _openContact(Map<String, dynamic> row) {
    _openPerson(
      row['id'] as int,
      _contactName(row),
      row['base_url'] as String?,
    );
  }

  void _openPerson(int id, String name, String? avatarUrl) {
    _remember(
      SearchHistoryEntry(
        kind: SearchHistoryKind.contact,
        id: id,
        name: name,
        chatType: 'DIALOG',
        avatarUrl: avatarUrl,
      ),
    );
    unawaited(
      openContactDialogProfile(
        context,
        contactId: id,
        name: name,
        avatarUrl: avatarUrl,
      ),
    );
  }

  String? _phoneCandidate(String query) {
    if (!RegExp(r'^[+\d\s\-()]+$').hasMatch(query)) return null;
    final digits = query.replaceAll(RegExp(r'[^\d]'), '');
    if (digits.length < 5) return null;
    return query;
  }

  void _openPhoneResult(PhoneLookupResult result) =>
      _openPerson(result.id, _phoneResultName(result), result.avatarUrl);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final query = _controller.text.trim();

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        leading: IconButton(
          icon: Icon(Symbols.arrow_back, color: cs.onSurface),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: TextField(
          controller: _controller,
          focusNode: _focusNode,
          onChanged: _onChanged,
          style: TextStyle(color: cs.onSurface, fontSize: 16),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: AppLocalizations.of(context)!.chatInfoMembersSearchHint,
            hintStyle: TextStyle(color: cs.outline, fontSize: 16),
            border: InputBorder.none,
            isDense: true,
          ),
        ),
        actions: [
          if (query.isNotEmpty)
            IconButton(
              icon: Icon(Symbols.close, color: cs.onSurfaceVariant),
              onPressed: () {
                _controller.clear();
                _onChanged('');
                _focusNode.requestFocus();
              },
            ),
        ],
        bottom: SearchCategoryBar(
          selected: _category,
          onSelected: _selectCategory,
        ),
      ),
      body: _category == SearchCategory.files
          ? SearchDownloads(
              query: query,
              highlightCacheName: widget.highlightDownload,
            )
          : query.isEmpty
          ? _buildIdle(cs)
          : _buildResults(cs, query),
    );
  }

  Widget _buildResults(ColorScheme cs, String query) {
    final l10n = AppLocalizations.of(context)!;
    final results = _results.only(_category, isBot: _isBot, peerOf: _peerOf);
    if (results.isEmpty) {
      if (_loading) {
        return const Center(child: SmallSpinner(size: 36));
      }
      return _buildHint(
        cs,
        Symbols.search_off,
        _category == SearchCategory.all || _results.isEmpty
            ? l10n.contactsSearchEmpty
            : l10n.searchCategoryEmpty,
      );
    }
    final phoneResult = results.phone;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        if (phoneResult != null) ...[
          _sectionHeader(cs, l10n.searchScreenByPhone),
          _ResultTile(
            name: _phoneResultName(phoneResult),
            colorId: phoneResult.id,
            imageUrl: phoneResult.avatarUrl,
            subtitle: query,
            onTap: () => _openPhoneResult(phoneResult),
          ),
        ],
        if (results.contacts.isNotEmpty) ...[
          _sectionHeader(cs, l10n.searchScreenContacts),
          for (final row in results.contacts)
            _ResultTile(
              name: _contactName(row),
              imageUrl: row['base_url'] as String?,
              contactId: row['id'] as int?,
              colorId: row['id'] as int?,
              subtitle: _contactLabels(row).subtitle,
              onTap: () => _openContact(row),
            ),
        ],
        if (results.chats.isNotEmpty) ...[
          _sectionHeader(cs, _chatsHeader(l10n)),
          for (final row in results.chats) _localChatTile(row),
        ],
        if (results.messages.isNotEmpty) ...[
          _sectionHeader(cs, l10n.searchCategoryMessages),
          for (final hit in results.messages) _messageTile(hit),
        ],
        if (results.public.isNotEmpty) ...[
          _sectionHeader(cs, l10n.searchScreenGlobalSearch),
          for (final hit in results.public) _chatTile(hit),
        ],
        const SizedBox(height: 16),
      ],
    );
  }

  String _chatsHeader(AppLocalizations l10n) => switch (_category) {
    SearchCategory.channels => l10n.searchCategoryChannels,
    SearchCategory.bots => l10n.searchCategoryBots,
    _ => l10n.searchScreenChats,
  };

  Widget _buildIdle(ColorScheme cs) {
    final l10n = AppLocalizations.of(context)!;
    if (_category == SearchCategory.messages) {
      return _buildHint(cs, Symbols.chat, l10n.searchMessagesHint);
    }
    final recent = [
      for (final entry in _history)
        if (historyFits(entry, _category, isBot: _isBot, peerOf: _peerOf))
          entry,
    ];
    final listed = _listedFor(_category);
    if (recent.isEmpty && listed.isEmpty) {
      return _buildHint(cs, Symbols.search, l10n.searchScreenStartTyping);
    }
    final shown = _listedExpanded
        ? listed
        : listed.take(_listedPreview).toList();
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (recent.isNotEmpty) ...[
          _sectionHeader(
            cs,
            l10n.searchRecent,
            action: TextButton(
              onPressed: _clearHistory,
              child: Text(l10n.searchRecentClear),
            ),
          ),
          for (final entry in recent) _recentTile(entry),
        ],
        if (listed.isNotEmpty) ...[
          _sectionHeader(
            cs,
            _category == SearchCategory.bots
                ? l10n.searchBotsInList
                : l10n.searchChannelsInList,
          ),
          for (final chat in shown) _listedTile(chat),
          if (listed.length > _listedPreview)
            _ShowMoreTile(
              expanded: _listedExpanded,
              onTap: () => setState(() => _listedExpanded = !_listedExpanded),
            ),
        ],
        const SizedBox(height: 16),
      ],
    );
  }

  List<CachedChat> _listedFor(SearchCategory category) => switch (category) {
    SearchCategory.channels => [
      for (final chat in _listedChats())
        if (isChannelType(chat.type)) chat,
    ],
    SearchCategory.bots => [
      for (final chat in _listedChats())
        if (chat.type == 'DIALOG' && _isBot(_peerOf(chat.id))) chat,
    ],
    _ => const [],
  };

  Widget _listedTile(CachedChat chat) {
    final identity = _chatIdentity(
      chat.id,
      chat.type,
      chat.title,
      chat.iconUrl,
    );
    return _ResultTile(
      key: ValueKey('listed-${chat.id}'),
      name: identity.name,
      colorId: _colorIdOf(chat.id, chat.type),
      imageUrl: identity.avatar,
      onTap: () =>
          _openChat(chat.id, identity.name, identity.avatar, identity.type),
    );
  }

  Widget _recentTile(SearchHistoryEntry entry) {
    final l10n = AppLocalizations.of(context)!;
    final ({String name, String? avatar, String type}) identity =
        switch (entry.kind) {
          SearchHistoryKind.contact => (
            name: ContactCache.get(entry.id) ?? entry.name,
            avatar: ContactCache.getAvatar(entry.id) ?? entry.avatarUrl,
            type: 'DIALOG',
          ),
          SearchHistoryKind.chat => _chatIdentity(
            entry.id,
            entry.chatType,
            entry.name,
            entry.avatarUrl,
          ),
        };
    return _ResultTile(
      key: ValueKey('recent-${entry.kind.name}-${entry.id}'),
      name: identity.name,
      colorId: entry.kind == SearchHistoryKind.contact
          ? entry.id
          : _colorIdOf(entry.id, identity.type),
      imageUrl: identity.avatar,
      contactId: entry.kind == SearchHistoryKind.contact ? entry.id : null,
      trailing: IconButton(
        tooltip: l10n.searchRecentForget,
        icon: const Icon(Symbols.close, size: 20),
        onPressed: () => _forget(entry),
      ),
      onTap: () => switch (entry.kind) {
        SearchHistoryKind.contact => _openPerson(
          entry.id,
          identity.name,
          identity.avatar,
        ),
        SearchHistoryKind.chat => _openChat(
          entry.id,
          identity.name,
          identity.avatar,
          identity.type,
        ),
      },
    );
  }

  Widget _chatTile(ChatSearchHit hit) => _ResultTile(
    name: hit.title ?? '',
    colorId: _colorIdOf(hit.id, hit.type),
    imageUrl: hit.avatarUrl,
    subtitle: hit.subtitle,
    onTap: () => _openChat(hit.id, hit.title ?? '', hit.avatarUrl, hit.type),
  );

  Widget _localChatTile(Map<String, dynamic> row) {
    final chatId = row['id'] as int;
    final identity = _chatIdentity(
      chatId,
      (row['type'] as String?) ?? 'CHAT',
      row['title'] as String?,
      row['icon_url'] as String?,
    );
    return _ResultTile(
      name: identity.name,
      colorId: _colorIdOf(chatId, identity.type),
      imageUrl: identity.avatar,
      onTap: () =>
          _openChat(chatId, identity.name, identity.avatar, identity.type),
    );
  }

  Widget _messageTile(MessageSearchHit hit) {
    final meta = _msgChatMeta[hit.chatId];
    final identity = _chatIdentity(
      hit.chatId,
      meta?['type'] as String?,
      meta?['title'] as String?,
      meta?['icon_url'] as String?,
    );
    final name = identity.name.isEmpty
        ? AppLocalizations.of(context)!.hubChatTileTitle
        : identity.name;
    return _ResultTile(
      name: name,
      colorId: _colorIdOf(hit.chatId, identity.type),
      imageUrl: identity.avatar,
      subtitle: hit.text?.trim(),
      onTap: () => _openChat(
        hit.chatId,
        name,
        identity.avatar,
        identity.type,
        remember: false,
      ),
    );
  }

  Widget _sectionHeader(ColorScheme cs, String title, {Widget? action}) {
    final label = Text(
      title,
      style: TextStyle(
        color: cs.primary,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    );
    if (action == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
        child: label,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 8, 0),
      child: Row(
        children: [
          Expanded(child: label),
          action,
        ],
      ),
    );
  }

  Widget _buildHint(ColorScheme cs, IconData icon, String text) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 48, color: cs.outline),
        const SizedBox(height: 12),
        Text(text, style: TextStyle(color: cs.outline, fontSize: 15)),
      ],
    ),
  );
}

class _ResultTile extends StatelessWidget {
  final String name;
  final String? imageUrl;
  final String? subtitle;
  final VoidCallback onTap;
  final int? contactId;
  final Widget? trailing;
  final int? colorId;

  const _ResultTile({
    super.key,
    required this.name,
    required this.onTap,
    this.imageUrl,
    this.subtitle,
    this.contactId,
    this.trailing,
    this.colorId,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sub = subtitle?.trim();
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Row(
          children: [
            KometAvatar(
              name: name,
              colorId: colorId,
              size: 48,
              imageUrl: imageUrl,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  OfficialName(
                    contactId: contactId ?? 0,
                    text: name.isEmpty
                        ? AppLocalizations.of(context)!.searchScreenUntitled
                        : name,
                    style: TextStyle(
                      color: cs.onSurface,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (sub != null && sub.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

class _ShowMoreTile extends StatelessWidget {
  const _ShowMoreTile({required this.expanded, required this.onTap});

  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: [
            SizedBox(
              width: 48,
              child: AnimatedRotation(
                turns: expanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                child: Icon(Symbols.expand_more, color: cs.primary),
              ),
            ),
            const SizedBox(width: 14),
            Text(
              expanded ? l10n.searchShowLess : l10n.searchShowMore,
              style: TextStyle(
                color: cs.primary,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SearchCategoryBar extends StatelessWidget implements PreferredSizeWidget {
  const SearchCategoryBar({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final SearchCategory selected;
  final ValueChanged<SearchCategory> onSelected;

  @override
  Size get preferredSize => const Size.fromHeight(48);

  static String labelOf(AppLocalizations l10n, SearchCategory category) =>
      switch (category) {
        SearchCategory.all => l10n.searchCategoryAll,
        SearchCategory.chats => l10n.searchCategoryChats,
        SearchCategory.channels => l10n.searchCategoryChannels,
        SearchCategory.bots => l10n.searchCategoryBots,
        SearchCategory.messages => l10n.searchCategoryMessages,
        SearchCategory.files => l10n.searchCategoryFiles,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return SizedBox(
      height: preferredSize.height,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          for (final category in SearchCategory.values)
            _RevealOnMount(
              reveal: category == selected,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  key: ValueKey(category),
                  label: Text(labelOf(l10n, category)),
                  selected: category == selected,
                  showCheckmark: false,
                  onSelected: (_) => onSelected(category),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RevealOnMount extends StatefulWidget {
  const _RevealOnMount({required this.reveal, required this.child});

  final bool reveal;
  final Widget child;

  @override
  State<_RevealOnMount> createState() => _RevealOnMountState();
}

class _RevealOnMountState extends State<_RevealOnMount> {
  @override
  void initState() {
    super.initState();
    if (!widget.reveal) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
