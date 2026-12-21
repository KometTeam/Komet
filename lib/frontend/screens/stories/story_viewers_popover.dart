import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/config/app_motion.dart';
import '../../../core/utils/haptics.dart';
import '../../../core/utils/logger.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/story.dart';
import '../../widgets/animoji_glyph.dart';
import '../../widgets/komet_avatar.dart';
import '../../widgets/official_name.dart';
import 'story_owner_info.dart';

typedef StoryViewersLoader = Future<StoryViewersPage> Function(int marker);

Future<int?> showStoryViewers(
  BuildContext context, {
  required Rect anchor,
  required int expectedCount,
  required String emptyText,
  required StoryViewersLoader load,
}) {
  return showGeneralDialog<int>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: AppMotion.of(const Duration(milliseconds: 200)),
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (dialogContext, animation, _) {
      final eased = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return CustomSingleChildLayout(
        delegate: _PopoverLayout(
          anchor: anchor,
          safeArea: MediaQuery.paddingOf(dialogContext),
        ),
        child: FadeTransition(
          opacity: eased,
          child: ScaleTransition(
            scale: eased.drive(Tween(begin: 0.92, end: 1)),
            alignment: Alignment.bottomLeft,
            child: _StoryViewersCard(
              expectedCount: expectedCount,
              emptyText: emptyText,
              load: load,
            ),
          ),
        ),
      );
    },
  );
}

class _PopoverLayout extends SingleChildLayoutDelegate {
  const _PopoverLayout({required this.anchor, required this.safeArea});

  static const double _width = 290;
  static const double _maxHeight = 340;
  static const double _margin = 8;
  static const double _gap = 6;

  final Rect anchor;
  final EdgeInsets safeArea;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final width = math.max(
      0.0,
      math.min(_width, constraints.maxWidth - _margin * 2),
    );
    final available = anchor.top - _gap - safeArea.top - _margin;
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: available.clamp(0.0, _maxHeight),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxLeft = math.max(_margin, size.width - childSize.width - _margin);
    return Offset(
      anchor.left.clamp(_margin, maxLeft),
      anchor.top - _gap - childSize.height,
    );
  }

  @override
  bool shouldRelayout(_PopoverLayout oldDelegate) =>
      oldDelegate.anchor != anchor || oldDelegate.safeArea != safeArea;
}

class _StoryViewersCard extends StatefulWidget {
  const _StoryViewersCard({
    required this.expectedCount,
    required this.emptyText,
    required this.load,
  });

  final int expectedCount;
  final String emptyText;
  final StoryViewersLoader load;

  @override
  State<_StoryViewersCard> createState() => _StoryViewersCardState();
}

class _StoryViewersCardState extends State<_StoryViewersCard> {
  static const int _maxSkeletonRows = 5;
  static const double _loadMoreExtent = 240;

  final ScrollController _scroll = ScrollController();
  final List<StoryViewer> _viewers = [];
  final Set<int> _seen = {};
  int _marker = 0;
  bool _loading = false;
  bool _failed = false;
  bool _complete = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_loadMoreNearEnd);
    unawaited(_loadPage());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _retry() {
    setState(() => _failed = false);
    unawaited(_loadPage());
  }

  Future<void> _loadPage() async {
    if (_loading || _complete) return;
    _loading = true;
    try {
      final page = await widget.load(_marker);
      if (!mounted) return;
      final fresh = page.viewers.where((v) => _seen.add(v.userId)).toList();
      setState(() {
        _viewers.addAll(fresh);
        _marker = page.nextMarker;
        _complete = page.nextMarker == 0 || fresh.isEmpty;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadMoreNearEnd());
    } catch (e) {
      logger.w('Не удалось получить зрителей истории: $e');
      if (mounted) setState(() => _failed = _viewers.isEmpty);
    } finally {
      _loading = false;
    }
  }

  void _loadMoreNearEnd() {
    if (!mounted || !_scroll.hasClients) return;
    if (_scroll.position.extentAfter < _loadMoreExtent) unawaited(_loadPage());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      elevation: 12,
      shadowColor: Colors.black.withValues(alpha: 0.45),
      child: AnimatedSize(
        duration: AppMotion.of(const Duration(milliseconds: 180)),
        curve: Curves.easeOutCubic,
        alignment: Alignment.bottomCenter,
        child: _buildContent(cs),
      ),
    );
  }

  Widget _buildContent(ColorScheme cs) {
    if (_failed) {
      final l10n = AppLocalizations.of(context)!;
      return InkWell(
        onTap: _retry,
        child: _ViewersNotice(
          text: l10n.storyViewersFailed,
          action: l10n.videoViewerRetry,
        ),
      );
    }
    if (_viewers.isEmpty && _complete) {
      return _ViewersNotice(text: widget.emptyText);
    }
    if (_viewers.isEmpty) {
      return _ViewersSkeleton(
        rows: widget.expectedCount.clamp(1, _maxSkeletonRows),
      );
    }
    return ListView.builder(
      controller: _scroll,
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemExtent: _ViewerRow.height,
      itemCount: _viewers.length,
      itemBuilder: (context, index) {
        final viewer = _viewers[index];
        return _ViewerRow(key: ValueKey(viewer.userId), viewer: viewer);
      },
    );
  }
}

class _ViewerRow extends StatelessWidget {
  const _ViewerRow({super.key, required this.viewer});

  static const double height = 44;
  static const double avatarSize = 28;
  static const EdgeInsets padding = EdgeInsets.symmetric(horizontal: 14);

  final StoryViewer viewer;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final reaction = viewer.reaction;
    return InkWell(
      onTap: () {
        Haptics.tap();
        Navigator.of(context).pop(viewer.userId);
      },
      child: Padding(
        padding: padding,
        child: StoryOwnerBuilder(
          owner: StoryOwner(ownerId: viewer.userId),
          builder: (context, info) {
            final known = info?.name ?? '';
            final name = known.isEmpty
                ? AppLocalizations.of(context)!.userFallbackName(viewer.userId)
                : known;
            return Row(
              children: [
                KometAvatar(
                  colorId: viewer.userId,
                  name: name,
                  imageUrl: info?.avatarUrl,
                  size: avatarSize,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OfficialName(
                    contactId: viewer.userId,
                    text: name,
                    style: TextStyle(color: cs.onSurface, fontSize: 15),
                  ),
                ),
                if (reaction != null) ...[
                  const SizedBox(width: 8),
                  _ReactionMark(reaction: reaction),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ReactionMark extends StatelessWidget {
  const _ReactionMark({required this.reaction});

  static const double _size = 24;

  final StoryReaction reaction;

  @override
  Widget build(BuildContext context) {
    if (!reaction.isSticker) {
      return AnimojiGlyph(emoji: reaction.id, size: _size);
    }
    return Icon(
      Symbols.favorite,
      fill: 1,
      size: _size,
      color: Theme.of(context).colorScheme.error,
    );
  }
}

class _ViewersNotice extends StatelessWidget {
  const _ViewersNotice({required this.text, this.action});

  final String text;
  final String? action;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final action = this.action;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
            ),
          ),
          if (action != null) ...[
            const SizedBox(width: 12),
            Text(
              action,
              style: TextStyle(
                color: cs.primary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ViewersSkeleton extends StatefulWidget {
  const _ViewersSkeleton({required this.rows});

  final int rows;

  @override
  State<_ViewersSkeleton> createState() => _ViewersSkeletonState();
}

class _ViewersSkeletonState extends State<_ViewersSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  )..repeat(reverse: true);

  late final Animation<double> _opacity = _pulse.drive(
    Tween(begin: 0.45, end: 1),
  );

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(
      context,
    ).colorScheme.onSurfaceVariant.withValues(alpha: 0.2);
    return FadeTransition(
      opacity: _opacity,
      child: ListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemExtent: _ViewerRow.height,
        itemCount: widget.rows,
        itemBuilder: (_, _) => Padding(
          padding: _ViewerRow.padding,
          child: Row(
            children: [
              SizedBox.square(
                dimension: _ViewerRow.avatarSize,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 136,
                height: 16,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
