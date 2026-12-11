import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../screens/chats/chat/mention_panel_controller.dart';
import 'komet_avatar.dart';
import 'small_spinner.dart';
import 'verified_mark.dart';

class MentionSuggestionsPanel extends StatefulWidget {
  final List<MentionCandidate> candidates;
  final double maxHeight;
  final bool loadingMore;
  final ValueChanged<MentionCandidate> onSelected;
  final VoidCallback onLoadMore;

  const MentionSuggestionsPanel({
    super.key,
    required this.candidates,
    required this.onSelected,
    required this.onLoadMore,
    this.loadingMore = false,
    this.maxHeight = 232,
  });

  @override
  State<MentionSuggestionsPanel> createState() =>
      _MentionSuggestionsPanelState();
}

class _MentionSuggestionsPanelState extends State<MentionSuggestionsPanel> {
  final ScrollController _controller = ScrollController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
  }

  @override
  void dispose() {
    _controller.removeListener(_onScroll);
    _controller.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    if (position.pixels >= position.maxScrollExtent - 120) {
      widget.onLoadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final candidates = widget.candidates;
    final spinner = Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(child: SmallSpinner(size: 20, color: cs.onSurfaceVariant)),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.maxHeight),
      child: candidates.isEmpty
          ? spinner
          : ListView.builder(
              controller: _controller,
              shrinkWrap: true,
              padding: const EdgeInsets.only(top: 6, bottom: 4),
              itemCount: candidates.length + (widget.loadingMore ? 1 : 0),
              itemBuilder: (context, i) {
                if (i >= candidates.length) return spinner;
                final candidate = candidates[i];
                return MentionSuggestionTile(
                  key: ValueKey(candidate.id),
                  candidate: candidate,
                  onTap: () => widget.onSelected(candidate),
                );
              },
            ),
    );
  }
}

class MentionSuggestionTile extends StatelessWidget {
  const MentionSuggestionTile({
    super.key,
    required this.candidate,
    required this.onTap,
  });

  final MentionCandidate candidate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(
          children: [
            KometAvatar(
              colorId: candidate.id,
              name: candidate.name,
              imageUrl: candidate.avatarUrl,
              size: 36,
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                candidate.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: cs.onSurface,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (candidate.verified) ...[
              const SizedBox(width: 4),
              const VerifiedMark(size: 16),
            ],
            if (candidate.isSelf) ...[
              const SizedBox(width: 8),
              Text(
                AppLocalizations.of(context)!.mentionSelfLabel,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
