import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/debouncer.dart';
import '../../core/utils/emoji_keyword_index.dart';
import '../../l10n/app_localizations.dart';
import '../../main.dart' show stickersModule;
import '../../models/animoji.dart';
import '../../models/sticker.dart';
import 'confirm_dialog.dart';
import 'custom_notification.dart';
import 'horizontal_wheel_scroll.dart';
import 'emoji_panel.dart';
import 'segmented_pill_toggle.dart';
import 'send_options_menu.dart';
import 'small_spinner.dart';
import 'lottie_image.dart';
import 'sticker_peek.dart';
import 'sticker_pin.dart';
import 'swipe_route.dart';
import 'thumbnail_provider.dart';
import '../screens/stickers/sticker_sets_screen.dart';
import '../screens/stickers/sticker_settings_screen.dart';
import '../../core/config/app_frost.dart';
import 'liquid_glass.dart';

class _Section {
  final String id;
  final String title;
  final List<int> stickerIds;
  final IconData? icon;
  final String? iconUrl;
  final VoidCallback? onClear;

  const _Section({
    required this.id,
    required this.title,
    required this.stickerIds,
    this.icon,
    this.iconUrl,
    this.onClear,
  });
}

class StickerPanel extends StatefulWidget {
  final void Function(StickerItem sticker) onStickerTap;
  final void Function(StickerItem sticker)? onStickerSendSilent;
  final void Function(StickerItem sticker)? onStickerSchedule;
  final SendTargetKind sendTarget;
  final void Function(Animoji animoji)? onEmojiTap;
  final void Function(double delta)? onResize;
  final ValueNotifier<bool>? searching;

  const StickerPanel({
    super.key,
    required this.onStickerTap,
    this.onStickerSendSilent,
    this.onStickerSchedule,
    this.sendTarget = SendTargetKind.chat,
    this.onEmojiTap,
    this.onResize,
    this.searching,
  });

  @override
  State<StickerPanel> createState() => _StickerPanelState();
}

class _StickerPanelState extends State<StickerPanel>
    with SingleTickerProviderStateMixin {
  static const double _tabBarHeight = 52;
  static const double _headerHeight = 34;
  static const double _clearableHeaderHeight = 48;
  static const double _searchFieldHeight = 50;
  static const double _toggleBarHeight = 48;
  static const double _resizeHandleHeight = 16;
  static const int _modeEmoji = 0;
  static const int _modeStickers = 1;
  static const String _modePrefKey = 'komet_panel_mode';
  static int _persistedMode = _modeStickers;
  static bool _persistedModeLoaded = false;

  final ScrollController _scroll = ScrollController();
  final ScrollController _tabScroll = ScrollController();
  final ValueNotifier<bool> _scrolling = ValueNotifier(false);
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final Debouncer _searchDebouncer = Debouncer(
    const Duration(milliseconds: 220),
  );
  late final AnimationController _shimmer;
  bool _loading = true;
  Object? _error;
  late int _mode;
  bool _modeUserChosen = false;
  int _selectedTab = 0;
  List<_Section> _sections = const [];
  List<double> _heights = const [];
  List<double> _offsets = const [];
  List<int> _recents = const [];
  String _query = '';
  bool _searchLoading = false;
  bool _clearingSearch = false;
  List<StickerItem> _results = const [];

  @override
  void initState() {
    super.initState();
    _mode = widget.onEmojiTap == null ? _modeStickers : _persistedMode;
    if (!_persistedModeLoaded) unawaited(_loadPersistedMode());
    _shimmer = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _scroll.addListener(_onScroll);
    _searchFocus.addListener(_onSearchFocusChanged);
    widget.searching?.addListener(_onSearchingChanged);
    stickersModule.favoriteStickerIds.addListener(_onPinnedChanged);
    stickersModule.setsChanged.addListener(_onPinnedChanged);
    stickersModule.recentStickerIds.addListener(_onRecentsChanged);
    EmojiKeywordIndex.instance.ensureLoaded();
    _load();
  }

  @override
  void didUpdateWidget(StickerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searching == widget.searching) return;
    oldWidget.searching?.removeListener(_onSearchingChanged);
    widget.searching?.addListener(_onSearchingChanged);
  }

  @override
  void dispose() {
    widget.searching?.removeListener(_onSearchingChanged);
    _searchFocus.removeListener(_onSearchFocusChanged);
    stickersModule.favoriteStickerIds.removeListener(_onPinnedChanged);
    stickersModule.setsChanged.removeListener(_onPinnedChanged);
    stickersModule.recentStickerIds.removeListener(_onRecentsChanged);
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _tabScroll.dispose();
    _scrolling.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _searchDebouncer.dispose();
    _shimmer.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    final query = value.trim();
    if (query == _query) return;
    setState(() {
      _query = query;
      if (query.isEmpty) {
        _results = const [];
        _searchLoading = false;
      } else {
        _searchLoading = true;
      }
    });
    if (query.isEmpty) {
      _searchDebouncer.cancel();
      return;
    }
    _searchDebouncer.run(() => _runSearch(query));
  }

  Future<void> _runSearch(String query) async {
    await EmojiKeywordIndex.instance.ensureLoaded();
    await stickersModule.ensureAllStickersLoaded();
    if (!mounted || _query != query) return;
    final targets = EmojiKeywordIndex.instance.resolve(query);
    final results = stickersModule.searchByTags(targets);
    setState(() {
      _results = results;
      _searchLoading = false;
    });
  }

  bool get _searchOpen => _searchFocus.hasFocus || _query.isNotEmpty;

  void _onSearchFocusChanged() {
    if (_searchFocus.hasFocus) widget.searching?.value = true;
    if (mounted) setState(() {});
  }

  void _onSearchingChanged() {
    if (widget.searching?.value == false && _searchOpen) _clearSearch();
  }

  void _clearSearch() {
    if (_clearingSearch) return;
    _clearingSearch = true;
    _searchCtrl.clear();
    _searchFocus.unfocus();
    _searchDebouncer.cancel();
    widget.searching?.value = false;
    setState(() {
      _query = '';
      _results = const [];
      _searchLoading = false;
    });
    _clearingSearch = false;
  }

  void _sendFound(StickerItem item) {
    widget.onStickerTap(item);
    _clearSearch();
  }

  Future<void> _load() async {
    try {
      await stickersModule.ensureLoaded();
      if (!mounted) return;
      _recents = stickersModule.recentStickerIds.value;
      _buildSections();
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  void _buildSections() {
    final l10n = AppLocalizations.of(context)!;
    final sections = <_Section>[];
    final pinned = stickersModule.favoriteStickerIds.value;
    if (pinned.isNotEmpty) {
      sections.add(
        _Section(
          id: 'pinned',
          title: l10n.stickerPanelPinned,
          stickerIds: pinned,
          icon: Symbols.push_pin,
        ),
      );
    }
    final recents = _recents;
    if (recents.isNotEmpty) {
      sections.add(
        _Section(
          id: 'recent',
          title: l10n.emojiPanelRecent,
          stickerIds: recents,
          icon: Symbols.schedule,
          onClear: _confirmClearRecents,
        ),
      );
    }
    for (final set in stickersModule.sets) {
      if (set.stickerIds.isEmpty) continue;
      sections.add(
        _Section(
          id: 'set:${set.id}',
          title: set.name,
          stickerIds: set.stickerIds,
          iconUrl: set.iconUrl,
        ),
      );
    }
    _sections = sections;
  }

  double _headerHeightOf(_Section section) =>
      section.onClear == null ? _headerHeight : _clearableHeaderHeight;

  void _onPinnedChanged() {
    if (!mounted || _loading || _error != null) return;
    setState(_buildSections);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _onScroll();
    });
  }

  void _onRecentsChanged() {
    if (!mounted || _loading || _error != null) return;
    final current = stickersModule.recentStickerIds.value.toSet();
    final kept = [
      for (final id in _recents)
        if (current.contains(id)) id,
    ];
    if (kept.length == _recents.length) return;
    _recents = kept;
    _onPinnedChanged();
  }

  Future<void> _confirmClearRecents() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.stickerPanelClearRecentTitle,
      message: l10n.stickerPanelClearRecentBody,
      confirmLabel: l10n.downloadsClearConfirm,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    String? failure;
    try {
      if (!await stickersModule.clearRecentStickers()) {
        failure = l10n.stickerPanelClearRecentFailed;
      }
    } catch (e) {
      failure = stickerActionError(e) ?? l10n.stickerPanelClearRecentFailed;
    }
    if (!mounted) return;
    if (failure != null) {
      showCustomNotification(context, failure);
      return;
    }
    setState(() {
      _recents = const [];
      _buildSections();
    });
  }

  List<StickerPeekAction> _peekActions(Object peekId) {
    final item = peekId is int ? stickersModule.cachedSticker(peekId) : null;
    if (item == null) return const [];
    final l10n = AppLocalizations.of(context)!;
    final onSilent = widget.onStickerSendSilent;
    final onSchedule = widget.onStickerSchedule;
    return [
      StickerPeekAction(
        icon: Symbols.send,
        label: l10n.chatSendConfirmAction,
        onTap: () => widget.onStickerTap(item),
      ),
      if (onSchedule != null)
        StickerPeekAction(
          icon: widget.sendTarget == SendTargetKind.savedMessages
              ? Symbols.notifications_active
              : Symbols.schedule,
          label: scheduleActionLabel(l10n, widget.sendTarget),
          onTap: () => onSchedule(item),
        ),
      if (onSilent != null && widget.sendTarget != SendTargetKind.savedMessages)
        StickerPeekAction(
          icon: Symbols.notifications_off,
          label: silentActionLabel(l10n, widget.sendTarget),
          onTap: () => onSilent(item),
        ),
      stickerPinPeekAction(context, item.id),
    ];
  }

  void _onScroll() {
    if (_offsets.isEmpty || _query.isNotEmpty) return;
    final pixels = _scroll.position.pixels;
    var index = 0;
    for (var i = 0; i < _offsets.length; i++) {
      if (pixels + 1 >= _offsets[i]) index = i;
    }
    if (index != _selectedTab) setState(() => _selectedTab = index);
  }

  bool _onScrollNotification(ScrollNotification n) {
    if (n is ScrollStartNotification || n is ScrollUpdateNotification) {
      if (!_scrolling.value) _scrolling.value = true;
    } else if (n is ScrollEndNotification) {
      if (_scrolling.value) _scrolling.value = false;
    }
    return false;
  }

  void _jumpTo(int index) {
    if (index < 0 || index >= _sections.length) return;
    if (_query.isEmpty) {
      _scrollToSection(index);
    } else {
      _clearSearch();
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToSection(index),
      );
    }
  }

  void _scrollToSection(int index) {
    if (!mounted || index >= _offsets.length || !_scroll.hasClients) return;
    setState(() => _selectedTab = index);
    final max = _scroll.position.maxScrollExtent;
    _scroll.animateTo(
      _offsets[index].clamp(0.0, max),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GlassSurface(
      liquid: false,
      frostTint: AppFrost.glassTint(cs),
      border: Border(top: AppFrost.hairline(cs)),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewPaddingOf(context).bottom,
          ),
          child: Column(
            children: [
              if (widget.onResize != null && !_searchOpen)
                _buildResizeHandle(cs),
              Expanded(
                child: _mode == _modeEmoji && widget.onEmojiTap != null
                    ? EmojiPanel(onEmojiTap: widget.onEmojiTap!)
                    : _buildStickerBody(cs),
              ),
              if (widget.onEmojiTap != null) _buildToggleBar(cs),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResizeHandle(ColorScheme cs) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: (details) => widget.onResize!(-details.delta.dy),
      child: SizedBox(
        height: _resizeHandleHeight,
        child: Center(
          child: Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: cs.onSurfaceVariant.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStickerBody(ColorScheme cs) {
    if (_loading) return Center(child: SmallSpinner());
    if (_error != null || _sections.isEmpty) {
      final l10n = AppLocalizations.of(context)!;
      return Center(
        child: Text(
          _error != null ? l10n.stickerPanelLoadFailed : l10n.stickerPanelEmpty,
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
        ),
      );
    }
    return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final columns = (width / 84).floor().clamp(4, 8);
          final cell = width / columns;

          final heights = <double>[];
          final offsets = <double>[];
          var acc = _searchFieldHeight;
          for (final s in _sections) {
            final rows = (s.stickerIds.length / columns).ceil();
            final h = _headerHeightOf(s) + rows * cell;
            offsets.add(acc);
            heights.add(h);
            acc += h;
          }
          _heights = heights;
          _offsets = offsets;

          return Column(
            children: [
              _buildTabBar(cs),
              Divider(
                height: 1,
                thickness: 1,
                color: cs.outlineVariant.withValues(alpha: 0.3),
              ),
              Expanded(child: _buildContent(cs, columns, cell)),
            ],
          );
        },
      );
  }

  Future<void> _loadPersistedMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getInt(_modePrefKey);
      _persistedModeLoaded = true;
      if (value != _modeEmoji && value != _modeStickers) return;
      _persistedMode = value!;
      if (!mounted || _modeUserChosen || widget.onEmojiTap == null) return;
      if (_mode != value) setState(() => _mode = value);
    } catch (_) {
      _persistedModeLoaded = true;
    }
  }

  void _setMode(int mode) {
    if (mode == _mode) return;
    if (_searchOpen) _clearSearch();
    _modeUserChosen = true;
    _persistedMode = mode;
    setState(() => _mode = mode);
    unawaited(_persistMode(mode));
  }

  Future<void> _persistMode(int mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_modePrefKey, mode);
    } catch (_) {}
  }

  Widget _buildToggleBar(ColorScheme cs) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(
          height: 1,
          thickness: 1,
          color: cs.outlineVariant.withValues(alpha: 0.3),
        ),
        SizedBox(
          height: _toggleBarHeight,
          child: Row(
            children: [
              _buildBarAction(
                cs,
                key: const ValueKey('sticker-panel-settings'),
                icon: Symbols.settings,
                tooltip: l10n.stickerSettingsTitle,
                onTap: () => pushSwipeable(
                  context,
                  (_) => const StickerSettingsScreen(),
                ),
              ),
              Expanded(
                child: Center(
                  child: SegmentedPillToggle(
                    labels: [
                      l10n.stickerPanelEmojiTab,
                      l10n.stickerPanelStickersTab,
                    ],
                    selected: _mode,
                    onChanged: _setMode,
                  ),
                ),
              ),
              _buildBarAction(
                cs,
                key: const ValueKey('sticker-panel-sets'),
                icon: Symbols.add,
                tooltip: l10n.stickerSetsTitle,
                onTap: () =>
                    pushSwipeable(context, (_) => const StickerSetsScreen()),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBarAction(
    ColorScheme cs, {
    required Key key,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    final visible = _mode == _modeStickers;
    return SizedBox(
      width: _toggleBarHeight + 8,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 160),
        child: IgnorePointer(
          ignoring: !visible,
          child: IconButton(
            key: key,
            icon: Icon(icon, color: cs.onSurfaceVariant, size: 24),
            tooltip: tooltip,
            onPressed: onTap,
          ),
        ),
      ),
    );
  }

  void _onTabScrollSignal(PointerSignalEvent signal) {
    scrollHorizontallyWithWheel(_tabScroll, signal);
  }

  Widget _buildTabBar(ColorScheme cs) {
    return SizedBox(
      height: _tabBarHeight,
      child: Listener(
        onPointerSignal: _onTabScrollSignal,
        child: ListView.builder(
          controller: _tabScroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          itemCount: _sections.length,
          itemBuilder: (context, i) {
          final s = _sections[i];
          final selected = i == _selectedTab;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _jumpTo(i),
            child: Container(
              width: 44,
              height: 44,
              margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              decoration: BoxDecoration(
                color: selected
                    ? cs.surfaceContainerHighest
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.all(8),
              child: s.icon != null
                  ? Icon(
                      s.icon,
                      size: 24,
                      color: selected ? cs.primary : cs.onSurfaceVariant,
                    )
                  : NetworkThumbnail(
                      url: s.iconUrl ?? '',
                      size: 84,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => Icon(
                        Symbols.image,
                        size: 20,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
            ),
          );
          },
        ),
      ),
    );
  }

  Widget _buildContent(ColorScheme cs, int columns, double cell) {
    return LottieScrollScope(
      isScrolling: _scrolling,
      child: StickerPeekScope(
        actionsFor: _peekActions,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScrollNotification,
          child: CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverToBoxAdapter(child: _buildSearchField(cs)),
              if (_query.isEmpty)
                SliverVariedExtentList(
                  itemExtentBuilder: (i, _) => _heights[i],
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => _StickerSection(
                      key: ValueKey(_sections[i].id),
                      title: _sections[i].title,
                      onClear: _sections[i].onClear,
                      stickerIds: _sections[i].stickerIds,
                      columns: columns,
                      cell: cell,
                      headerHeight: _headerHeightOf(_sections[i]),
                      shimmer: _shimmer,
                      onTap: widget.onStickerTap,
                    ),
                    childCount: _sections.length,
                  ),
                )
              else if (_searchLoading)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: SmallSpinner()),
                )
              else if (_results.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      AppLocalizations.of(context)!.contactsSearchEmpty,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 14,
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) => _resultCell(_results[i]),
                      childCount: _results.length,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchField(ColorScheme cs) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
      child: Container(
        height: 42,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(21),
        ),
        child: Row(
          children: [
            const SizedBox(width: 12),
            Icon(Symbols.search, size: 22, color: cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                focusNode: _searchFocus,
                onChanged: _onQueryChanged,
                textInputAction: TextInputAction.search,
                cursorColor: cs.primary,
                style: TextStyle(color: cs.onSurface, fontSize: 15),
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: l10n.chatInfoMembersSearchHint,
                  hintStyle: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
            if (_query.isEmpty)
              const SizedBox(width: 12)
            else
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _clearSearch,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Icon(
                    Symbols.close,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _resultCell(StickerItem item) {
    return StickerPeekable(
      peekId: item.id,
      url: item.url,
      lottieUrl: item.lottieUrl,
      tags: item.tags,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _sendFound(item),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: LottieImage(
            url: item.url,
            lottieUrl: item.lottieUrl,
            memCacheWidth: 220,
          ),
        ),
      ),
    );
  }
}

class _StickerSection extends StatefulWidget {
  final String title;
  final VoidCallback? onClear;
  final List<int> stickerIds;
  final int columns;
  final double cell;
  final double headerHeight;
  final Animation<double> shimmer;
  final void Function(StickerItem sticker) onTap;

  const _StickerSection({
    super.key,
    required this.title,
    this.onClear,
    required this.stickerIds,
    required this.columns,
    required this.cell,
    required this.headerHeight,
    required this.shimmer,
    required this.onTap,
  });

  @override
  State<_StickerSection> createState() => _StickerSectionState();
}

class _StickerSectionState extends State<_StickerSection> {
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_StickerSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.stickerIds, widget.stickerIds)) _load();
  }

  Future<void> _load() async {
    final ids = widget.stickerIds;
    await stickersModule.ensureStickers(ids);
    if (!mounted || !listEquals(ids, widget.stickerIds)) return;
    setState(() => _loaded = true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ids = widget.stickerIds;
    final columns = widget.columns;
    final cell = widget.cell;
    final rows = (ids.length / columns).ceil();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: widget.headerHeight,
          child: Padding(
            padding: EdgeInsets.only(
              left: 14,
              right: widget.onClear == null ? 14 : 0,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.onClear != null)
                  IconButton(
                    onPressed: widget.onClear,
                    tooltip: AppLocalizations.of(
                      context,
                    )!.stickerPanelClearRecent,
                    icon: const Icon(Symbols.close),
                    iconSize: 18,
                    color: cs.onSurfaceVariant,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                  ),
              ],
            ),
          ),
        ),
        for (var r = 0; r < rows; r++)
          Row(
            children: [
              for (var c = 0; c < columns; c++)
                SizedBox(
                  width: cell,
                  height: cell,
                  child: r * columns + c < ids.length
                      ? _cell(ids[r * columns + c])
                      : null,
                ),
            ],
          ),
      ],
    );
  }

  Widget _cell(int id) {
    if (!_loaded) {
      return Padding(
        padding: const EdgeInsets.all(6),
        child: _ShimmerBox(shimmer: widget.shimmer),
      );
    }
    final item = stickersModule.cachedSticker(id);
    if (item == null || item.url.isEmpty) return const SizedBox.shrink();
    return StickerPeekable(
      peekId: item.id,
      url: item.url,
      lottieUrl: item.lottieUrl,
      tags: item.tags,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onTap(item),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: LottieImage(
            url: item.url,
            lottieUrl: item.lottieUrl,
            memCacheWidth: 220,
          ),
        ),
      ),
    );
  }
}

class _ShimmerBox extends StatelessWidget {
  final Animation<double> shimmer;

  const _ShimmerBox({required this.shimmer});

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.surfaceContainerHighest;
    return AnimatedBuilder(
      animation: shimmer,
      builder: (context, _) => DecoratedBox(
        decoration: BoxDecoration(
          color: base.withValues(alpha: 0.35 + 0.4 * shimmer.value),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}
