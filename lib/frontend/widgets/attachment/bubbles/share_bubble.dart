import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../../core/utils/haptics.dart';
import '../../../../models/attachment.dart';
import '../../formatted_message_text.dart';
import '../../link_confirm_sheet.dart';
import 'bubble_context.dart';

class ShareBubble extends StatelessWidget {
  final BubbleContext ctx;
  final ShareAttachment share;

  const ShareBubble({super.key, required this.ctx, required this.share});

  static const double _thumbnailSize = 56;
  static const double _wideImageMinWidth = 800;
  static const double _wideImageMinAspect = 1.2;
  static const double _wideImageHeightShare = 0.55;

  @override
  Widget build(BuildContext context) {
    final isMe = ctx.isMe;
    final text = ctx.contentText;
    final hasText = text?.isNotEmpty ?? false;
    final image = share.image;
    final imageUrl = image?.baseUrl ?? image?.previewData ?? '';
    final cardColor = isMe
        ? ctx.cs.onPrimaryContainer.withValues(alpha: 0.08)
        : ctx.cs.surfaceContainerHigh;
    final host =
        share.host ??
        (share.url != null ? Uri.tryParse(share.url!)?.host : null);
    final width = ctx.maxMediaWidth;
    final dpr = MediaQuery.of(ctx.context).devicePixelRatio;
    final imageAspect =
        (image?.width != null && image?.height != null && image!.height! > 0)
        ? image.width! / image.height!
        : 1.0;
    final wideImage =
        imageUrl.isNotEmpty &&
        (image?.width ?? 0) >= _wideImageMinWidth &&
        imageAspect >= _wideImageMinAspect;
    final thumbnail = imageUrl.isNotEmpty && !wideImage;
    final imageHeight = math.min(
      width / imageAspect,
      width * _wideImageHeightShare,
    ).toDouble();

    Widget textBlock({required EdgeInsets padding}) => Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (host != null && host.isNotEmpty) ...[
            Text(
              host,
              style: TextStyle(
                color: isMe ? ctx.cs.onPrimaryContainer : ctx.cs.primary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
          ],
          if (share.title != null && share.title!.isNotEmpty)
            Text(
              share.title!,
              style: TextStyle(
                color: ctx.text,
                fontSize: 14,
                fontWeight: FontWeight.w500,
                height: 1.25,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          if (share.description != null && share.description!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              share.description!,
              style: TextStyle(color: ctx.dim, fontSize: 13, height: 1.25),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );

    final content = wideImage
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              textBlock(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              ),
              CachedNetworkImage(
                imageUrl: imageUrl,
                width: width,
                height: imageHeight,
                fit: BoxFit.cover,
                memCacheWidth: (width * dpr).round(),
                fadeInDuration: const Duration(milliseconds: 120),
                errorWidget: (_, _, _) => const SizedBox.shrink(),
              ),
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Expanded(
                child: textBlock(
                  padding: EdgeInsets.fromLTRB(10, 8, thumbnail ? 8 : 10, 10),
                ),
              ),
              if (thumbnail)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 8, 10, 10),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: CachedNetworkImage(
                      imageUrl: imageUrl,
                      width: _thumbnailSize,
                      height: _thumbnailSize,
                      fit: BoxFit.cover,
                      memCacheWidth: (_thumbnailSize * dpr).round(),
                      fadeInDuration: const Duration(milliseconds: 120),
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
            ],
          );

    final card = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: share.url == null
          ? null
          : () {
              Haptics.tap();
              openMessageLink(ctx.context, share.url!);
            },
      child: Container(
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: content,
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasText) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: FormattedMessageText(
                  text: text!,
                  ranges: ctx.contentFormatRanges,
                  style: TextStyle(color: ctx.text, fontSize: 16, height: 1.3),
                ),
              ),
              const SizedBox(height: 6),
            ],
            card,
            ctx.meta(),
          ],
        ),
      ),
    );
  }
}
