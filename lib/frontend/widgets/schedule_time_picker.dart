import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/config/app_fonts.dart';
import '../../core/config/app_shape.dart';
import '../../core/utils/format.dart';
import '../../core/utils/haptics.dart';
import '../../l10n/app_localizations.dart';
import 'hint_bubble.dart';
import 'send_options_menu.dart';
import 'sheet_helpers.dart';

typedef ScheduleSelection = ({DateTime time, bool notify});

Future<DateTime?> showScheduleTimePicker(
  BuildContext context, {
  DateTime? initial,
  String? title,
  SendTargetKind target = SendTargetKind.chat,
}) async {
  final selection = await showScheduleOptionsPicker(
    context,
    initial: initial,
    title: title,
    target: target,
    allowSilent: false,
  );
  return selection?.time;
}

Future<ScheduleSelection?> showScheduleOptionsPicker(
  BuildContext context, {
  DateTime? initial,
  String? title,
  SendTargetKind target = SendTargetKind.chat,
  bool allowSilent = true,
  bool initialNotify = true,
}) {
  final l10n = AppLocalizations.of(context)!;
  final sheetTitle = title ?? _defaultTitle(l10n, target);
  return showAppBottomSheet<ScheduleSelection>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
    shape: kSheetShape,
    builder: (_) => _ScheduleSheet(
      initial: initial,
      title: sheetTitle,
      target: target,
      allowSilent: allowSilent && target != SendTargetKind.savedMessages,
      initialNotify: initialNotify,
    ),
  );
}

String _defaultTitle(AppLocalizations l10n, SendTargetKind target) =>
    switch (target) {
      SendTargetKind.channel => l10n.scheduleTimePickerChannelTitle,
      SendTargetKind.savedMessages => l10n.scheduleTimePickerReminderTitle,
      SendTargetKind.chat => l10n.scheduleTimePickerTitle,
    };

class _SchedulePreset {
  final String label;
  final DateTime time;

  const _SchedulePreset(this.label, this.time);
}

class _ScheduleSheet extends StatefulWidget {
  final DateTime? initial;
  final String title;
  final SendTargetKind target;
  final bool allowSilent;
  final bool initialNotify;

  const _ScheduleSheet({
    required this.initial,
    required this.title,
    required this.target,
    required this.allowSilent,
    required this.initialNotify,
  });

  @override
  State<_ScheduleSheet> createState() => _ScheduleSheetState();
}

class _ScheduleSheetState extends State<_ScheduleSheet> {
  static const int _dayCount = 366;

  late final DateTime _today;
  late final FixedExtentScrollController _dayCtrl;
  late final FixedExtentScrollController _hourCtrl;
  late final FixedExtentScrollController _minuteCtrl;

  late int _dayIndex;
  late int _hour;
  late int _minute;
  late bool _notify;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _today = DateTime(now.year, now.month, now.day);
    final base = (widget.initial != null && widget.initial!.isAfter(now))
        ? widget.initial!
        : now.add(const Duration(minutes: 15));

    _dayIndex = _dayOffset(base);
    _hour = base.hour;
    _minute = base.minute;
    _notify = widget.initialNotify;

    _dayCtrl = FixedExtentScrollController(initialItem: _dayIndex);
    _hourCtrl = FixedExtentScrollController(initialItem: _hour);
    _minuteCtrl = FixedExtentScrollController(initialItem: _minute);
  }

  @override
  void dispose() {
    _dayCtrl.dispose();
    _hourCtrl.dispose();
    _minuteCtrl.dispose();
    super.dispose();
  }

  int _dayOffset(DateTime time) => DateTime(
    time.year,
    time.month,
    time.day,
  ).difference(_today).inDays.clamp(0, _dayCount - 1);

  List<_SchedulePreset> _presets(AppLocalizations l10n) {
    final now = DateTime.now();
    final in15 = now.add(const Duration(minutes: 15));
    final in1h = now.add(const Duration(hours: 1));
    final tonight = DateTime(now.year, now.month, now.day, 20, 0);
    final tomorrowMorning = DateTime(now.year, now.month, now.day + 1, 9, 0);
    return [
      _SchedulePreset(
        l10n.scheduleTimePickerPreset15m,
        DateTime(in15.year, in15.month, in15.day, in15.hour, in15.minute),
      ),
      _SchedulePreset(
        l10n.scheduleTimePickerPreset1h,
        DateTime(in1h.year, in1h.month, in1h.day, in1h.hour, in1h.minute),
      ),
      if (now.hour < 19 || (now.hour == 19 && now.minute < 30))
        _SchedulePreset(l10n.scheduleTimePickerPresetTonight, tonight),
      _SchedulePreset(
        l10n.scheduleTimePickerPresetTomorrowMorning,
        tomorrowMorning,
      ),
    ];
  }

  void _applyPreset(DateTime target) {
    Haptics.selection();
    final nextDay = _dayOffset(target);
    final nextHour = target.hour;
    final nextMinute = target.minute;
    setState(() {
      _dayIndex = nextDay;
      _hour = nextHour;
      _minute = nextMinute;
    });
    const duration = Duration(milliseconds: 220);
    _dayCtrl.animateToItem(nextDay, duration: duration, curve: Curves.easeOut);
    _hourCtrl.animateToItem(nextHour, duration: duration, curve: Curves.easeOut);
    _minuteCtrl.animateToItem(
      nextMinute,
      duration: duration,
      curve: Curves.easeOut,
    );
  }

  String _dayLabel(int index) {
    final l10n = AppLocalizations.of(context)!;
    if (index == 0) return l10n.scheduleTimePickerToday;
    if (index == 1) return l10n.scheduleTimePickerTomorrow;
    final d = _today.add(Duration(days: index));
    return l10n.scheduleTimePickerDayLabel(
      formatWeekdayShort(l10n, d.weekday),
      formatDayMonth(l10n, d),
    );
  }

  DateTime get _selected => DateTime(
    _today.year,
    _today.month,
    _today.day + _dayIndex,
    _hour,
    _minute,
  );

  String get _buttonLabel {
    final l10n = AppLocalizations.of(context)!;
    final s = _selected;
    final day = _dayIndex == 0
        ? l10n.scheduleTimePickerTodayLower
        : _dayIndex == 1
        ? l10n.scheduleTimePickerTomorrowLower
        : formatDayMonth(l10n, s);
    final clock = formatClock(s);
    if (widget.target == SendTargetKind.savedMessages) {
      return l10n.scheduleTimePickerRemindAt(day, clock);
    }
    if (widget.target == SendTargetKind.channel) {
      return _notify
          ? l10n.scheduleTimePickerPostAt(day, clock)
          : l10n.scheduleTimePickerPostSilentAt(day, clock);
    }
    return _notify
        ? l10n.scheduleTimePickerSendAt(day, clock)
        : l10n.scheduleTimePickerSendSilentAt(day, clock);
  }

  void _confirm(BuildContext buttonContext) {
    final result = _selected;
    if (!result.isAfter(DateTime.now())) {
      showHintBubble(
        buttonContext,
        AppLocalizations.of(context)!.scheduleTimePickerPastTime,
      );
      return;
    }
    Navigator.of(context).pop((time: result, notify: _notify));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final presets = _presets(l10n);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: cs.onSurfaceVariant.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              widget.title,
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                fontFamily: displayFontOf(context),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: presets.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final preset = presets[index];
                  final selected =
                      _dayIndex == _dayOffset(preset.time) &&
                      _hour == preset.time.hour &&
                      _minute == preset.time.minute;
                  return ActionChip(
                    label: Text(
                      preset.label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: selected ? cs.onPrimaryContainer : cs.onSurface,
                      ),
                    ),
                    backgroundColor: selected
                        ? cs.primaryContainer
                        : cs.surfaceContainerHighest,
                    side: BorderSide.none,
                    shape: const StadiumBorder(),
                    onPressed: () => _applyPreset(preset.time),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 190,
              child: Row(
                children: [
                  _wheel(
                    cs: cs,
                    controller: _dayCtrl,
                    count: _dayCount,
                    flex: 3,
                    align: Alignment.centerLeft,
                    onChanged: (i) => _dayIndex = i,
                    label: _dayLabel,
                  ),
                  _wheel(
                    cs: cs,
                    controller: _hourCtrl,
                    count: 24,
                    onChanged: (i) => _hour = i,
                    label: pad2,
                  ),
                  _wheel(
                    cs: cs,
                    controller: _minuteCtrl,
                    count: 60,
                    onChanged: (i) => _minute = i,
                    label: pad2,
                  ),
                ],
              ),
            ),
            if (widget.allowSilent) ...[
              const SizedBox(height: 4),
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  Haptics.selection();
                  setState(() => _notify = !_notify);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Symbols.notifications_off,
                        size: 20,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          l10n.scheduleTimePickerSilent,
                          style: TextStyle(
                            color: cs.onSurface,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Switch(
                        value: !_notify,
                        onChanged: (silent) {
                          Haptics.selection();
                          setState(() => _notify = !silent);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Builder(
                builder: (buttonContext) => FilledButton(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: AppShape.buttonBorder,
                  ),
                  onPressed: () => _confirm(buttonContext),
                  child: Text(
                    _buttonLabel,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _wheel({
    required ColorScheme cs,
    required FixedExtentScrollController controller,
    required int count,
    required void Function(int) onChanged,
    required String Function(int) label,
    int flex = 1,
    Alignment align = Alignment.center,
  }) {
    return Expanded(
      flex: flex,
      child: CupertinoPicker(
        scrollController: controller,
        itemExtent: 40,
        squeeze: 1.1,
        diameterRatio: 1.5,
        backgroundColor: Colors.transparent,
        selectionOverlay: CupertinoPickerDefaultSelectionOverlay(
          background: cs.primary.withValues(alpha: 0.07),
        ),
        onSelectedItemChanged: (i) => setState(() => onChanged(i)),
        children: List.generate(
          count,
          (i) => Align(
            alignment: align,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(
                label(i),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: cs.onSurface, fontSize: 18),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
