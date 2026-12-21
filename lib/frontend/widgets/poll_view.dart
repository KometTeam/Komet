import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../main.dart';
import '../../core/utils/haptics.dart';
import '../../l10n/app_localizations.dart';
import '../../models/poll.dart';
import 'custom_notification.dart';
import 'poll_voters_sheet.dart';
import 'selectable_message_text.dart';
import 'small_spinner.dart';
import '../../core/config/app_shape.dart';

class PollView extends StatefulWidget {
  final int chatId;
  final String messageId;
  final int pollId;
  final int myId;
  final String? fallbackTitle;
  final int attachmentSettings;
  final Poll? snapshot;
  final Future<bool> Function()? onEnd;
  final Color textColor;
  final Color dimColor;
  final Color accentColor;
  final bool selectableText;

  const PollView({
    super.key,
    required this.chatId,
    required this.messageId,
    required this.pollId,
    required this.myId,
    required this.textColor,
    required this.dimColor,
    required this.accentColor,
    this.fallbackTitle,
    this.attachmentSettings = 0,
    this.snapshot,
    this.onEnd,
    this.selectableText = false,
  });

  @override
  State<PollView> createState() => _PollViewState();
}

class _PollViewState extends State<PollView>
    with SingleTickerProviderStateMixin {
  final Set<int> _selected = {};
  bool _voting = false;
  bool _justVoted = false;
  bool _resultsShown = false;
  Offset? _mousePressOrigin;
  bool _mouseDragged = false;
  bool _onScreen = false;
  VoidCallback? _stopWatching;

  late final AnimationController _reveal;
  late final CurvedAnimation _morph;
  late final CurvedAnimation _fill;

  @override
  void initState() {
    super.initState();
    _reveal = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 640),
    );
    _morph = CurvedAnimation(
      parent: _reveal,
      curve: const Interval(0.0, 0.55, curve: Curves.easeOutCubic),
    );
    _fill = CurvedAnimation(
      parent: _reveal,
      curve: const Interval(0.42, 1.0, curve: Curves.easeOutCubic),
    );
    _load();
  }

  void _load() {
    final snapshot = widget.snapshot;
    if (snapshot != null) pollsModule.prime(snapshot);
    pollsModule.fetch(widget.chatId, widget.messageId, widget.pollId);
  }

  bool get _closedByMessage =>
      widget.attachmentSettings & PollSettings.closed != 0;

  void _watch() {
    _stopWatching?.call();
    _stopWatching = _onScreen && !_closedByMessage
        ? pollsModule.watch(widget.chatId, widget.messageId, widget.pollId)
        : null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final onScreen = TickerMode.valuesOf(context).enabled;
    if (onScreen == _onScreen) return;
    _onScreen = onScreen;
    _watch();
  }

  @override
  void didUpdateWidget(PollView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pollId != widget.pollId ||
        oldWidget.messageId != widget.messageId ||
        oldWidget.chatId != widget.chatId) {
      _load();
      _watch();
    } else if (oldWidget.attachmentSettings != widget.attachmentSettings) {
      pollsModule.fetch(
        widget.chatId,
        widget.messageId,
        widget.pollId,
        force: true,
      );
      _watch();
    }
  }

  @override
  void dispose() {
    _stopWatching?.call();
    _morph.dispose();
    _fill.dispose();
    _reveal.dispose();
    super.dispose();
  }

  Future<void> _vote(List<int> answersIds) async {
    if (_voting || answersIds.isEmpty) return;
    Haptics.tap();
    setState(() => _voting = true);
    final ok = await pollsModule.vote(
      widget.chatId,
      widget.messageId,
      widget.pollId,
      answersIds,
    );
    if (!mounted) return;
    setState(() {
      _voting = false;
      if (ok) {
        _justVoted = true;
        _selected.clear();
      }
    });
    if (!ok) {
      showCustomNotification(
        context,
        AppLocalizations.of(context)!.pollViewVoteFailed,
      );
    }
  }

  Widget _text(Widget text, {bool textCursor = true}) => widget.selectableText
      ? SelectableTextMark(textCursor: textCursor, child: text)
      : text;

  void _onChoicePointerDown(PointerDownEvent event) {
    final mouse =
        event.kind == PointerDeviceKind.mouse ||
        event.kind == PointerDeviceKind.trackpad;
    _mousePressOrigin = mouse ? event.position : null;
    _mouseDragged = false;
  }

  void _onChoicePointerMove(PointerMoveEvent event) {
    final origin = _mousePressOrigin;
    if (origin == null || _mouseDragged) return;
    _mouseDragged = (event.position - origin).distance > mouseTextSelectionSlop;
  }

  void _onChoiceTap(PollAnswer answer, bool multiple) {
    if (_mouseDragged) {
      _mouseDragged = false;
      return;
    }
    if (multiple) {
      setState(() {
        if (!_selected.remove(answer.answerId)) _selected.add(answer.answerId);
      });
    } else {
      _vote([answer.answerId]);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: pollsModule,
      builder: (context, _) {
        final poll = pollsModule.get(widget.pollId) ?? widget.snapshot;
        return _buildCard(poll);
      },
    );
  }

  Widget _buildCard(Poll? poll) {
    final l10n = AppLocalizations.of(context)!;
    final title = poll?.title.isNotEmpty == true
        ? poll!.title
        : (widget.fallbackTitle ?? l10n.attachSheetPoll);
    final closed = (poll?.isClosed ?? false) || _closedByMessage;
    final showResults = poll != null && (closed || poll.votedBy(widget.myId));

    if (showResults && !_resultsShown) {
      _resultsShown = true;
      if (_justVoted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _reveal.forward(from: 0.0);
        });
      } else {
        _reveal.value = 1.0;
      }
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 280),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _text(
            Text(
              title,
              style: TextStyle(
                color: widget.textColor,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            poll == null
                ? l10n.pollViewLoading
                : closed
                ? l10n.pollViewEnded
                : _subtitle(l10n, poll),
            style: TextStyle(color: widget.dimColor, fontSize: 12),
          ),
          const SizedBox(height: 10),
          if (poll != null && showResults)
            RepaintBoundary(
              child: AnimatedBuilder(
                animation: _reveal,
                builder: (context, _) {
                  final m = _morph.value;
                  final f = _fill.value;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final a in poll.answers)
                        _buildResultRow(a, poll.total, poll.isMultiple, m, f),
                    ],
                  );
                },
              ),
            ),
          if (poll != null && !showResults) ...[
            ...poll.answers.map((a) => _buildChoiceRow(a, poll.isMultiple)),
            if (poll.isMultiple) _buildVoteButton(),
          ],
          if (poll != null) _buildVotersButton(poll, showResults),
        ],
      ),
    );
  }

  String _subtitle(AppLocalizations l10n, Poll poll) {
    final kind = poll.isMultiple
        ? l10n.pollViewMultipleAnswers
        : l10n.pollViewSingleAnswer;
    if (poll.total == 0) return kind;
    return '$kind · ${l10n.pollViewVotesCount(poll.total)}';
  }

  Widget _buildChoiceRow(PollAnswer answer, bool multiple) {
    final selected = _selected.contains(answer.answerId);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Listener(
        onPointerDown: _onChoicePointerDown,
        onPointerMove: _onChoicePointerMove,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _voting ? null : () => _onChoiceTap(answer, multiple),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
            child: Row(
              children: [
                Icon(
                  multiple
                      ? (selected
                            ? Symbols.check_box
                            : Symbols.check_box_outline_blank)
                      : Symbols.radio_button_unchecked,
                  size: 20,
                  color: selected ? widget.accentColor : widget.dimColor,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _text(
                    Text(
                      answer.text,
                      style: TextStyle(color: widget.textColor, fontSize: 14),
                    ),
                    textCursor: false,
                  ),
                ),
                if (_voting && !multiple)
                  SmallSpinner(size: 14, color: widget.dimColor),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVotersButton(Poll poll, bool showResults) {
    final l10n = AppLocalizations.of(context)!;
    final tappable = showResults || widget.onEnd != null;
    final label = poll.total > 0
        ? l10n.pollViewVotedCount(poll.total)
        : l10n.pollViewNoVotes;
    if (!tappable) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Center(
          child: Text(
            label,
            style: TextStyle(color: widget.dimColor, fontSize: 13),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: SizedBox(
        width: double.infinity,
        child: TextButton(
          onPressed: () => showPollVotersSheet(
            context,
            chatId: widget.chatId,
            messageId: widget.messageId,
            pollId: widget.pollId,
            myId: widget.myId,
            onEnd: widget.onEnd,
          ),
          style: TextButton.styleFrom(
            foregroundColor: widget.textColor,
            backgroundColor: widget.textColor.withValues(alpha: 0.08),
            minimumSize: const Size.fromHeight(42),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: widget.textColor.withValues(alpha: 0.22)),
            ),
          ),
          child: Text(label),
        ),
      ),
    );
  }

  Widget _buildVoteButton() {
    final enabled = _selected.isNotEmpty && !_voting;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: SizedBox(
        width: double.infinity,
        child: TextButton(
          onPressed: enabled ? () => _vote(_selected.toList()..sort()) : null,
          style: TextButton.styleFrom(
            foregroundColor: widget.accentColor,
            backgroundColor: widget.dimColor.withValues(alpha: 0.12),
            shape: AppShape.buttonBorder,
          ),
          child: _voting
              ? SmallSpinner(size: 16, color: widget.accentColor)
              : Text(AppLocalizations.of(context)!.pollViewVote),
        ),
      ),
    );
  }

  Widget _buildResultRow(
    PollAnswer answer,
    int total,
    bool multiple,
    double m,
    double f,
  ) {
    final pct = total > 0 ? answer.voteCount / total : 0.0;
    final value = answer.rate > 0 ? (answer.rate / 100.0).clamp(0.0, 1.0) : pct;
    final pctLabel = '${(answer.rate > 0 ? answer.rate : pct * 100).round()}%';

    final leadWidth = 30.0 * (1 - m);
    final dotOpacity = (1 - m * 1.8).clamp(0.0, 1.0);
    final fillFactor = (value * f).clamp(0.0, 1.0);

    final dotIcon = multiple
        ? (answer.mine ? Symbols.check_box : Symbols.check_box_outline_blank)
        : (answer.mine
              ? Symbols.radio_button_checked
              : Symbols.radio_button_unchecked);
    final dotColor = answer.mine ? widget.accentColor : widget.dimColor;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRect(
                child: SizedBox(
                  width: leadWidth,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Opacity(
                      opacity: dotOpacity,
                      child: Icon(dotIcon, size: 20, color: dotColor),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: _text(
                  Text(
                    answer.text,
                    style: TextStyle(color: widget.textColor, fontSize: 14),
                  ),
                ),
              ),
              ClipRect(
                child: Align(
                  alignment: Alignment.centerRight,
                  widthFactor: m,
                  child: Opacity(
                    opacity: m,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (answer.mine) ...[
                          Icon(
                            Symbols.check_circle,
                            size: 14,
                            color: widget.accentColor,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          pctLabel,
                          style: TextStyle(
                            color: widget.dimColor,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          ClipRect(
            child: Align(
              alignment: Alignment.topLeft,
              heightFactor: m,
              widthFactor: m,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    height: 6,
                    color: widget.dimColor.withValues(alpha: 0.2),
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: fillFactor.clamp(0.0, 1.0),
                      heightFactor: 1,
                      child: ColoredBox(color: widget.accentColor),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
