import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:komet/backend/modules/messages.dart';
import 'package:komet/main.dart';

import '../../../../core/utils/download_progress.dart';
import '../../../../core/utils/download_history.dart';
import '../../../../core/utils/file_download.dart';
import '../../../../core/utils/media_cache.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/utils/haptics.dart';
import '../../../../core/media/audio_file_track.dart';
import '../../../../core/media/audio_file_metadata.dart';
import '../../../../core/media/audio_playback_controller.dart';
import '../../../../core/media/media_playback.dart';
import '../../../../core/crypto/chat_crypto_service.dart';
import '../../../../core/crypto/encrypted_photo_cache.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/attachment.dart';
import '../../custom_notification.dart';
import '../../decrypted_photo.dart';
import '../../lottie_morph_toggle.dart';
import '../../photo_viewer.dart';
import '../../share_unopenable_file.dart';
import '../../thumbnail_provider.dart';
import '../../upload_progress_ring.dart';
import 'bubble_context.dart';

typedef FileBubbleAudioMetadataLoader =
    Future<AudioFileMetadataInfo?> Function(String cacheName);

typedef FileBubbleOpener =
    Future<FileDownloadResult> Function(
      String cacheName,
      Future<String?> Function() resolveUrl, {
      void Function(double progress)? onProgress,
      void Function()? onReady,
      DownloadMetadata? download,
    });

class FileBubble extends StatefulWidget {
  final BubbleContext ctx;
  final FileAttachment file;
  final bool fill;
  final FileBubbleOpener openFile;
  final FileBubbleOpener? cacheAudioFile;
  final FileBubbleAudioMetadataLoader? loadAudioMetadata;
  final AudioFileEnricher? enrichAudioFile;
  final AudioFileActivator? activateAudioFile;

  const FileBubble({
    super.key,
    required this.ctx,
    required this.file,
    this.fill = false,
    this.openFile = openCachedFile,
    this.cacheAudioFile,
    this.loadAudioMetadata,
    this.enrichAudioFile,
    this.activateAudioFile,
  });

  static bool isViewableImage(String name) =>
      name.toLowerCase().endsWith('.png') ||
      name.toLowerCase().endsWith('.kce');

  // #***! зашифрованную картинку открывает просмотрщик, в кэше лежит шифр
  static bool holdsEncryptedImage(CachedMessage message, String name) =>
      (message.e2ee == CachedMessage.e2eeFile && message.sealedText != null) ||
      (isViewableImage(name) &&
          ChatCryptoService.instance.isEnabled(
            message.accountId,
            message.chatId,
          ));

  @override
  State<FileBubble> createState() => _FileBubbleState();
}

class _FileBubbleState extends State<FileBubble> {
  static const double _previewWidth = 240;
  static const double _previewHeight = 160;

  bool _opening = false;
  int _activation = 0;

  BubbleContext get ctx => widget.ctx;
  FileAttachment get file => widget.file;

  @override
  Widget build(BuildContext context) {
    final isMe = ctx.isMe;
    final l10n = AppLocalizations.of(context)!;
    final name = file.name ?? l10n.attachmentFileFallback;
    final size = file.size ?? 0;
    final sizeStr = formatBytes(l10n, size);
    final fileId = file.fileId;
    final cacheName = '${fileId}_$name';
    final audioFile = downloadKindForName(name) == DownloadKind.audio;

    final preview = file.preview;
    final previewUrl = preview?.baseUrl ?? preview?.previewData ?? '';
    final previewWidget = _preview(
      name: name,
      cacheName: cacheName,
      previewUrl: previewUrl,
      encrypted: fileId != null && _isEncryptedImage(name),
    );

    return ListenableBuilder(
      listenable: Listenable.merge([
        MediaCache.presence(cacheName),
        MediaDownloadProgress.notifier(cacheName),
        if (audioFile) MediaPlayback.instance.audioFile,
        if (audioFile && AudioPlaybackController.isInitialized)
          AudioPlaybackController.instance.playing,
      ]),
      builder: (context, _) {
        final cached = MediaCache.presence(cacheName).value;
        final progress = MediaDownloadProgress.notifier(cacheName).value;
        final openingFile = _opening && !audioFile;
        final downloading = progress != null;
        final busy = openingFile || downloading;
        final available = fileId != null && ctx.uploadProgress == null;
        final status = progress != null
            ? 'Загрузка ${(progress * 100).round()}%'
            : openingFile
            ? 'Открытие…'
            : cached
            ? 'Открыть'
            : available
            ? 'Скачать'
            : ctx.uploadProgress != null
            ? 'Отправка…'
            : 'Файл недоступен';
        final inner = Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ?previewWidget,
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: isMe ? ctx.systemTint : ctx.cs.primaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: ctx.uploadProgress == null
                        ? Icon(
                            audioFile
                                ? Symbols.audio_file
                                : Symbols.description,
                            color: isMe
                                ? ctx.cs.onPrimaryContainer
                                : ctx.cs.primary,
                            size: 20,
                          )
                        : UploadProgressRing(
                            progress: ctx.uploadProgress!,
                            color: isMe
                                ? ctx.cs.onPrimaryContainer
                                : ctx.cs.primary,
                            size: 38,
                            strokeWidth: 2.4,
                            iconSize: 14,
                            padding: const EdgeInsets.all(4),
                            onCancel: ctx.onCancelUpload,
                          ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          name,
                          style: TextStyle(
                            color: ctx.text,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            height: 1.2,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$status · $sizeStr',
                          style: TextStyle(
                            color: ctx.dim,
                            fontSize: 12,
                            height: 1.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (available)
                    _FileActionButton(
                      cached: cached,
                      downloading: downloading,
                      busy: busy,
                      progress: progress,
                      cachedIcon: audioFile
                          ? _isPlaying(cacheName)
                                ? Symbols.pause
                                : Symbols.play_arrow
                          : Symbols.open_in_new,
                      color: isMe ? ctx.cs.onPrimaryContainer : ctx.cs.primary,
                      background: isMe
                          ? ctx.systemTint
                          : ctx.cs.surfaceContainerHighest,
                      onCancel: () => _cancelDownload(cacheName),
                    ),
                ],
              ),
              if (audioFile && cached)
                _AudioFileMetadataPreview(
                  cacheName: cacheName,
                  fallbackTitle: name,
                  fallbackArtworkUrl: previewUrl,
                  textColor: ctx.text,
                  dimColor: ctx.dim,
                  loader: widget.loadAudioMetadata,
                ),
              if (audioFile)
                _AudioFilePlaybackControl(
                  cacheName: cacheName,
                  color: isMe ? ctx.cs.onPrimaryContainer : ctx.cs.primary,
                  textColor: ctx.dim,
                ),
              ctx.meta(),
            ],
          ),
        );
        final body = widget.fill ? inner : IntrinsicWidth(child: inner);
        final onTap = available ? () => _activate(name, cacheName) : null;
        return Semantics(
          button: true,
          enabled: available && (!busy || downloading),
          label: name,
          value: '$status · $sizeStr',
          hint: downloading
              ? l10n.fileBubbleCancelDownload
              : available && !busy
              ? cached
                    ? 'Открыть файл'
                    : 'Скачать и открыть файл'
              : null,
          onTap: downloading
              ? () => _cancelDownload(cacheName)
              : busy
              ? null
              : onTap,
          excludeSemantics: !audioFile,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: onTap,
            child: body,
          ),
        );
      },
    );
  }

  bool _isPlaying(String cacheName) =>
      MediaPlayback.instance.audioFile.value?.cacheName == cacheName &&
      AudioPlaybackController.isInitialized &&
      AudioPlaybackController.instance.playing.value;

  void _cancelDownload(String cacheName) {
    if (MediaDownloadProgress.notifier(cacheName).value == null) return;
    Haptics.tap();
    MediaDownloadProgress.cancel(cacheName);
    _activation++;
    if (_opening) setState(() => _opening = false);
  }

  Future<void> _activate(String name, String cacheName) async {
    if (_opening || MediaDownloadProgress.notifier(cacheName).value != null) {
      return;
    }
    final run = ++_activation;
    setState(() => _opening = true);
    try {
      if (downloadKindForName(name) == DownloadKind.audio) {
        await _playAudioFile(context, file, name);
      } else if (FileBubble.isViewableImage(name)) {
        await _openInViewer(context, name, cacheName);
      } else {
        await _downloadFile(context, file, name);
      }
    } catch (_) {
      if (mounted) {
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.fileBubbleOpenFailedReason,
        );
      }
    } finally {
      if (mounted && run == _activation) setState(() => _opening = false);
    }
  }

  static const Set<String> _coverExtensions = {
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.webp',
    '.bmp',
    '.heic',
    '.heif',
  };

  Uint8List? get _sealedTicket => ctx.message.e2ee == CachedMessage.e2eeFile
      ? ctx.message.sealedText
      : null;

  static bool _hasCover(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0) return false;
    return _coverExtensions.contains(name.substring(dot).toLowerCase());
  }

  bool _isEncryptedImage(String name) =>
      FileBubble.holdsEncryptedImage(ctx.message, name);

  Widget? _preview({
    required String name,
    required String cacheName,
    required String previewUrl,
    required bool encrypted,
  }) {
    if (encrypted) {
      return DecryptedPhoto(
        accountId: ctx.message.accountId,
        chatId: ctx.message.chatId,
        cacheName: cacheName,
        size: file.size ?? 0,
        urlLoader: _fileUrl,
        sealedTicket: _sealedTicket,
        builder: (view) => _encryptedPreview(view, previewUrl),
      );
    }
    if (previewUrl.isEmpty || !_hasCover(name)) return null;
    return _networkPreview(previewUrl);
  }

  Widget _encryptedPreview(EncryptedPhotoView? view, String previewUrl) {
    final l10n = AppLocalizations.of(ctx.context)!;
    switch (view?.status) {
      case EncryptedPhotoStatus.decrypted:
        return _framed(
          Image.file(
            view!.file!,
            width: _previewWidth,
            height: _previewHeight,
            fit: BoxFit.cover,
            cacheWidth: 480,
            errorBuilder: (_, _, _) => _placeholder(
              icon: Symbols.broken_image,
              label: l10n.fileBubbleCorrupted,
            ),
          ),
        );
      case EncryptedPhotoStatus.plain:
        return previewUrl.isEmpty
            ? const SizedBox.shrink()
            : _networkPreview(previewUrl);
      case EncryptedPhotoStatus.wrongKey:
        return _placeholder(icon: Symbols.lock, label: l10n.fileBubbleWrongKey);
      case EncryptedPhotoStatus.locked:
        return _placeholder(
          icon: Symbols.lock,
          label: l10n.fileBubbleTapToOpen,
        );
      case null:
        return _placeholder();
    }
  }

  Widget _networkPreview(String url) => _framed(
    CachedNetworkImage(
      imageUrl: url,
      memCacheWidth: 480,
      fadeInDuration: const Duration(milliseconds: 120),
      imageBuilder: (context, image) => Image(
        image: image,
        width: _previewWidth,
        height: _previewHeight,
        fit: BoxFit.cover,
      ),
      placeholder: (_, _) =>
          const SizedBox(width: _previewWidth, height: _previewHeight),
      errorWidget: (_, _, _) => const SizedBox.shrink(),
    ),
  );

  Widget _placeholder({IconData? icon, String? label}) => _framed(
    Container(
      width: _previewWidth,
      height: _previewHeight,
      alignment: Alignment.center,
      color: ctx.isMe ? ctx.systemTint : ctx.cs.surfaceContainerHighest,
      child: icon == null
          ? SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2, color: ctx.dim),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 26, color: ctx.dim),
                if (label != null) ...[
                  const SizedBox(height: 6),
                  Text(label, style: TextStyle(color: ctx.dim, fontSize: 12)),
                ],
              ],
            ),
    ),
  );

  Widget _framed(Widget child) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: ClipRRect(borderRadius: BorderRadius.circular(10), child: child),
  );

  String? get _thumbnailUrl =>
      file.preview?.baseUrl ?? file.preview?.previewData ?? file.previewData;

  Future<String?> _fileUrl() {
    final fileId = file.fileId;
    if (fileId == null) return Future.value(null);
    return messagesModule.getFileUrl(
      messageId: ctx.message.id,
      chatId: ctx.message.chatId,
      fileId: fileId,
    );
  }

  Future<void> _openInViewer(
    BuildContext context,
    String name,
    String cacheName,
  ) async {
    final fileId = file.fileId;
    if (fileId == null) return;
    Haptics.tap();

    final ticket = MediaCache.cancellationTicket(cacheName);
    bool cancelled() => MediaCache.isCancelled(cacheName, ticket);
    final report = MediaDownloadProgress.reporter(cacheName);
    File? local = await MediaCache.existing(cacheName);
    final wasCached = local != null;
    if (!wasCached) report(0);
    try {
      if (local == null) {
        final url = await _fileUrl();
        if (url != null && url.isNotEmpty && !cancelled()) {
          local = await MediaCache.getOrDownload(
            cacheName,
            url,
            onProgress: report,
            cancelTicket: ticket,
          );
        }
      }
    } finally {
      if (!wasCached) report(null);
    }

    if (!context.mounted || cancelled()) return;
    if (local == null) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.fileBubbleDownloadFailed,
      );
      return;
    }

    final kind = downloadKindForName(name);
    try {
      await DownloadHistory.record(
        DownloadMetadata(
          cacheName: cacheName,
          name: name,
          kind: kind,
          sourceName: ctx.chatName ?? '',
          thumbnailUrl: _thumbnailUrl,
          expectedSize: file.size ?? 0,
          chatId: ctx.message.chatId,
          messageId: ctx.message.id,
          messageTime: ctx.message.time,
        ),
        local,
      );
    } catch (_) {}

    if (!context.mounted) return;
    final shown = await _decryptIfNeeded(context, local, cacheName);
    if (!context.mounted || shown == null) return;

    await Navigator.of(context).push(
      PhotoViewerRoute(
        builder: (_) => PhotoViewerScreen(
          photos: [PhotoAttachment(localPath: shown.path)],
          chatId: ctx.message.chatId,
          message: ctx.message,
          isFile: true,
        ),
      ),
    );
  }

  Future<File?> _decryptIfNeeded(
    BuildContext context,
    File local,
    String cacheName,
  ) async {
    final accountId = ctx.message.accountId;
    final chatId = ctx.message.chatId;
    final sealedTicket = _sealedTicket;
    if (sealedTicket == null &&
        !ChatCryptoService.instance.isEnabled(accountId, chatId)) {
      return local;
    }

    final view = await EncryptedPhotoCache.instance.resolve(
      accountId: accountId,
      chatId: chatId,
      cacheName: cacheName,
      urlLoader: _fileUrl,
      size: file.size ?? 0,
      sealedTicket: sealedTicket,
    );
    if (!context.mounted) return null;

    switch (view.status) {
      case EncryptedPhotoStatus.decrypted:
        return view.file;
      case EncryptedPhotoStatus.plain:
        return local;
      case EncryptedPhotoStatus.wrongKey:
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.fileBubbleWrongKey,
        );
        return null;
      case EncryptedPhotoStatus.locked:
        showCustomNotification(
          context,
          AppLocalizations.of(context)!.fileBubbleDecryptPhotoFailed,
        );
        return null;
    }
  }

  Future<void> _downloadFile(
    BuildContext context,
    FileAttachment file,
    String name,
  ) async {
    final fileId = file.fileId;
    if (fileId == null) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.fileBubbleUnknownFile,
      );
      return;
    }
    Haptics.tap();

    final cacheName = '${fileId}_$name';
    final cached = MediaCache.presence(cacheName).value;
    final kind = downloadKindForName(name);

    final report = MediaDownloadProgress.reporter(cacheName);
    if (!cached) report(0);
    final result = await widget
        .openFile(
          cacheName,
          () => messagesModule.getFileUrl(
            messageId: ctx.message.id,
            chatId: ctx.message.chatId,
            fileId: fileId,
          ),
          onProgress: report,
          onReady: () => report(null),
          download: DownloadMetadata(
            cacheName: cacheName,
            name: name,
            kind: kind,
            sourceName: ctx.chatName ?? '',
            thumbnailUrl: _thumbnailUrl,
            expectedSize: file.size ?? 0,
            chatId: ctx.message.chatId,
            messageId: ctx.message.id,
            messageTime: ctx.message.time,
          ),
        )
        .whenComplete(() => report(null));
    if (!context.mounted || result.cancelled) return;
    final path = result.path;
    if (result.noAppToOpen && path != null) {
      await shareUnopenableFile(context, path);
      return;
    }
    if (!result.ok) {
      final l10n = AppLocalizations.of(context)!;
      showCustomNotification(
        context,
        l10n.securityLoadError(result.error ?? l10n.fileBubbleOpenFailedReason),
      );
    }
  }

  Future<void> _playAudioFile(
    BuildContext context,
    FileAttachment file,
    String name,
  ) async {
    final fileId = file.fileId;
    if (fileId == null) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.fileBubbleUnknownFile,
      );
      return;
    }
    Haptics.tap();
    final cacheName = '${fileId}_$name';
    final playback = MediaPlayback.instance;
    if (playback.audioFile.value?.cacheName == cacheName &&
        AudioPlaybackController.isInitialized) {
      await AudioPlaybackController.instance.toggle();
      return;
    }
    final cached = MediaCache.presence(cacheName).value;
    final report = MediaDownloadProgress.reporter(cacheName);
    if (!cached) report(0);
    final result = await (widget.cacheAudioFile ?? ensureCachedFile)(
      cacheName,
      _fileUrl,
      onProgress: report,
      onReady: () => report(null),
      download: DownloadMetadata(
        cacheName: cacheName,
        name: name,
        kind: DownloadKind.audio,
        sourceName: ctx.chatName ?? '',
        thumbnailUrl: _thumbnailUrl,
        expectedSize: file.size ?? 0,
        chatId: ctx.message.chatId,
        messageId: ctx.message.id,
        messageTime: ctx.message.time,
      ),
    );
    if (!context.mounted || result.cancelled) return;
    final l10n = AppLocalizations.of(context)!;
    if (!result.ok || result.path == null) {
      showCustomNotification(
        context,
        l10n.securityLoadError(
          result.error ?? l10n.fileBubbleDownloadFailedReason,
        ),
      );
      return;
    }
    try {
      final track = await (widget.enrichAudioFile ?? AudioFileMetadata.enrich)(
        AudioFileTrack(
          cacheName: cacheName,
          path: result.path!,
          name: name,
          sourceName: ctx.chatName ?? '',
          chatId: ctx.message.chatId,
          messageId: ctx.message.id,
          messageTime: ctx.message.time,
          thumbnailUrl: _thumbnailUrl,
        ),
      );
      await (widget.activateAudioFile ?? playback.activateAudioFile)(
        track,
        notificationChannelName: l10n.audioPlaybackChannel,
      );
    } catch (_) {
      if (context.mounted) {
        showCustomNotification(context, l10n.audioPlaybackFailed);
      }
    }
  }
}

class _FileActionButton extends StatelessWidget {
  const _FileActionButton({
    required this.cached,
    required this.downloading,
    required this.busy,
    required this.progress,
    required this.cachedIcon,
    required this.color,
    required this.background,
    required this.onCancel,
  });

  static const double _size = 34;
  static const double _iconSize = 18;
  static const Duration _switch = Duration(milliseconds: 220);

  final bool cached;
  final bool downloading;
  final bool busy;
  final double? progress;
  final IconData cachedIcon;
  final Color color;
  final Color background;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final transfer = downloading || !cached;
    final button = Container(
      width: _size,
      height: _size,
      decoration: BoxDecoration(color: background, shape: BoxShape.circle),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: AnimatedSwitcher(
              duration: _switch,
              child: busy
                  ? Padding(
                      key: const ValueKey('ring'),
                      padding: const EdgeInsets.all(1.5),
                      child: _DownloadRing(progress: progress, color: color),
                    )
                  : const SizedBox.shrink(key: ValueKey('idle')),
            ),
          ),
          AnimatedSwitcher(
            duration: _switch,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(scale: animation, child: child),
            ),
            child: transfer
                ? LottieMorphToggle(
                    key: const ValueKey('transfer'),
                    value: downloading,
                    offIcon: Symbols.download,
                    onIcon: Symbols.close,
                    toOnAsset: 'assets/lottie/ic_download_to_close.json',
                    toOffAsset: 'assets/lottie/ic_close_to_download.json',
                    color: color,
                    size: _iconSize,
                    fill: 0,
                  )
                : Icon(
                    cachedIcon,
                    key: ValueKey(cachedIcon),
                    color: color,
                    size: _iconSize,
                  ),
          ),
        ],
      ),
    );
    if (!downloading) return button;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: onCancel,
      child: button,
    );
  }
}

class _DownloadRing extends StatelessWidget {
  const _DownloadRing({required this.progress, required this.color});

  final double? progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final value = progress;
    final track = color.withValues(alpha: 0.2);
    if (value == null || value <= 0) {
      return CircularProgressIndicator(
        strokeWidth: 2,
        color: color,
        backgroundColor: track,
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(end: value.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOut,
      builder: (context, shown, _) => CircularProgressIndicator(
        strokeWidth: 2,
        value: shown,
        color: color,
        backgroundColor: track,
      ),
    );
  }
}

class _AudioFileMetadataPreview extends StatefulWidget {
  const _AudioFileMetadataPreview({
    required this.cacheName,
    required this.fallbackTitle,
    required this.fallbackArtworkUrl,
    required this.textColor,
    required this.dimColor,
    this.loader,
  });

  final String cacheName;
  final String fallbackTitle;
  final String fallbackArtworkUrl;
  final Color textColor;
  final Color dimColor;
  final FileBubbleAudioMetadataLoader? loader;

  @override
  State<_AudioFileMetadataPreview> createState() =>
      _AudioFileMetadataPreviewState();
}

class _AudioFileMetadataPreviewState extends State<_AudioFileMetadataPreview> {
  late Future<AudioFileMetadataInfo?> _metadata = _load();

  @override
  void didUpdateWidget(covariant _AudioFileMetadataPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cacheName != widget.cacheName ||
        oldWidget.loader != widget.loader) {
      _metadata = _load();
    }
  }

  Future<AudioFileMetadataInfo?> _load() async {
    final loader = widget.loader;
    if (loader != null) return loader(widget.cacheName);
    final file = await MediaCache.existing(widget.cacheName);
    if (file == null) return null;
    return AudioFileMetadata.read(file, cacheName: widget.cacheName);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AudioFileMetadataInfo?>(
      future: _metadata,
      builder: (context, snapshot) {
        final metadata = snapshot.data;
        final title = metadata?.title?.trim();
        final artist = metadata?.artist?.trim();
        final album = metadata?.album?.trim();
        final subtitle = [
          if (artist != null && artist.isNotEmpty) artist,
          if (album != null && album.isNotEmpty && album != artist) album,
        ].join(' · ');
        final artwork = metadata?.artworkUri;
        final fallbackArtwork = widget.fallbackArtworkUrl.trim();
        if ((title == null || title.isEmpty) &&
            subtitle.isEmpty &&
            artwork == null &&
            fallbackArtwork.isEmpty) {
          return const SizedBox.shrink();
        }

        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            children: [
              if (artwork != null || fallbackArtwork.isNotEmpty) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: SizedBox(
                    key: ValueKey('audio-metadata-cover-${widget.cacheName}'),
                    width: 36,
                    height: 36,
                    child: _artwork(artwork, fallbackArtwork),
                  ),
                ),
                const SizedBox(width: 9),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title == null || title.isEmpty
                          ? widget.fallbackTitle
                          : title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.textColor,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        height: 1.15,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: widget.dimColor,
                          fontSize: 11,
                          height: 1.15,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _artwork(Uri? artwork, String fallbackArtwork) {
    if (artwork != null && artwork.scheme == 'file') {
      return Image.file(
        File.fromUri(artwork),
        fit: BoxFit.cover,
        filterQuality: FilterQuality.low,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }
    final url = artwork?.toString() ?? fallbackArtwork;
    return NetworkThumbnail(
      url: url,
      size: 72,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }
}

class _AudioFilePlaybackControl extends StatelessWidget {
  const _AudioFilePlaybackControl({
    required this.cacheName,
    required this.color,
    required this.textColor,
  });

  final String cacheName;
  final Color color;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AudioFileTrack?>(
      valueListenable: MediaPlayback.instance.audioFile,
      builder: (context, track, _) =>
          track?.cacheName != cacheName ||
              !AudioPlaybackController.isInitialized
          ? const SizedBox.shrink()
          : _AudioFileScrubber(color: color, textColor: textColor),
    );
  }
}

class _AudioFileScrubber extends StatefulWidget {
  const _AudioFileScrubber({required this.color, required this.textColor});

  final Color color;
  final Color textColor;

  @override
  State<_AudioFileScrubber> createState() => _AudioFileScrubberState();
}

class _AudioFileScrubberState extends State<_AudioFileScrubber> {
  double? _dragMilliseconds;

  @override
  Widget build(BuildContext context) {
    final audio = AudioPlaybackController.instance;
    return AnimatedBuilder(
      animation: Listenable.merge([audio.position, audio.duration]),
      builder: (context, _) {
        final total = audio.duration.value.inMilliseconds;
        final elapsed = _dragMilliseconds != null
            ? _dragMilliseconds!.round()
            : audio.position.value.inMilliseconds.clamp(
                0,
                total > 0 ? total : 0,
              );
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: [
              Text(
                formatSecondsMmSs(elapsed ~/ 1000),
                style: TextStyle(color: widget.textColor, fontSize: 10),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: widget.color,
                    inactiveTrackColor: widget.color.withValues(alpha: 0.2),
                    thumbColor: widget.color,
                    overlayColor: widget.color.withValues(alpha: 0.12),
                    trackHeight: 2,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 5,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 12,
                    ),
                  ),
                  child: Slider(
                    min: 0,
                    max: total > 0 ? total.toDouble() : 1,
                    value: total > 0 ? elapsed.toDouble() : 0,
                    onChanged: total > 0
                        ? (next) => setState(() => _dragMilliseconds = next)
                        : null,
                    onChangeEnd: total > 0
                        ? (next) {
                            setState(() => _dragMilliseconds = null);
                            audio.seek(Duration(milliseconds: next.round()));
                          }
                        : null,
                  ),
                ),
              ),
              Text(
                formatSecondsMmSs(audio.duration.value.inSeconds),
                style: TextStyle(color: widget.textColor, fontSize: 10),
              ),
            ],
          ),
        );
      },
    );
  }
}
