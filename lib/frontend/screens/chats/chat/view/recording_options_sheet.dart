import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../../backend/modules/messages.dart' show SendFlags;
import '../../../../../core/config/app_fonts.dart';
import '../../../../../core/config/app_shape.dart';
import '../../../../../core/utils/format.dart';
import '../../../../../core/utils/haptics.dart';
import '../../../../../l10n/app_localizations.dart';
import '../../../../widgets/sheet_helpers.dart';
import 'voice_draft.dart';

abstract final class ReportedDuration {
  static const int min = 1;
  static const int max = 3600000;

  static int? parse(String text) {
    final value = int.tryParse(text.trim());
    if (value == null || value < min || value > max) return null;
    return value;
  }
}

typedef RecordingSendOptions = ({int durationMs, SendFlags flags});

Future<void> sendRecordingWithOptions(
  BuildContext context,
  DraftRecorder recorder,
) async {
  if (!recorder.isRecording.value) return;
  Haptics.selection();
  if (recorder.canPause && !recorder.paused.value) await recorder.pause();
  if (!context.mounted || !recorder.isRecording.value) return;
  final recordedMs = recorder.paused.value
      ? ((recorder.trimEndSeconds - recorder.trimStartSeconds) * 1000).round()
      : recorder.elapsedMs.value;
  final chosen = await showRecordingOptionsSheet(
    context,
    recordedMs: recordedMs,
  );
  if (chosen == null || !recorder.isRecording.value) return;
  await recorder.stop(
    cancel: false,
    reportedMs: chosen.durationMs,
    flags: chosen.flags,
  );
}

Future<RecordingSendOptions?> showRecordingOptionsSheet(
  BuildContext context, {
  required int recordedMs,
}) {
  final cs = Theme.of(context).colorScheme;
  return showAppBottomSheet<RecordingSendOptions>(
    context: context,
    isScrollControlled: true,
    backgroundColor: cs.surfaceContainerHigh,
    shape: kSheetShape,
    builder: (_) => RecordingOptionsSheet(recordedMs: recordedMs),
  );
}

class RecordingOptionsSheet extends StatefulWidget {
  const RecordingOptionsSheet({super.key, required this.recordedMs});

  final int recordedMs;

  @override
  State<RecordingOptionsSheet> createState() => _RecordingOptionsSheetState();
}

class _RecordingOptionsSheetState extends State<RecordingOptionsSheet> {
  late final TextEditingController _field = TextEditingController(
    text: '${widget.recordedMs}',
  )..addListener(_onChanged);

  SendFlags _flags = SendFlags.standard;

  int? get _value => ReportedDuration.parse(_field.text);

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _onChanged() => setState(() {});

  void _put(int value) {
    Haptics.selection();
    final text = '$value';
    _field.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _submit() {
    final value = _value;
    if (value == null) return;
    Navigator.of(context).pop((durationMs: value, flags: _flags));
  }

  static String _clock(int ms) =>
      formatDurationMmSs(Duration(milliseconds: ms));

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final value = _value;
    final presets = <(String, int)>[
      ('${ReportedDuration.min}', ReportedDuration.min),
      (l10n.recordingDurationAsRecorded, widget.recordedMs),
      ('1:00', 60000),
      (l10n.recordingDurationMax, ReportedDuration.max),
    ];

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Align(alignment: Alignment.center, child: SheetGrabber()),
            const SizedBox(height: 6),
            Text(
              l10n.recordingDurationTitle,
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                fontFamily: displayFontOf(context),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              l10n.recordingDurationRecorded(
                _clock(widget.recordedMs),
                widget.recordedMs,
              ),
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('recording-duration-field'),
              controller: _field,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(7),
              ],
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submit(),
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 17,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                suffixText: l10n.recordingDurationUnit,
                helperText: value == null ? null : '≈ ${_clock(value)}',
                errorText: value == null
                    ? l10n.recordingDurationRange(
                        ReportedDuration.min,
                        ReportedDuration.max,
                      )
                    : null,
                filled: true,
                fillColor: cs.surfaceContainerHighest,
                border: OutlineInputBorder(
                  borderRadius: AppShape.buttonRadius,
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (label, preset) in presets)
                  ChoiceChip(
                    label: Text(label),
                    selected: value == preset,
                    showCheckmark: false,
                    onSelected: (_) => _put(preset),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              l10n.recordingFlagsTitle,
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            _FlagRow(
              name: 'isLive',
              value: _flags.isLive,
              onChanged: (on) => setState(
                () => _flags = SendFlags(
                  isLive: on,
                  detectShare: _flags.detectShare,
                ),
              ),
            ),
            _FlagRow(
              name: 'detectShare',
              value: _flags.detectShare,
              onChanged: (on) => setState(
                () =>
                    _flags = SendFlags(isLive: _flags.isLive, detectShare: on),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: SheetButton(
                    label: l10n.recordingDurationCancel,
                    filled: false,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SheetButton(
                    key: const ValueKey('recording-duration-send'),
                    label: l10n.recordingDurationSend,
                    filled: true,
                    onTap: value == null ? null : _submit,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FlagRow extends StatelessWidget {
  const _FlagRow({
    required this.name,
    required this.value,
    required this.onChanged,
  });

  final String name;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MergeSemantics(
      child: InkWell(
        key: ValueKey('recording-flag-$name'),
        borderRadius: AppShape.buttonRadius,
        onTap: () {
          Haptics.selection();
          onChanged(!value);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: TextStyle(
                    color: cs.onSurface,
                    fontSize: 15,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              Switch(
                value: value,
                onChanged: (on) {
                  Haptics.selection();
                  onChanged(on);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
