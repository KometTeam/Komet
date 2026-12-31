import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../backend/modules/messages.dart';
import '../../../../core/config/app_colors.dart';
import '../../../../core/config/komet_settings.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/utils/text_format.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../models/attachment.dart';
import '../../../../models/upload_bytes.dart';
import '../../formatted_message_text.dart';
import '../../selectable_message_text.dart';
import '../../sending_clock_icon.dart';
import '../../photo_viewer.dart';
import 'meta_marks.dart';

enum MessageType { text, attachment, voice, control }

enum BubbleShape { singleTop, singleBottom, singleMiddle, groupedMiddle }

typedef ForwardedSourceTap =
    void Function(ForwardedMessageAttachment forwarded);

final Expando<({bool full, String text})> _clockTextCache = Expando();

class BubblePresentation {
  final String? text;
  final List<FormatRange> formatRanges;
  final String? sourceMessageId;
  final int? sourceChatId;

  const BubblePresentation({
    this.text,
    this.formatRanges = const [],
    this.sourceMessageId,
    this.sourceChatId,
  });
}

({IconData icon, Color color}) messageStatusVisual(
  String? status, {
  required Color dimColor,
  Color readColor = kReadReceiptBlue,
  Color errorColor = Colors.redAccent,
}) {
  switch (status) {
    case 'sending':
    case 'pending':
    case 'scheduled':
      return (icon: Symbols.schedule, color: dimColor);
    case null:
    case 'sent':
      return (icon: Symbols.check, color: dimColor);
    case 'delivered':
      return (icon: Symbols.done_all, color: dimColor);
    case 'read':
      return (icon: Symbols.done_all, color: readColor);
    case 'error':
      return (icon: Symbols.error, color: errorColor);
    default:
      return (icon: Symbols.check, color: dimColor);
  }
}

class BubbleContext {
  static const double photoMaxSize = 280.0;
  static const double photoMinSize = 100.0;
  static const double captionedMediaMinWidth = 200.0;
  static const double photoBorderRadius = 12.0;
  static const double bubbleBorderRadius = 20.0;
  static const double captionPaddingHorizontal = 10.0;
  static const double captionPaddingRight = 6.0;
  static const double captionPaddingTop = 6.0;
  static const double compactTimePadding = 8.0;

  final BuildContext context;
  final ColorScheme cs;
  final Color text;
  final Color dim;
  final BubbleShape shape;
  final MessageType contentType;
  final bool hasPhotoWithCaption;
  final bool hasMultiplePhotosNoCaption;
  final Map? reactionInfo;
  final ValueListenable<int?>? views;

  final CachedMessage message;
  final bool isMe;
  final bool showsStatus;
  final int myId;
  final String chatType;
  final int? chatId;
  final String? chatName;
  final PhotoViewerActions? photoActions;
  final String? overrideStatus;
  final ValueListenable<int>? otherReadTime;
  final ValueListenable<List<UploadBytes>>? uploadProgress;
  final VoidCallback? onCancelUpload;
  final void Function(int index)? onCancelUploadItem;
  final void Function(StickerAttachment sticker)? onStickerTap;
  final ForwardedSourceTap? onForwardedSourceTap;
  final BubblePresentation? presentation;
  final bool metaInFooter;
  final bool likelyForwarded;
  final Widget Function(Widget)? selectable;
  final Widget Function(Widget)? selectionScope;
  final double maxMediaWidth;
  final double mediaMaxHeight;

  BubbleContext({
    required this.context,
    required this.cs,
    required this.text,
    required this.shape,
    required this.contentType,
    required this.hasPhotoWithCaption,
    required this.hasMultiplePhotosNoCaption,
    required this.message,
    required this.isMe,
    bool? showsStatus,
    required this.myId,
    required this.chatType,
    this.chatId,
    this.chatName,
    this.photoActions,
    this.overrideStatus,
    this.otherReadTime,
    this.uploadProgress,
    this.onCancelUpload,
    this.onCancelUploadItem,
    this.onStickerTap,
    this.onForwardedSourceTap,
    this.reactionInfo,
    this.views,
    this.presentation,
    this.metaInFooter = false,
    this.likelyForwarded = false,
    this.selectable,
    this.selectionScope,
    this.maxMediaWidth = 560,
    double? mediaMaxHeight,
  }) : mediaMaxHeight = mediaMaxHeight ?? maxMediaWidth,
       dim = text.withValues(alpha: 0.7),
       showsStatus = showsStatus ?? isMe;

  static Size containedSize(Size box, double aspect) {
    if (aspect <= 0 || box.isEmpty) return box;
    return box.width / box.height > aspect
        ? Size(box.height * aspect, box.height)
        : Size(box.width, box.width / aspect);
  }

  static Size mediaBoxSize({
    required double aspect,
    required bool hasCaption,
    required double maxWidth,
    required double maxHeight,
    bool fitWidth = false,
  }) {
    final minWidth = hasCaption ? captionedMediaMinWidth : photoMinSize;
    final boxWidth = fitWidth
        ? math.min(maxWidth, math.max(minWidth, maxHeight * aspect))
        : maxWidth;
    return Size(
      boxWidth,
      math.min(maxHeight, math.max(photoMinSize, boxWidth / aspect)),
    );
  }

  String? get contentText =>
      presentation == null ? message.text : presentation!.text;

  List<FormatRange> get contentFormatRanges =>
      presentation == null ? message.formatRanges : presentation!.formatRanges;

  String get sourceMessageId => presentation?.sourceMessageId ?? message.id;

  int get sourceChatId => presentation?.sourceChatId ?? message.chatId;

  BubbleContext withPresentation(BubblePresentation value) => _copy(
    presentation: value,
    selectable: selectable,
    selectionScope: selectionScope,
  );

  BubbleContext insideSelectionScope() => _copy(
    presentation: presentation,
    selectable: selectable == null ? null : _markSelectable,
    selectionScope: null,
  );

  static Widget _markSelectable(Widget child) =>
      SelectableTextMark(child: child);

  BubbleContext _copy({
    required BubblePresentation? presentation,
    required Widget Function(Widget)? selectable,
    required Widget Function(Widget)? selectionScope,
  }) => BubbleContext(
    context: context,
    cs: cs,
    text: text,
    shape: shape,
    contentType: contentType,
    hasPhotoWithCaption: hasPhotoWithCaption,
    hasMultiplePhotosNoCaption: hasMultiplePhotosNoCaption,
    message: message,
    isMe: isMe,
    showsStatus: showsStatus,
    myId: myId,
    chatType: chatType,
    chatId: chatId,
    chatName: chatName,
    photoActions: photoActions,
    overrideStatus: overrideStatus,
    otherReadTime: otherReadTime,
    uploadProgress: uploadProgress,
    onCancelUpload: onCancelUpload,
    onCancelUploadItem: onCancelUploadItem,
    onStickerTap: onStickerTap,
    onForwardedSourceTap: onForwardedSourceTap,
    reactionInfo: reactionInfo,
    views: views,
    presentation: presentation,
    metaInFooter: metaInFooter,
    likelyForwarded: likelyForwarded,
    selectable: selectable,
    selectionScope: selectionScope,
    maxMediaWidth: maxMediaWidth,
    mediaMaxHeight: mediaMaxHeight,
  );

  String get clockText {
    final full = KometSettings.fullTimestamp.value;
    final displayTime = message.isDelayed
        ? (message.delayedTimeToFire ?? message.time)
        : message.time;
    final cached = _clockTextCache[message];
    if (cached != null && cached.full == full && !message.isDelayed) {
      return cached.text;
    }
    final t = formatClock(
      DateTime.fromMillisecondsSinceEpoch(displayTime),
      withSeconds: full,
    );
    if (!message.isDelayed) {
      _clockTextCache[message] = (full: full, text: t);
    }
    return t;
  }

  String get timeLabel => message.status == 'EDITED'
      ? AppLocalizations.of(context)!.messageBubbleEditedTime(clockText)
      : clockText;

  Color get systemTint => cs.onPrimaryContainer.withValues(alpha: 0.12);

  List<Widget> metaMarks(Color color, {double fontSize = 11}) {
    final typingMs = message.typingMs;
    final views = this.views;
    return [
      if (message.isPinned)
        PinMark(forMe: message.isPinnedForMe, color: color, fontSize: fontSize),
      if (message.isDelayed && !message.delayedNotifySender)
        SilentScheduledMark(color: color, size: fontSize + 1),
      if (likelyForwarded) LikelyForwardedMark(color: color),
      if (typingMs != null) TypingTimeMark(typingMs: typingMs, color: color),
      if (views != null)
        ViewsMark(views: views, color: color, fontSize: fontSize),
    ];
  }

  Widget caption() {
    final style = TextStyle(color: text, fontSize: 16, height: 1.3);
    final captionText = contentText;
    final ranges = contentFormatRanges;
    final Widget body;
    if (FormattedMessageText.isFormatted(captionText, ranges)) {
      body = FormattedMessageText(
        text: captionText!,
        ranges: ranges,
        style: style,
      );
    } else {
      body = Text(captionText ?? '', style: style);
    }
    final wrap = selectable;
    return wrap == null ? body : wrap(body);
  }

  Widget meta() => metaInFooter ? const SizedBox.shrink() : _metaRow();

  Widget footerMeta() => _metaRow();

  Widget _metaRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          ...metaMarks(dim),
          Text(timeLabel, style: TextStyle(color: dim, fontSize: 11)),
          if (showsStatus) ...[const SizedBox(width: 4), statusIcon()],
          if (message.deleted) ...[const SizedBox(width: 4), deletedIcon()],
        ],
      ),
    );
  }

  static const EdgeInsets _overlayChipPadding = EdgeInsets.symmetric(
    horizontal: 6,
    vertical: 3,
  );
  static const BorderRadius _overlayChipRadius = BorderRadius.all(
    Radius.circular(4),
  );
  static const TextStyle _overlayChipText = TextStyle(
    color: Colors.white,
    fontSize: 10,
    fontWeight: FontWeight.w500,
  );

  BoxDecoration get _overlayChipDecoration => BoxDecoration(
    color: Colors.black.withValues(alpha: isMe ? 0.4 : 0.5),
    borderRadius: _overlayChipRadius,
  );

  Widget overlayLabel(String text) => Container(
    padding: _overlayChipPadding,
    decoration: _overlayChipDecoration,
    child: Text(
      text,
      style: _overlayChipText.copyWith(fontWeight: FontWeight.w700),
    ),
  );

  Widget compactTime() {
    if (metaInFooter) return const SizedBox.shrink();

    return Container(
      padding: _overlayChipPadding,
      decoration: _overlayChipDecoration,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ...metaMarks(Colors.white),
          Text(timeLabel, style: _overlayChipText),
          if (message.deleted) ...[
            const SizedBox(width: 3),
            const Icon(Symbols.delete, size: 11, color: Colors.white),
          ],
          if (showsStatus) ...[
            const SizedBox(width: 3),
            statusIcon(color: Colors.white, size: 12),
          ],
        ],
      ),
    );
  }

  Widget deletedIcon() => Icon(Symbols.delete, size: 13, color: dim);

  Widget statusIcon({Color? color, double size = 14}) {
    final base = overrideStatus ??
        (message.isDelayed ? 'scheduled' : message.status);
    final rt = otherReadTime;
    if (rt == null) return _statusIconFor(base, color: color, size: size);
    return ValueListenableBuilder<int>(
      valueListenable: rt,
      builder: (context, readTime, _) => _statusIconFor(
        _readUpgradedStatus(base, readTime),
        color: color,
        size: size,
      ),
    );
  }

  String? _readUpgradedStatus(String? base, int readTime) {
    if ((base == null || base == 'sent') &&
        readTime > 0 &&
        readTime >= message.time) {
      return 'read';
    }
    return base;
  }

  Widget _statusIconFor(String? status, {Color? color, double size = 14}) {
    final v = messageStatusVisual(status, dimColor: color ?? dim);
    if (isSendingStatus(status)) {
      return SendingClockIcon(color: v.color, size: size);
    }
    return Icon(v.icon, size: size, color: v.color);
  }
}
