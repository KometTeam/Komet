import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../backend/modules/messages.dart' show ContactCache;
import '../../core/utils/format.dart';
import '../../l10n/app_localizations.dart';
import '../../main.dart' show messagesModule, pollsModule;
import '../../models/poll.dart';
import 'confirm_dialog.dart';
import 'custom_notification.dart';
import 'komet_avatar.dart';
import 'sheet_helpers.dart';
import 'small_spinner.dart';

Future<void> showPollVotersSheet(
  BuildContext context, {
  required int chatId,
  required String messageId,
  required int pollId,
  required int myId,
  Future<bool> Function()? onEnd,
}) {
  final cs = Theme.of(context).colorScheme;
  return showAppBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: cs.surfaceContainerHigh,
    shape: kSheetShape,
    builder: (_) => PollVotersSheet(
      chatId: chatId,
      messageId: messageId,
      pollId: pollId,
      myId: myId,
      onEnd: onEnd,
    ),
  );
}

class PollVotersSheet extends StatefulWidget {
  final int chatId;
  final String messageId;
  final int pollId;
  final int myId;
  final Future<bool> Function()? onEnd;

  const PollVotersSheet({
    super.key,
    required this.chatId,
    required this.messageId,
    required this.pollId,
    required this.myId,
    this.onEnd,
  });

  @override
  State<PollVotersSheet> createState() => _PollVotersSheetState();
}

class _PollVotersSheetState extends State<PollVotersSheet> {
  bool _ending = false;
  final Set<int> _requestedNames = {};

  @override
  void initState() {
    super.initState();
    pollsModule.addListener(_resolveNames);
    pollsModule.fetch(
      widget.chatId,
      widget.messageId,
      widget.pollId,
      force: true,
    );
    _resolveNames();
  }

  @override
  void dispose() {
    pollsModule.removeListener(_resolveNames);
    super.dispose();
  }

  Future<void> _resolveNames() async {
    final poll = pollsModule.get(widget.pollId);
    if (poll == null) return;
    final unknown = {
      for (final answer in poll.answers)
        for (final vote in answer.voters)
          if (vote.userId != widget.myId &&
              ContactCache.get(vote.userId) == null &&
              !_requestedNames.contains(vote.userId))
            vote.userId,
    };
    if (unknown.isEmpty) return;
    _requestedNames.addAll(unknown);
    final resolved = await messagesModule.ensureContactNames(unknown);
    if (resolved && mounted) setState(() {});
  }

  Future<void> _end() async {
    final onEnd = widget.onEnd;
    if (onEnd == null || _ending) return;
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.pollEndConfirmTitle,
      message: l10n.pollEndConfirmMessage,
      confirmLabel: l10n.pollEnd,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _ending = true);
    final ok = await onEnd();
    if (!mounted) return;
    setState(() => _ending = false);
    if (ok) {
      Navigator.of(context).pop();
    } else {
      showCustomNotification(context, l10n.pollEndFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: pollsModule,
      builder: (context, _) {
        final poll = pollsModule.get(widget.pollId);
        final canEnd = widget.onEnd != null && !(poll?.isClosed ?? true);
        return SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.75,
          child: Column(
            children: [
              const SheetGrabber(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Text(
                  poll == null
                      ? l10n.pollViewLoading
                      : l10n.pollViewVotesCount(poll.total),
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Expanded(
                child: poll == null
                    ? Center(child: SmallSpinner(size: 28, color: cs.primary))
                    : _buildAnswers(cs, l10n, poll),
              ),
              if (canEnd)
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonal(
                        onPressed: _ending ? null : _end,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                          foregroundColor: cs.error,
                        ),
                        child: _ending
                            ? SmallSpinner(size: 18, color: cs.error)
                            : Text(l10n.pollEnd),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAnswers(ColorScheme cs, AppLocalizations l10n, Poll poll) {
    final voted = poll.answers.where((a) => a.voteCount > 0).toList();
    if (voted.isEmpty) {
      return Center(
        child: Text(
          l10n.pollViewNoVotes,
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 15),
        ),
      );
    }
    final leader = voted
        .map((a) => a.voteCount)
        .reduce((a, b) => a > b ? a : b);
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      itemCount: voted.length,
      itemBuilder: (context, index) {
        final answer = voted[index];
        return _AnswerSection(
          key: ValueKey(answer.answerId),
          answer: answer,
          total: poll.total,
          leading: answer.voteCount == leader,
          anonymous: poll.isAnonymous,
          myId: widget.myId,
        );
      },
    );
  }
}

class _AnswerSection extends StatelessWidget {
  final PollAnswer answer;
  final int total;
  final bool leading;
  final bool anonymous;
  final int myId;

  const _AnswerSection({
    super.key,
    required this.answer,
    required this.total,
    required this.leading,
    required this.anonymous,
    required this.myId,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final percent = answer.rate > 0
        ? answer.rate.round()
        : (total > 0 ? answer.voteCount * 100 ~/ total : 0);
    final chipColor = leading ? cs.primary : cs.surfaceContainerHighest;
    final chipText = leading ? cs.onPrimary : cs.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 0, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    answer.text.toUpperCase(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: chipColor,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (leading) ...[
                          Icon(Symbols.trophy, size: 14, color: chipText),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          l10n.pollVotersAnswerShare(answer.voteCount, percent),
                          style: TextStyle(color: chipText, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (answer.voters.isNotEmpty)
            DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                children: [
                  for (final vote in answer.voters)
                    _VoterTile(
                      key: ValueKey(vote.userId),
                      vote: vote,
                      myId: myId,
                    ),
                ],
              ),
            )
          else if (anonymous)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Text(
                l10n.pollVotersAnonymous,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }
}

class _VoterTile extends StatelessWidget {
  final PollVote vote;
  final int myId;

  const _VoterTile({super.key, required this.vote, required this.myId});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final name = vote.userId == myId
        ? l10n.callParticipantYou
        : ContactCache.get(vote.userId) ?? '${vote.userId}';
    final timestamp = vote.timestamp;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          KometAvatar(
            name: name,
            imageUrl: ContactCache.getAvatar(vote.userId),
            userId: vote.userId,
            size: 40,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (timestamp != null)
                  Text(
                    formatChatListStamp(
                      l10n,
                      DateTime.fromMillisecondsSinceEpoch(timestamp),
                    ),
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
