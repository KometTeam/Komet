import 'package:flutter/material.dart';

import '../../../../backend/modules/polls.dart';
import '../../../../main.dart' show pollsModule;
import '../../../../models/attachment.dart';
import '../../poll_view.dart';
import 'bubble_context.dart';
import 'photo_bubble.dart';

class PollBubble extends StatelessWidget {
  final BubbleContext ctx;
  final PollAttachment poll;
  final List<MessageAttachment> cover;
  final bool hasContentAbove;

  const PollBubble({
    super.key,
    required this.ctx,
    required this.poll,
    this.cover = const [],
    this.hasContentAbove = false,
  });

  bool get _canEnd =>
      ctx.presentation == null &&
      ctx.isMe &&
      !ctx.message.id.startsWith('temp_') &&
      PollsModule.canEnd(poll.settings, hasCover: cover.isNotEmpty);

  bool get _hasTitle => poll.title?.isNotEmpty ?? false;

  bool get _hasDescription =>
      _hasTitle && (ctx.contentText?.isNotEmpty ?? false);

  @override
  Widget build(BuildContext context) {
    final view = PollView(
      chatId: ctx.sourceChatId,
      messageId: ctx.sourceMessageId,
      pollId: poll.pollId,
      myId: ctx.myId,
      attachmentSettings: poll.settings,
      snapshot: poll.snapshot,
      fallbackTitle: _hasTitle ? poll.title : ctx.contentText,
      textColor: ctx.text,
      dimColor: ctx.dim,
      accentColor: ctx.isMe ? ctx.cs.onPrimaryContainer : ctx.cs.primary,
      onEnd: _canEnd ? () => pollsModule.endPoll(ctx.message, poll) : null,
    );

    if (cover.isNotEmpty) {
      return PhotoBubble(
        ctx: _hasDescription ? ctx : _withoutCaption(),
        media: cover,
        hasContentAbove: hasContentAbove,
        footer: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [view, ctx.meta()],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: IntrinsicWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_hasDescription) ...[ctx.caption(), const SizedBox(height: 8)],
            view,
            ctx.meta(),
          ],
        ),
      ),
    );
  }

  BubbleContext _withoutCaption() => ctx.withPresentation(
    BubblePresentation(
      sourceChatId: ctx.sourceChatId,
      sourceMessageId: ctx.sourceMessageId,
    ),
  );
}
