import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:path/path.dart' as p;

import '../../../../core/media/audio_file_metadata.dart';
import '../../../../core/media/audio_file_track.dart';
import '../../../../core/media/media_playback.dart';
import '../../../../core/utils/download_history.dart';
import '../../../../core/utils/file_opener.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/utils/media_saver.dart';
import '../../../../core/utils/save_file_as.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../widgets/chat_menu_overlay.dart';
import '../../../widgets/confirm_dialog.dart';
import '../../../widgets/custom_notification.dart';
import '../../../widgets/max_link_nav.dart';
import '../../../widgets/share_unopenable_file.dart';
import '../../../widgets/small_spinner.dart';

typedef DownloadAudioMetadataLoader =
    Future<AudioFileMetadataInfo?> Function(DownloadRecord record);

class SearchDownloads extends StatefulWidget {
  const SearchDownloads({
    super.key,
    required this.query,
    this.highlightCacheName,
    this.audioMetadataLoader,
  });

  final String query;
  final String? highlightCacheName;
  final DownloadAudioMetadataLoader? audioMetadataLoader;

  @override
  State<SearchDownloads> createState() => _SearchDownloadsState();
}

class _SearchDownloadsState extends State<SearchDownloads> {
  static const double _estimatedRowHeight = 82;

  late bool _loading = DownloadHistory.records.value.isEmpty;
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _highlightKey = GlobalKey();
  final Map<String, Future<AudioFileMetadataInfo?>> _audioMetadata = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_loading) {
      DownloadHistory.refresh().ignore();
      _revealHighlight();
      return;
    }
    await DownloadHistory.load();
    if (mounted) setState(() => _loading = false);
    await DownloadHistory.refresh();
    _revealHighlight();
  }

  Future<AudioFileMetadataInfo?> _metadataFor(DownloadRecord record) =>
      _audioMetadata.putIfAbsent(record.cacheName, () async {
        final loader = widget.audioMetadataLoader;
        if (loader != null) return await loader(record);
        final file = await DownloadHistory.fileFor(record, touch: false);
        if (file == null) return null;
        return await AudioFileMetadata.read(file, cacheName: record.cacheName);
      });

  List<DownloadRecord> _matching(List<DownloadRecord> records) {
    final query = widget.query.trim().toLowerCase();
    if (query.isEmpty) return records;
    return [
      for (final record in records)
        if (record.name.toLowerCase().contains(query) ||
            record.sourceName.toLowerCase().contains(query))
          record,
    ];
  }

  void _revealHighlight() {
    final cacheName = widget.highlightCacheName;
    if (cacheName == null || cacheName.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final records = _matching(DownloadHistory.records.value);
      final index = records.indexWhere((item) => item.cacheName == cacheName);
      if (index < 0 || !_scrollController.hasClients) return;
      final target = (index * _estimatedRowHeight)
          .clamp(0.0, _scrollController.position.maxScrollExtent)
          .toDouble();
      await _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
      if (!mounted) return;
      final highlighted = _highlightKey.currentContext;
      if (highlighted != null && highlighted.mounted) {
        await Scrollable.ensureVisible(
          highlighted,
          duration: const Duration(milliseconds: 160),
          alignment: 0.35,
        );
      }
    });
  }

  void _openFailed() {
    if (!mounted) return;
    showCustomNotification(
      context,
      AppLocalizations.of(context)!.downloadsOpenFailed,
    );
  }

  Future<void> _open(DownloadRecord record) async {
    final file = await _existingFile(record);
    if (file == null || !mounted) return;
    if (record.kind == DownloadKind.audio) {
      await _play(record, file);
      return;
    }
    final result = await FileOpener.open(file.path);
    if (!mounted || result.opened) return;
    if (result.outcome == FileOpenOutcome.noAppToOpen) {
      await shareUnopenableFile(context, file.path);
      return;
    }
    _openFailed();
  }

  Future<void> _play(DownloadRecord record, File file) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final track = await AudioFileMetadata.enrich(
        AudioFileTrack(
          cacheName: record.cacheName,
          path: file.path,
          name: record.name.trim().isEmpty
              ? l10n.downloadsAudio
              : record.name.trim(),
          sourceName: record.sourceName,
          chatId: record.chatId,
          messageId: record.messageId,
          messageTime: record.messageTime,
          thumbnailUrl: record.thumbnailUrl,
          origin: AudioFileOrigin.downloads,
        ),
      );
      await MediaPlayback.instance.activateAudioFile(
        track,
        notificationChannelName: l10n.audioPlaybackChannel,
      );
    } catch (_) {
      _openFailed();
    }
  }

  Future<File?> _existingFile(DownloadRecord record) async {
    final file = await DownloadHistory.fileFor(record);
    if (file != null || !mounted) return file;
    await DownloadHistory.remove(record.cacheName);
    _openFailed();
    return null;
  }

  Future<void> _saveToGallery(DownloadRecord record) async {
    final file = await _existingFile(record);
    if (file == null || !mounted) return;
    final result = await saveLocalMedia(
      file,
      saveName: _saveName(record),
      kind: record.kind == DownloadKind.video
          ? SaveMediaKind.video
          : SaveMediaKind.image,
    );
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    showCustomNotification(
      context,
      result.ok
          ? l10n.photoViewerSavedToGallery
          : l10n.notificationsSaveFailed(result.errorText(l10n)),
    );
  }

  Future<void> _saveAs(DownloadRecord record) async {
    final file = await _existingFile(record);
    if (file == null || !mounted) return;
    final result = await saveFileAs(
      source: file,
      fileName: _saveName(record),
      dialogTitle: AppLocalizations.of(context)!.photoViewerSaveAs,
    );
    if (!mounted || result.cancelled) return;
    final l10n = AppLocalizations.of(context)!;
    showCustomNotification(
      context,
      result.saved ? l10n.photoViewerFileSaved : l10n.photoViewerSaveFileFailed,
    );
  }

  bool _fitsGallery(DownloadRecord record) =>
      savesToGallery &&
      const {
        DownloadKind.photo,
        DownloadKind.video,
        DownloadKind.gif,
      }.contains(record.kind);

  bool _hasMessage(DownloadRecord record) =>
      record.chatId != null && record.messageId?.isNotEmpty == true;

  void _goToMessage(DownloadRecord record) {
    final chatId = record.chatId;
    if (chatId == null || !_hasMessage(record)) return;
    openChatAtMessage(
      context,
      chatId,
      messageId: record.messageId,
      messageTime: record.messageTime,
    ).ignore();
  }

  String _saveName(DownloadRecord record) {
    final name = record.name.trim();
    if (name.isNotEmpty) return p.basename(name);
    final extension = p.extension(record.cacheName);
    final stamp = record.downloadedAt > 0
        ? record.downloadedAt
        : DateTime.now().millisecondsSinceEpoch;
    return switch (record.kind) {
      DownloadKind.photo =>
        'IMG_$stamp${extension.isEmpty ? '.jpg' : extension}',
      DownloadKind.video =>
        'VID_$stamp${extension.isEmpty ? '.mp4' : extension}',
      DownloadKind.gif => 'GIF_$stamp${extension.isEmpty ? '.gif' : extension}',
      DownloadKind.audio =>
        'AUD_$stamp${extension.isEmpty ? '.ogg' : extension}',
      DownloadKind.file => p.basename(record.cacheName),
    };
  }

  Future<void> _clearHistory() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.downloadsClearTitle,
      message: l10n.downloadsClearBody,
      confirmLabel: l10n.downloadsClearConfirm,
      cancelLabel: MaterialLocalizations.of(context).cancelButtonLabel,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await DownloadHistory.clear();
    if (mounted) showCustomNotification(context, l10n.downloadsHistoryCleared);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    if (_loading) {
      return Center(child: SmallSpinner(size: 28, color: cs.primary));
    }
    return ValueListenableBuilder<List<DownloadRecord>>(
      valueListenable: DownloadHistory.records,
      builder: (context, all, _) {
        if (all.isEmpty) {
          return _DownloadsHint(
            icon: Symbols.download,
            label: l10n.downloadsEmpty,
          );
        }
        final records = _matching(all);
        if (records.isEmpty) {
          return _DownloadsHint(
            icon: Symbols.search_off,
            label: l10n.searchFilesNotFound,
          );
        }
        return ListView.builder(
          key: const ValueKey('downloads-list'),
          controller: _scrollController,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.only(bottom: 32),
          itemCount: records.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return _DownloadsHeader(
                title: l10n.searchFilesDownloaded,
                actionLabel: l10n.searchRecentClear,
                onAction: _clearHistory,
              );
            }
            final record = records[index - 1];
            final highlighted = record.cacheName == widget.highlightCacheName;
            return _DownloadTile(
              key: highlighted
                  ? _highlightKey
                  : ValueKey('download-${record.cacheName}'),
              record: record,
              highlighted: highlighted,
              divider: index < records.length,
              audioMetadata: record.kind == DownloadKind.audio
                  ? _metadataFor(record)
                  : null,
              onTap: () => _open(record),
              onSaveToGallery: _fitsGallery(record)
                  ? () => _saveToGallery(record)
                  : null,
              onSaveAs: () => _saveAs(record),
              onGoToMessage: _hasMessage(record)
                  ? () => _goToMessage(record)
                  : null,
            );
          },
        );
      },
    );
  }
}

class _DownloadsHeader extends StatelessWidget {
  const _DownloadsHeader({
    required this.title,
    required this.actionLabel,
    required this.onAction,
  });

  final String title;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: cs.primary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            key: const ValueKey('downloads-clear'),
            onPressed: onAction,
            child: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}

class _DownloadsHint extends StatelessWidget {
  const _DownloadsHint({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: cs.outline),
            const SizedBox(height: 12),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.outline, fontSize: 15),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadTile extends StatelessWidget {
  final DownloadRecord record;
  final bool highlighted;
  final bool divider;
  final Future<AudioFileMetadataInfo?>? audioMetadata;
  final VoidCallback onTap;
  final VoidCallback? onSaveToGallery;
  final VoidCallback onSaveAs;
  final VoidCallback? onGoToMessage;

  const _DownloadTile({
    super.key,
    required this.record,
    required this.highlighted,
    required this.divider,
    required this.audioMetadata,
    required this.onTap,
    required this.onSaveToGallery,
    required this.onSaveAs,
    required this.onGoToMessage,
  });

  void _openMenu(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final l10n = AppLocalizations.of(context)!;
    showChatMenu(
      context: context,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      items: [
        if (onGoToMessage != null)
          ChatMenuItem(
            icon: Symbols.visibility,
            label: l10n.sharedGoToMessage,
            onTap: onGoToMessage,
          ),
        if (onSaveToGallery != null)
          ChatMenuItem(
            icon: Symbols.photo_library,
            label: l10n.photoViewerSaveToGallery,
            onTap: onSaveToGallery,
          ),
        ChatMenuItem(
          icon: Symbols.download,
          label: l10n.photoViewerSaveAs,
          onTap: onSaveAs,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<AudioFileMetadataInfo?>(
    future: audioMetadata,
    builder: (context, snapshot) => _build(context, snapshot.data),
  );

  Widget _build(BuildContext context, AudioFileMetadataInfo? metadata) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final metadataSource = metadata?.artist?.trim().isNotEmpty == true
        ? metadata!.artist!.trim()
        : metadata?.album?.trim().isNotEmpty == true
        ? metadata!.album!.trim()
        : null;
    final source =
        metadataSource ??
        (record.sourceName.trim().isEmpty
            ? l10n.downloadsUnknownSource
            : record.sourceName.trim());
    final stamp = record.downloadedAt > 0
        ? formatChatListStamp(
            l10n,
            DateTime.fromMillisecondsSinceEpoch(record.downloadedAt),
          )
        : '';
    return AnimatedContainer(
      key: highlighted
          ? ValueKey('download-highlight-${record.cacheName}')
          : null,
      duration: const Duration(milliseconds: 240),
      color: highlighted ? cs.primary.withValues(alpha: 0.14) : null,
      child: Builder(
        builder: (rowContext) => InkWell(
          onTap: onTap,
          onLongPress: () => _openMenu(rowContext),
          onSecondaryTap: () => _openMenu(rowContext),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DownloadPreview(
                  record: record,
                  artworkUri: metadata?.artworkUri,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: divider
                          ? Border(
                              bottom: BorderSide(
                                color: cs.outlineVariant.withValues(alpha: 0.4),
                                width: 0.5,
                              ),
                            )
                          : null,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _title(l10n, metadata),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: cs.onSurface,
                                    fontSize: 17,
                                    height: 1.2,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    Icon(
                                      Symbols.arrow_downward,
                                      size: 15,
                                      weight: 600,
                                      color: cs.primary,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        '${formatBytes(l10n, record.size)} • $source',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: cs.onSurfaceVariant,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (stamp.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                stamp,
                                style: TextStyle(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _title(AppLocalizations l10n, AudioFileMetadataInfo? metadata) {
    final metadataTitle = metadata?.title?.trim();
    if (metadataTitle != null && metadataTitle.isNotEmpty) return metadataTitle;
    if (record.name.trim().isNotEmpty) return record.name.trim();
    return switch (record.kind) {
      DownloadKind.photo => l10n.downloadsPhoto,
      DownloadKind.video => l10n.downloadsVideo,
      DownloadKind.gif => l10n.downloadsGif,
      DownloadKind.audio => l10n.downloadsAudio,
      DownloadKind.file => l10n.downloadsFile,
    };
  }
}

class _DownloadPreview extends StatefulWidget {
  final DownloadRecord record;
  final Uri? artworkUri;

  const _DownloadPreview({required this.record, this.artworkUri});

  @override
  State<_DownloadPreview> createState() => _DownloadPreviewState();
}

class _DownloadPreviewState extends State<_DownloadPreview> {
  static const double _size = 58;

  late Future<File?> _file = DownloadHistory.fileFor(
    widget.record,
    touch: false,
  );

  @override
  void didUpdateWidget(_DownloadPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.record.cacheName != widget.record.cacheName) {
      _file = DownloadHistory.fileFor(widget.record, touch: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final artwork = widget.artworkUri;
    final preview = widget.record.thumbnailUrl;
    final glyph = _FileTypeGlyph(record: widget.record, size: _size);
    Widget framed(Widget child) => ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(dimension: _size, child: child),
    );
    if (artwork?.scheme == 'file') {
      return framed(
        Image.file(
          File.fromUri(artwork!),
          fit: BoxFit.cover,
          cacheWidth: 160,
          errorBuilder: (_, _, _) => glyph,
        ),
      );
    }
    if (preview != null && preview.isNotEmpty) {
      return framed(
        CachedNetworkImage(
          imageUrl: preview,
          fit: BoxFit.cover,
          memCacheWidth: 160,
          errorWidget: (_, _, _) => glyph,
        ),
      );
    }
    if (widget.record.kind != DownloadKind.photo &&
        widget.record.kind != DownloadKind.gif) {
      return glyph;
    }
    return FutureBuilder<File?>(
      future: _file,
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null) return glyph;
        return framed(
          Image.file(
            file,
            fit: BoxFit.cover,
            cacheWidth: 160,
            errorBuilder: (_, _, _) => glyph,
          ),
        );
      },
    );
  }
}

class _FileTypeGlyph extends StatelessWidget {
  const _FileTypeGlyph({required this.record, required this.size});

  final DownloadRecord record;
  final double size;

  static const Color _blue = Color(0xFF3D9BE9);
  static const Color _green = Color(0xFF45B25B);
  static const Color _red = Color(0xFFE5534B);
  static const Color _orange = Color(0xFFF0A23B);
  static const Color _violet = Color(0xFF8C68D8);

  static const Map<String, Color> _byExtension = {
    'apk': _green,
    'xapk': _green,
    'apks': _green,
    'xls': _green,
    'xlsx': _green,
    'csv': _green,
    'ods': _green,
    'pdf': _red,
    'ppt': _red,
    'pptx': _red,
    'key': _red,
    'zip': _orange,
    'rar': _orange,
    '7z': _orange,
    'tar': _orange,
    'gz': _orange,
    'xz': _orange,
  };

  String get _extension {
    final source = record.name.trim().isNotEmpty
        ? record.name
        : record.cacheName;
    final extension = p.extension(source).replaceFirst('.', '').toLowerCase();
    return extension.length > 4 ? extension.substring(0, 4) : extension;
  }

  Color get _color {
    final byExtension = _byExtension[_extension];
    if (byExtension != null) return byExtension;
    return record.kind == DownloadKind.audio ? _violet : _blue;
  }

  IconData get _kindIcon => switch (record.kind) {
    DownloadKind.photo => Symbols.image,
    DownloadKind.video => Symbols.movie,
    DownloadKind.gif => Symbols.gif_box,
    DownloadKind.audio => Symbols.music_note,
    DownloadKind.file => Symbols.description,
  };

  @override
  Widget build(BuildContext context) {
    final extension = _extension;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Symbols.draft, fill: 1, size: size, color: _color),
          Padding(
            padding: EdgeInsets.only(top: size * 0.12),
            child: extension.isEmpty
                ? Icon(_kindIcon, color: Colors.white, size: size * 0.32)
                : Text(
                    extension,
                    maxLines: 1,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      height: 1,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
