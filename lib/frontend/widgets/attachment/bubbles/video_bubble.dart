import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:komet/main.dart';

import '../../../../core/media/preview_image.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/utils/haptics.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/attachment.dart';
import '../../custom_notification.dart';
import '../../upload_bytes_label.dart';
import '../../upload_progress_ring.dart';
import '../../../../core/config/komet_settings.dart';
import '../../../../core/media/auto_download_gate.dart';
import '../../photo_viewer.dart';
import '../../text_with_meta.dart';
import 'bubble_context.dart';
import 'blurred_backdrop.dart';
import 'media_autoplay.dart';
import 'video_note_bubble.dart';

class VideoBubble extends StatelessWidget {
  final BubbleContext ctx;
  final VideoAttachment video;

  const VideoBubble({super.key, required this.ctx, required this.video});

  @override
  Widget build(BuildContext context) {
    final message = ctx.message;
    if (video.isNote) {
      return VideoNoteBubble(
        attachment: video,
        messageId: message.id,
        chatId: message.chatId,
        sourceMessageId: ctx.sourceMessageId,
        sourceChatId: ctx.sourceChatId,
        senderId: message.senderId,
        isMe: ctx.isMe,
        time: message.time,
        cs: ctx.cs,
        textColor: ctx.text,
        meta: ctx.meta(),
        uploadProgress: ctx.uploadProgress,
        onCancelUpload: ctx.onCancelUpload,
      );
    }
    final hasMessageCaption = ctx.contentText?.isNotEmpty ?? false;
    final resolvedCaption = hasMessageCaption ? ctx.caption() : null;
    final hasCaption = resolvedCaption != null;
    final thumb = video.thumbnail;
    final durationMs = video.duration;
    final previewUrl = (thumb != null && thumb.isNotEmpty)
        ? thumb
        : (video.baseUrl != null && video.baseUrl!.isNotEmpty)
        ? video.baseUrl!
        : (video.previewData ?? '');

    final h = video.height;
    final videoWidth = video.width;
    final aspect = (videoWidth != null &&
            h != null &&
            videoWidth > 0 &&
            h > 0)
        ? videoWidth / h
        : 16 / 9;
    final box = BubbleContext.mediaBoxSize(
      width: videoWidth?.toDouble(),
      height: h?.toDouble(),
      hasCaption: hasCaption,
      maxWidth: ctx.maxMediaWidth,
      maxHeight: ctx.mediaMaxHeight,
    );
    final shown = BubbleContext.containedSize(box, aspect);
    final width = box.width;
    final dpr = MediaQuery.of(ctx.context).devicePixelRatio;

    Widget placeholder() => Container(
      width: shown.width,
      height: shown.height,
      color: ctx.cs.surfaceContainerHighest,
      child: Icon(Symbols.videocam, size: 48, color: ctx.cs.onSurfaceVariant),
    );

    final localThumb = dataUriImage(video, video.previewData);
    final awaitsPreviewLoad =
        previewUrl.isNotEmpty &&
        !previewUrl.startsWith('data:') &&
        !AutoDownloadGate.allows(
          KometSettings.autoDownloadVideo.value,
          previewUrl,
        );
    final uploading = ctx.uploadProgress;

    Widget previewImage() {
      if (previewUrl.isNotEmpty && !previewUrl.startsWith('data:')) {
        return ListenableBuilder(
          listenable: Listenable.merge([
            AutoDownloadGate.listen(previewUrl),
            KometSettings.autoDownloadVideo,
          ]),
          builder: (context, _) {
            final autoDownload = KometSettings.autoDownloadVideo.value;
            if (!AutoDownloadGate.allows(autoDownload, previewUrl)) {
              if (!AutoDownloadGate.awaitsTap(autoDownload, previewUrl)) {
                return placeholder();
              }
              return SizedBox(
                width: shown.width,
                height: shown.height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    placeholder(),
                    Center(
                      child: GestureDetector(
                        onTap: () => AutoDownloadGate.loadManually(previewUrl),
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: const BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Symbols.download,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }
            return CachedNetworkImage(
              imageUrl: previewUrl,
              width: shown.width,
              height: shown.height,
              fit: BoxFit.cover,
              memCacheWidth: (shown.width * dpr).round(),
              fadeInDuration: Duration.zero,
              placeholderFadeInDuration: Duration.zero,
              errorWidget: (_, _, _) => localThumb == null
                  ? placeholder()
                  : Image(
                      image: localThumb,
                      width: shown.width,
                      height: shown.height,
                      fit: BoxFit.cover,
                    ),
            );
          },
        );
      }
      if (localThumb != null) {
        return Image(
          image: localThumb,
          width: shown.width,
          height: shown.height,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => placeholder(),
        );
      }
      return placeholder();
    }

    ImageProvider? backdropSource() {
      if (localThumb != null) return localThumb;
      if (previewUrl.isEmpty || previewUrl.startsWith('data:')) return null;
      return AutoDownloadGate.allows(
        KometSettings.autoDownloadVideo.value,
        previewUrl,
      )
          ? CachedNetworkImageProvider(previewUrl)
          : null;
    }

    Widget previewSurface() {
      Widget content() {
        final sharp = previewImage();
        if (shown == box) return sharp;
        return SizedBox(
          width: box.width,
          height: box.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              BlurredBackdrop(
                source: backdropSource(),
                fallback: ctx.cs.surfaceContainerHighest,
              ),
              Center(child: sharp),
            ],
          ),
        );
      }

      if (previewUrl.isEmpty || previewUrl.startsWith('data:')) {
        return content();
      }
      return ListenableBuilder(
        listenable: AutoDownloadGate.listen(previewUrl),
        builder: (_, _) => content(),
      );
    }

    final preview = ClipRRect(
      borderRadius: BorderRadius.circular(BubbleContext.photoBorderRadius),
      child: MediaAutoplay(
        clip: AutoplayClip.video(
          video,
          messageId: ctx.sourceMessageId,
          chatId: ctx.sourceChatId,
        ),
        manualLoadKey: previewUrl.isEmpty || previewUrl.startsWith('data:')
            ? null
            : previewUrl,
        suspended: uploading != null,
        builder: (context, surface, playing) => Stack(
          children: [
            previewSurface(),
            Positioned.fill(
              child: Center(
                child: SizedBox.fromSize(size: shown, child: surface),
              ),
            ),
            if (uploading != null) ...[
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.35),
                  child: Center(
                    child: UploadProgressRing(
                      progress: uploading,
                      color: Colors.white,
                      trackColor: Colors.white24,
                      onCancel: ctx.onCancelUpload,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 6,
                top: 6,
                right: 6,
                child: UploadBytesLabel(progress: uploading),
              ),
            ] else
              Positioned.fill(
                child: Center(
                  child: AnimatedOpacity(
                    opacity: playing ? 0 : 1,
                    duration: const Duration(milliseconds: 200),
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: const BoxDecoration(
                        color: Colors.black54,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Symbols.play_arrow,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                  ),
                ),
              ),
            if (durationMs != null && durationMs > 0)
              Positioned(
                left: 6,
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        formatSecondsMmSs((durationMs / 1000).round()),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                      if (playing) ...[
                        const SizedBox(width: 4),
                        const Icon(
                          Symbols.volume_off,
                          color: Colors.white,
                          size: 13,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            if (uploading == null)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (awaitsPreviewLoad) {
                      AutoDownloadGate.loadManually(previewUrl);
                      return;
                    }
                    _playVideo(ctx.context, video);
                  },
                ),
              ),
          ],
        ),
      ),
    );

    if (!hasCaption) {
      return Stack(
        children: [
          preview,
          Positioned(
            bottom: BubbleContext.compactTimePadding,
            right: BubbleContext.compactTimePadding,
            child: ctx.compactTime(),
          ),
        ],
      );
    }

    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          preview,
          Padding(
            padding: const EdgeInsets.only(
              left: BubbleContext.captionPaddingHorizontal,
              right: BubbleContext.captionPaddingRight,
              top: BubbleContext.captionPaddingTop,
              bottom: 6,
            ),
            child: TextWithMeta(
              text: resolvedCaption,
              meta: ctx.meta(),
              fillWidth: true,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _playVideo(BuildContext context, VideoAttachment video) =>
      openVideoPlayer(ctx, video);
}

// #***! общий вход в плеер, зовут и одиночное видео и плитка альбома
Future<void> openVideoPlayer(BubbleContext ctx, VideoAttachment video) async {
  final context = ctx.context;
  final videoId = video.videoId;
  final token = video.videoToken;
  if (videoId == null || token == null) {
    showCustomNotification(
      context,
      AppLocalizations.of(context)!.videoBubbleOpenFailed,
    );
    return;
  }
  Haptics.tap();

  final sources = await messagesModule.getVideoSources(
    messageId: ctx.sourceMessageId,
    chatId: ctx.sourceChatId,
    token: token,
    videoId: videoId,
  );
  if (!context.mounted) return;
  if (sources.isEmpty) {
    showCustomNotification(
      context,
      AppLocalizations.of(context)!.videoBubbleLoadFailed,
    );
    return;
  }

  Navigator.of(context).push(
    PhotoViewerRoute(
      builder: (_) => PhotoViewerScreen.video(
        attachment: video,
        initialVideoSources: sources,
        chatId: ctx.message.chatId,
        message: ctx.message,
        actions: ctx.photoActions,
        sourceName: ctx.chatName,
        videoUserAgentProvider: () => api.session?.userAgent(),
      ),
    ),
  );
}
