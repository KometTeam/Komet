import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/media/gallery_source.dart';
import '../../../l10n/app_localizations.dart';
import '../../widgets/attachment/photo_pick.dart';
import '../../widgets/hint_bubble.dart';
import '../../widgets/schedule_time_picker.dart';
import '../../widgets/send_options_menu.dart';
import '../../widgets/sheet_helpers.dart';

class PollDraft {
  final String title;
  final List<String> answers;
  final bool multiple;
  final bool showVoters;
  final bool canChangeAnswer;
  final String description;
  final File? cover;
  final GalleryItem? coverItem;
  final bool notify;
  final int? scheduledTime;

  const PollDraft({
    required this.title,
    required this.answers,
    required this.multiple,
    required this.showVoters,
    required this.canChangeAnswer,
    this.description = '',
    this.cover,
    this.coverItem,
    this.notify = true,
    this.scheduledTime,
  });
}

Future<PollDraft?> showCreatePollSheet(
  BuildContext context, {
  SendTargetKind sendTarget = SendTargetKind.chat,
  bool alreadyScheduled = false,
}) {
  final cs = Theme.of(context).colorScheme;
  return showAppBottomSheet<PollDraft>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: cs.surfaceContainerHigh,
    shape: kSheetShape,
    builder: (_) => PollCreateSheet(
      sendTarget: sendTarget,
      alreadyScheduled: alreadyScheduled,
    ),
  );
}

const int pollMaxAnswers = 12;
const int pollQuestionLimit = 200;
const int pollAnswerLimit = 100;

class PollCreateSheet extends StatefulWidget {
  final SendTargetKind sendTarget;
  final bool alreadyScheduled;

  const PollCreateSheet({
    super.key,
    this.sendTarget = SendTargetKind.chat,
    this.alreadyScheduled = false,
  });

  @override
  State<PollCreateSheet> createState() => _PollCreateSheetState();
}

class _AnswerDraft {
  final int key;
  final TextEditingController controller = TextEditingController();
  final FocusNode focus = FocusNode();

  _AnswerDraft(this.key);

  void dispose() {
    focus.dispose();
    controller.dispose();
  }
}

class _PollCreateSheetState extends State<PollCreateSheet> {
  final TextEditingController _question = TextEditingController();
  final TextEditingController _description = TextEditingController();
  final List<_AnswerDraft> _answers = [];
  int _nextAnswerKey = 0;
  bool _multiple = false;
  bool _showVoters = true;
  bool _canChangeAnswer = true;
  PickedImage? _cover;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _answers.add(_newAnswer());
  }

  @override
  void dispose() {
    _disposed = true;
    _question.dispose();
    _description.dispose();
    for (final answer in _answers) {
      answer.dispose();
    }
    super.dispose();
  }

  _AnswerDraft _newAnswer() {
    final answer = _AnswerDraft(_nextAnswerKey++);
    answer.focus.addListener(() => _dropIfAbandoned(answer));
    return answer;
  }

  void _dropIfAbandoned(_AnswerDraft answer) {
    if (_disposed || answer.focus.hasFocus || _answers.length <= 1) return;
    if (answer.controller.text.trim().isNotEmpty) return;
    if (!mounted || !_answers.contains(answer)) return;
    setState(() => _answers.remove(answer));
    WidgetsBinding.instance.addPostFrameCallback((_) => answer.dispose());
  }

  List<String> get _filledAnswers => [
    for (final answer in _answers)
      if (answer.controller.text.trim().isNotEmpty)
        answer.controller.text.trim(),
  ];

  bool get _canCreate =>
      _question.text.trim().isNotEmpty && _filledAnswers.isNotEmpty;

  void _addAnswer() {
    if (_answers.length >= pollMaxAnswers) return;
    final answer = _newAnswer();
    setState(() => _answers.add(answer));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) answer.focus.requestFocus();
    });
  }

  void _reorder(int oldIndex, int newIndex) {
    setState(() => _answers.insert(newIndex, _answers.removeAt(oldIndex)));
  }

  Future<void> _pickCover() async {
    final picked = await pickPhoto(context);
    if (picked == null || !mounted) return;
    setState(() => _cover = picked);
  }

  void _submit(
    BuildContext buttonContext, {
    bool notify = true,
    int? scheduledTime,
  }) {
    final title = _question.text.trim();
    final answers = _filledAnswers;
    if (title.isEmpty || answers.isEmpty) {
      showHintBubble(
        buttonContext,
        AppLocalizations.of(context)!.pollCreateValidationHint,
      );
      return;
    }
    Navigator.of(context).pop(
      PollDraft(
        title: title,
        answers: answers,
        multiple: _multiple,
        showVoters: _showVoters,
        canChangeAnswer: _canChangeAnswer,
        description: _description.text.trim(),
        cover: _cover?.file,
        coverItem: _cover?.item,
        notify: notify,
        scheduledTime: scheduledTime,
      ),
    );
  }

  void _openSubmitOptions(BuildContext buttonContext, Rect anchorRect) {
    if (!_canCreate || widget.alreadyScheduled) return;
    showSendOptionsMenu(
      context: context,
      anchorRect: anchorRect,
      target: widget.sendTarget,
      onSchedule: () async {
        final picked = await showScheduleOptionsPicker(
          context,
          target: widget.sendTarget,
        );
        if (picked == null || !mounted || !buttonContext.mounted) return;
        _submit(
          buttonContext,
          notify: picked.notify,
          scheduledTime: picked.time.millisecondsSinceEpoch,
        );
      },
      onSendSilent: () => _submit(buttonContext, notify: false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: DraggableScrollableSheet(
        initialChildSize: 0.9,
        minChildSize: 0.5,
        maxChildSize: 1,
        expand: false,
        builder: (context, scrollController) {
          return Column(
            children: [
              const SheetGrabber(),
              _buildHeader(cs, l10n),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                  children: [
                    _buildQuestionField(cs, l10n),
                    _SectionTitle(l10n.pollCreateAnswersTitle),
                    _Card(
                      child: Column(
                        children: [
                          _buildAnswers(cs, l10n),
                          if (_answers.length < pollMaxAnswers)
                            _buildAddAnswer(cs, l10n),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: Text(
                        l10n.pollCreateAnswersLeft(
                          pollMaxAnswers - _answers.length,
                        ),
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    _SectionTitle(l10n.pollCreateAppearance),
                    _Card(
                      child: Column(
                        children: [
                          _buildCoverRow(cs, l10n),
                          _buildDescriptionField(cs, l10n),
                        ],
                      ),
                    ),
                    _SectionTitle(l10n.pollCreateSettingsTitle),
                    _Card(
                      child: Column(
                        children: [
                          _buildToggle(
                            cs,
                            label: l10n.pollCreateShowVoters,
                            value: _showVoters,
                            onChanged: (v) => setState(() => _showVoters = v),
                          ),
                          _buildToggle(
                            cs,
                            label: l10n.pollCreateMultipleAnswers,
                            value: _multiple,
                            onChanged: (v) => setState(() => _multiple = v),
                          ),
                          _buildToggle(
                            cs,
                            label: l10n.pollCreateAllowChange,
                            value: _canChangeAnswer,
                            onChanged: (v) =>
                                setState(() => _canChangeAnswer = v),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  child: Builder(
                    builder: (buttonContext) => SizedBox(
                      width: double.infinity,
                      child: GestureDetector(
                        onSecondaryTapUp: !_canCreate || widget.alreadyScheduled
                            ? null
                            : (details) => _openSubmitOptions(
                                buttonContext,
                                anchorRectAt(details.globalPosition),
                              ),
                        child: FilledButton(
                          onPressed: _canCreate
                              ? () => _submit(buttonContext)
                              : null,
                          onLongPress: !_canCreate || widget.alreadyScheduled
                              ? null
                              : () {
                                  final rect = globalRectOf(buttonContext);
                                  if (rect != null) {
                                    _openSubmitOptions(buttonContext, rect);
                                  }
                                },
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                          ),
                          child: Text(l10n.pollCreateSubmit),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildHeader(ColorScheme cs, AppLocalizations l10n) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Symbols.close, color: cs.onSurfaceVariant),
            onPressed: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: Text(
              l10n.pollCreateTitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _buildQuestionField(ColorScheme cs, AppLocalizations l10n) {
    return _Card(
      child: _LimitedField(
        controller: _question,
        limit: pollQuestionLimit,
        hint: l10n.pollCreateQuestionHint,
        maxLines: null,
        onChanged: () => setState(() {}),
      ),
    );
  }

  Widget _buildAnswers(ColorScheme cs, AppLocalizations l10n) {
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: _answers.length,
      onReorderItem: _reorder,
      proxyDecorator: (child, _, _) => Material(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        elevation: 4,
        child: child,
      ),
      itemBuilder: (context, index) {
        final answer = _answers[index];
        return Column(
          key: ValueKey(answer.key),
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: _LimitedField(
                    controller: answer.controller,
                    focusNode: answer.focus,
                    limit: pollAnswerLimit,
                    hint: l10n.pollCreateOptionHint(index + 1),
                    onChanged: () => setState(() {}),
                  ),
                ),
                if (_answers.length > 1)
                  ReorderableDragStartListener(
                    index: index,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Icon(
                        Symbols.drag_handle,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
            Divider(height: 1, indent: 12, color: cs.outlineVariant),
          ],
        );
      },
    );
  }

  Widget _buildAddAnswer(ColorScheme cs, AppLocalizations l10n) {
    return ListTile(
      leading: Icon(Symbols.add, color: cs.primary),
      title: Text(
        l10n.pollCreateAddOption,
        style: TextStyle(color: cs.primary, fontWeight: FontWeight.w500),
      ),
      onTap: _addAnswer,
    );
  }

  Widget _buildCoverRow(ColorScheme cs, AppLocalizations l10n) {
    final cover = _cover;
    if (cover == null) {
      return ListTile(
        leading: Icon(Symbols.add_photo_alternate, color: cs.primary),
        title: Text(
          l10n.pollCreateAddCover,
          style: TextStyle(color: cs.primary, fontWeight: FontWeight.w500),
        ),
        onTap: _pickCover,
      );
    }
    return ListTile(
      leading: ClipOval(
        child: Image.file(
          cover.file,
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          cacheWidth: 120,
        ),
      ),
      title: Text(l10n.pollCreateCover, style: TextStyle(color: cs.onSurface)),
      onTap: _pickCover,
      trailing: IconButton(
        tooltip: l10n.pollCreateRemoveCover,
        icon: Icon(Symbols.delete, color: cs.onSurfaceVariant),
        onPressed: () => setState(() => _cover = null),
      ),
    );
  }

  Widget _buildDescriptionField(ColorScheme cs, AppLocalizations l10n) {
    return TextField(
      controller: _description,
      maxLines: null,
      textCapitalization: TextCapitalization.sentences,
      style: TextStyle(color: cs.onSurface, fontSize: 15),
      decoration: InputDecoration(
        hintText: l10n.pollCreateDescriptionHint,
        hintStyle: TextStyle(color: cs.onSurfaceVariant),
        border: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
    );
  }

  Widget _buildToggle(
    ColorScheme cs, {
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      title: Text(label, style: TextStyle(color: cs.onSurface, fontSize: 15)),
      value: value,
      onChanged: (v) {
        HapticFeedback.selectionClick();
        onChanged(v);
      },
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;

  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 20, 12, 8),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final Widget child;

  const _Card({required this.child});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _LimitedField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final int limit;
  final String hint;
  final int? maxLines;
  final VoidCallback onChanged;

  const _LimitedField({
    required this.controller,
    required this.limit,
    required this.hint,
    required this.onChanged,
    this.focusNode,
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TextField(
      controller: controller,
      focusNode: focusNode,
      maxLength: limit,
      maxLines: maxLines,
      textCapitalization: TextCapitalization.sentences,
      onChanged: (_) => onChanged(),
      style: TextStyle(color: cs.onSurface, fontSize: 15),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: cs.onSurfaceVariant),
        border: InputBorder.none,
        counterText: '',
        suffixIcon: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Align(
            widthFactor: 1,
            heightFactor: 1,
            alignment: Alignment.centerRight,
            child: Text(
              '${limit - controller.text.characters.length}',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11),
            ),
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
    );
  }
}
