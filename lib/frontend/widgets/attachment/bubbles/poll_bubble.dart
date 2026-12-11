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
    final scope = ctx.selectionScope;
    if (scope == null) return _content(ctx, selectableText: false);
    return scope(_content(ctx.insideSelectionScope(), selectableText: true));
  }

  Widget _content(BubbleContext bubble, {required bool selectableText}) {
    final view = PollView(
      chatId: bubble.sourceChatId,
      messageId: bubble.sourceMessageId,
      pollId: poll.pollId,
      myId: bubble.myId,
      attachmentSettings: poll.settings,
      snapshot: poll.snapshot,
      fallbackTitle: _hasTitle ? poll.title : bubble.contentText,
      textColor: bubble.text,
      dimColor: bubble.dim,
      accentColor: bubble.isMe
          ? bubble.cs.onPrimaryContainer
          : bubble.cs.primary,
      onEnd: _canEnd ? () => pollsModule.endPoll(bubble.message, poll) : null,
      selectableText: selectableText,
    );

    if (cover.isNotEmpty) {
      return PhotoBubble(
        ctx: _hasDescription ? bubble : _withoutCaption(bubble),
        media: cover,
        hasContentAbove: hasContentAbove,
        footer: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [view, bubble.meta()],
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
            if (_hasDescription) ...[
              bubble.caption(),
              const SizedBox(height: 8),
            ],
            view,
            bubble.meta(),
          ],
        ),
      ),
    );
  }

  BubbleContext _withoutCaption(BubbleContext bubble) =>
      bubble.withPresentation(
        BubblePresentation(
          sourceChatId: bubble.sourceChatId,
          sourceMessageId: bubble.sourceMessageId,
        ),
      );
}
