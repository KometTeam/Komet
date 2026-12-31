import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:m3e_collection/m3e_collection.dart'
    show ExpressiveRefreshIndicator;
import 'package:material_symbols_icons/symbols.dart';

import '../../../backend/api.dart';
import '../../../backend/modules/contacts.dart';
import '../../../backend/modules/messages.dart';
import '../../../backend/modules/upload_service.dart';
import '../../../core/config/app_fonts.dart';
import '../../../core/config/app_send_on_enter.dart';
import '../../../core/config/input_platform.dart';
import '../../../core/config/server_limits.dart';
import '../../../core/crypto/chat_crypto_service.dart';
import '../../../core/crypto/e2ee_service.dart';
import '../../../core/crypto/outgoing_message_policy.dart';
import '../../../core/media/desktop_video_probe.dart';
import '../../../core/media/gallery_source.dart';
import '../../../core/protocol/opcode_map.dart';
import '../../../core/protocol/packet.dart';
import '../../../core/security/app_lock.dart';
import '../../../core/storage/chat_wallpaper_store.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/haptics.dart';
import '../../../core/utils/message_splitter.dart';
import '../../../l10n/app_localizations.dart';
import '../../../main.dart';
import '../../../models/attachment.dart';
import '../../widgets/attachment/attachment_sheet.dart';
import '../../widgets/chat_menu_overlay.dart';
import '../../widgets/chat_wallpaper_view.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/custom_notification.dart';
import '../../widgets/format_selection_toolbar.dart';
import '../../widgets/message_bubble.dart';
import '../../widgets/message_length_formatter.dart';
import '../../widgets/rich_message_controller.dart';
import '../../widgets/schedule_time_picker.dart';
import '../../widgets/selection_check_circle.dart';
import '../../widgets/send_options_menu.dart';
import '../../widgets/small_spinner.dart';
import 'chat/video_note_controller.dart';
import 'poll_create_screen.dart';

class ScheduledMessagesScreen extends StatefulWidget {
  final int chatId;
  final int accountId;
  final String chatName;
  final String chatType;
  final int? peerId;
  final bool canCompose;
  final bool encryptionEnabled;
  final Future<String?> Function(String text)? encryptOutgoing;
  final MessagePartLimit Function()? partLimit;
  final ChatWallpaper? wallpaper;
  final MessagesModule? messages;
  final Stream<Packet>? pushStream;
  final Stream<UploadJobEvent>? uploadEvents;

  const ScheduledMessagesScreen({
    super.key,
    required this.chatId,
    required this.accountId,
    required this.chatName,
    this.chatType = 'DIALOG',
    this.peerId,
    this.canCompose = true,
    this.encryptionEnabled = false,
    this.encryptOutgoing,
    this.partLimit,
    this.wallpaper,
    this.messages,
    this.pushStream,
    this.uploadEvents,
  });

  @override
  State<ScheduledMessagesScreen> createState() =>
      _ScheduledMessagesScreenState();
}

class _ScheduledMessagesScreenState extends State<ScheduledMessagesScreen> {
  static const Duration _partGap = Duration(seconds: 1);
  static const Duration _fireRefreshBuffer = Duration(milliseconds: 1500);

  final List<CachedMessage> _messages = [];
  final Set<String> _selectedIds = {};
  final RichMessageController _composer = RichMessageController();
  final FocusNode _composerFocus = FocusNode();
  final ScrollController _scroll = ScrollController();

  StreamSubscription<Packet>? _pushSub;
  StreamSubscription<UploadJobEvent>? _uploadSub;
  StreamSubscription<SessionState>? _reconnectSub;
  int _reloadedEpoch = 0;
  Timer? _nextFireTimer;
  ChatWallpaper? _wallpaper;
  CachedMessage? _editing;
  DateTime? _editingTime;
  bool _loading = true;
  bool _sending = false;
  bool _hasText = false;

  MessagesModule get _messagesModule => widget.messages ?? messagesModule;

  SendTargetKind get _targetKind => sendTargetKindOf(
    chatType: widget.chatType,
    chatId: widget.chatId,
    myId: widget.accountId,
    peerId: widget.peerId,
  );

  bool get _isSelecting => _selectedIds.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _wallpaper = widget.wallpaper;
    _composer.addListener(_onComposerChanged);
    _pushSub = (widget.pushStream ?? api.pushStream)
        .where(
          (p) =>
              p.opcode == Opcode.notifMsgDelayed &&
              p.payload is Map &&
              p.payload['chatId'] == widget.chatId,
        )
        .listen((_) => _load());
    _uploadSub = (widget.uploadEvents ?? UploadService.instance.events)
        .where((e) => e.chatId == widget.chatId && e.scheduled && e is UploadJobDone)
        .listen((_) => _load());
    if (widget.pushStream == null) {
      _reloadedEpoch = api.sessionEpoch;
      _reconnectSub = api.stateStream.listen((state) {
        if (state != SessionState.online) return;
        if (api.sessionEpoch == _reloadedEpoch) return;
        _reloadedEpoch = api.sessionEpoch;
        if (mounted) unawaited(_load());
      });
    }
    unawaited(_loadWallpaper());
    unawaited(_load());
  }

  @override
  void dispose() {
    _nextFireTimer?.cancel();
    _pushSub?.cancel();
    _uploadSub?.cancel();
    _reconnectSub?.cancel();
    _composer.removeListener(_onComposerChanged);
    _composer.dispose();
    _composerFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onComposerChanged() {
    final next = _composer.text.trim().isNotEmpty;
    if (next != _hasText) setState(() => _hasText = next);
  }

  Future<void> _loadWallpaper() async {
    if (widget.wallpaper != null) return;
    try {
      await ChatWallpaperStore.instance.load();
      final wp = ChatWallpaperStore.instance.effective(
        widget.accountId,
        widget.chatId,
      );
      if (mounted && wp != null) {
        setState(() => _wallpaper = wp);
      }
    } catch (_) {}
  }

  Future<void> _load() async {
    final list = await _messagesModule.fetchDelayedMessages(
      widget.accountId,
      widget.chatId,
    );
    list.sort(
      (a, b) => (a.delayedTimeToFire ?? a.time).compareTo(
        b.delayedTimeToFire ?? b.time,
      ),
    );
    if (!mounted) return;
    setState(() {
      _messages
        ..clear()
        ..addAll(list);
      _selectedIds.removeWhere((id) => !list.any((m) => m.id == id));
      if (_editing != null && !list.any((m) => m.id == _editing!.id)) {
        _cancelEdit(notify: false);
      }
      _loading = false;
    });
    _scheduleNextFireRefresh();
  }

  void _scheduleNextFireRefresh() {
    _nextFireTimer?.cancel();
    final now = DateTime.now().millisecondsSinceEpoch;
    int? earliest;
    for (final msg in _messages) {
      final fire = msg.delayedTimeToFire;
      if (fire == null) continue;
      if (fire <= now) {
        earliest = now;
        break;
      }
      if (earliest == null || fire < earliest) earliest = fire;
    }
    if (earliest == null) return;
    final waitMs = (earliest - now).clamp(0, 86400000);
    _nextFireTimer = Timer(
      Duration(milliseconds: waitMs) + _fireRefreshBuffer,
      () {
        if (mounted) unawaited(_load());
      },
    );
  }

  String _titleFor(AppLocalizations l10n) => switch (_targetKind) {
    SendTargetKind.channel => l10n.scheduledPostsTitle,
    SendTargetKind.savedMessages => l10n.scheduledRemindersTitle,
    SendTargetKind.chat => l10n.scheduledAppBarTitle,
  };

  bool _isSameDay(int firstMs, int secondMs) {
    final a = DateTime.fromMillisecondsSinceEpoch(firstMs);
    final b = DateTime.fromMillisecondsSinceEpoch(secondMs);
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  String _dateHeaderText(AppLocalizations l10n, DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final day = DateTime(date.year, date.month, date.day);
    final label = day == today
        ? l10n.scheduleTimePickerTodayLower
        : day == tomorrow
        ? l10n.scheduleTimePickerTomorrowLower
        : formatDayMonth(l10n, day);
    return l10n.scheduledDateHeader(label);
  }

  bool _isEditable(CachedMessage msg) {
    if (widget.encryptionEnabled) return false;
    if (msg.e2ee != CachedMessage.e2eeNone) return false;
    final link = msg.payload?['link'];
    if (link is Map && link['type']?.toString().toUpperCase() == 'FORWARD') {
      return false;
    }
    final text = msg.text ?? '';
    final attaches = msg.attachments;
    if (attaches != null && attaches.isNotEmpty) {
      final first = attaches.first;
      if (first.type == AttachmentType.sticker ||
          first.type == AttachmentType.contact ||
          first.type == AttachmentType.location ||
          first.type == AttachmentType.audio ||
          (first is VideoAttachment && first.videoType == 1)) {
        return text.isNotEmpty;
      }
      if (first.type == AttachmentType.poll) return false;
    }
    return true;
  }

  void _toggleSelection(String id) {
    Haptics.selection();
    setState(() {
      if (!_selectedIds.add(id)) {
        _selectedIds.remove(id);
      }
    });
  }

  void _clearSelection() {
    setState(_selectedIds.clear);
  }

  List<CachedMessage> get _selectedMessages => [
    for (final msg in _messages)
      if (_selectedIds.contains(msg.id)) msg,
  ];

  void _openMessageMenu(CachedMessage msg, Rect anchorRect) {
    final l10n = AppLocalizations.of(context)!;
    final canSendNow = _messagesModule.canSendScheduledNow(msg);
    final canEdit = _isEditable(msg) && widget.canCompose;
    final hasText = (msg.text ?? '').isNotEmpty;

    showChatMenu(
      context: context,
      anchorRect: anchorRect,
      compact: true,
      items: [
        if (canSendNow)
          ChatMenuItem(
            icon: Symbols.send,
            label: l10n.scheduledSendNow,
            onTap: () => unawaited(_sendNow(msg)),
          ),
        ChatMenuItem(
          icon: Symbols.schedule,
          label: l10n.scheduledReschedule,
          onTap: () => unawaited(_reschedule(msg)),
        ),
        if (canEdit)
          ChatMenuItem(
            icon: Symbols.edit,
            label: l10n.scheduledEditTitle,
            onTap: () => unawaited(_startEdit(msg)),
          ),
        if (hasText)
          ChatMenuItem(
            icon: Symbols.content_copy,
            label: l10n.msgActionsCopy,
            onTap: () => unawaited(_copyMessage(msg)),
          ),
        ChatMenuItem(
          icon: Symbols.check_circle,
          label: l10n.scheduledActionSelect,
          dividerAfter: true,
          onTap: () => _toggleSelection(msg.id),
        ),
        ChatMenuItem(
          icon: Symbols.delete,
          label: l10n.scheduledDeleteConfirmLabel,
          destructive: true,
          onTap: () => unawaited(_deleteMany([msg])),
        ),
      ],
    );
  }

  Future<void> _sendNow(CachedMessage msg) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await _messagesModule.sendScheduledMessageNow(
      widget.accountId,
      widget.chatId,
      msg,
      notify: msg.delayedNotifySender,
    );
    if (!mounted) return;
    if (ok) {
      Haptics.send();
      setState(() {
        _messages.removeWhere((m) => m.id == msg.id);
        _selectedIds.remove(msg.id);
      });
      _scheduleNextFireRefresh();
      showCustomNotification(context, l10n.scheduledSentNow);
    } else {
      Haptics.error();
      showCustomNotification(context, l10n.scheduledSendNowFailed);
    }
  }

  Future<void> _sendSelectedNow() async {
    final selected = _selectedMessages;
    if (selected.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    var sentCount = 0;
    for (final msg in selected) {
      final ok = await _messagesModule.sendScheduledMessageNow(
        widget.accountId,
        widget.chatId,
        msg,
        notify: msg.delayedNotifySender,
      );
      if (ok) {
        sentCount++;
        if (mounted) {
          setState(() {
            _messages.removeWhere((m) => m.id == msg.id);
            _selectedIds.remove(msg.id);
          });
        }
      }
    }
    if (!mounted) return;
    _scheduleNextFireRefresh();
    if (sentCount > 0) {
      Haptics.send();
      showCustomNotification(context, l10n.scheduledSentNow);
    }
    if (sentCount < selected.length) {
      Haptics.error();
      showCustomNotification(context, l10n.scheduledSendNowFailed);
    }
  }

  Future<void> _reschedule(CachedMessage msg) async {
    final l10n = AppLocalizations.of(context)!;
    final initial = DateTime.fromMillisecondsSinceEpoch(
      msg.delayedTimeToFire ?? msg.time,
    );
    final when = await showScheduleTimePicker(
      context,
      initial: initial,
      title: l10n.scheduledPickTimeTitle,
      target: _targetKind,
    );
    if (when == null || !mounted) return;

    final ok = await _messagesModule.rescheduleMessage(
      widget.chatId,
      msg,
      timeToFire: when.millisecondsSinceEpoch,
    );
    if (!mounted) return;
    if (ok) {
      Haptics.send();
      showCustomNotification(
        context,
        l10n.scheduledRescheduledFor(formatDateTimeWords(l10n, when)),
      );
      await _load();
    } else {
      Haptics.error();
      showCustomNotification(context, l10n.scheduledEditFailed);
    }
  }

  Future<void> _rescheduleSelected() async {
    final selected = _selectedMessages;
    if (selected.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    final initial = DateTime.fromMillisecondsSinceEpoch(
      selected.first.delayedTimeToFire ?? selected.first.time,
    );
    final when = await showScheduleTimePicker(
      context,
      initial: initial,
      title: l10n.scheduledPickTimeTitle,
      target: _targetKind,
    );
    if (when == null || !mounted) return;

    var failed = false;
    for (final (index, msg) in selected.indexed) {
      final ok = await _messagesModule.rescheduleMessage(
        widget.chatId,
        msg,
        timeToFire: when.add(_partGap * index).millisecondsSinceEpoch,
      );
      if (!ok) failed = true;
    }
    if (!mounted) return;
    _clearSelection();
    if (!failed) {
      Haptics.send();
      showCustomNotification(
        context,
        l10n.scheduledRescheduledFor(formatDateTimeWords(l10n, when)),
      );
    } else {
      Haptics.error();
      showCustomNotification(context, l10n.scheduledEditFailed);
    }
    await _load();
  }

  Future<void> _startEdit(CachedMessage msg) async {
    final l10n = AppLocalizations.of(context)!;
    await OutgoingMessagePolicy.load(widget.accountId);
    if (!mounted) return;
    if (OutgoingMessagePolicy.requiresEncryption(
      widget.accountId,
      widget.chatId,
    )) {
      showCustomNotification(context, l10n.shareEncryptedUnsupported);
      return;
    }
    final text = msg.text ?? '';
    setState(() {
      _editing = msg;
      _editingTime = DateTime.fromMillisecondsSinceEpoch(
        msg.delayedTimeToFire ?? msg.time,
      );
      _composer.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _composer.setFormatRanges(msg.formatRanges);
      _hasText = text.trim().isNotEmpty;
    });
    _composerFocus.requestFocus();
  }

  void _cancelEdit({bool notify = true}) {
    if (notify && mounted) {
      setState(() {
        _editing = null;
        _editingTime = null;
        _composer.clear();
        _hasText = false;
      });
    } else {
      _editing = null;
      _editingTime = null;
      _composer.clear();
      _hasText = false;
    }
  }

  Future<void> _pickEditingTime() async {
    final current = _editingTime;
    if (current == null) return;
    final l10n = AppLocalizations.of(context)!;
    final picked = await showScheduleTimePicker(
      context,
      initial: current,
      title: l10n.scheduledPickTimeTitle,
      target: _targetKind,
    );
    if (picked == null || !mounted) return;
    setState(() => _editingTime = picked);
  }

  Future<void> _copyMessage(CachedMessage msg) async {
    final text = msg.text;
    if (text == null || text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    Haptics.selection();
    showCustomNotification(context, AppLocalizations.of(context)!.msgActionsCopied);
  }

  Future<void> _deleteMany(List<CachedMessage> targets) async {
    if (targets.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      title: targets.length == 1
          ? l10n.scheduledDeleteConfirmTitle
          : l10n.scheduledDeleteManyConfirmTitle(targets.length),
      message: l10n.scheduledDeleteConfirmMessage,
      confirmLabel: l10n.scheduledDeleteConfirmLabel,
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    final ids = [for (final m in targets) m.id];
    final ok = await _messagesModule.deleteScheduledMessages(
      widget.chatId,
      ids,
    );
    if (!mounted) return;
    if (ok) {
      Haptics.send();
      setState(() {
        _messages.removeWhere((m) => ids.contains(m.id));
        _selectedIds.removeAll(ids);
      });
      _scheduleNextFireRefresh();
    } else {
      Haptics.error();
      showCustomNotification(context, l10n.scheduledDeleteFailed);
    }
  }

  Future<void> _submitComposer() async {
    if (_sending) return;
    final editing = _editing;
    if (editing != null) {
      await _saveInlineEdit(editing);
      return;
    }
    await _scheduleComposerText();
  }

  Future<void> _saveInlineEdit(CachedMessage editing) async {
    final l10n = AppLocalizations.of(context)!;
    final content = _composer.buildContent();
    final trimmed = content.text.trim();
    final hasAttachments =
        editing.attachments != null && editing.attachments!.isNotEmpty;
    if (trimmed.isEmpty && !hasAttachments) return;
    final when =
        _editingTime ??
        DateTime.fromMillisecondsSinceEpoch(
          editing.delayedTimeToFire ?? editing.time,
        );
    final elements = trimmedElements(content.elements, content.text, trimmed);

    setState(() => _sending = true);
    var ok = false;
    try {
      ok = await _messagesModule.editScheduledMessage(
        widget.chatId,
        editing.id,
        text: trimmed,
        elements: elements,
        timeToFire: when.millisecondsSinceEpoch,
        notifySender: editing.delayedNotifySender,
      );
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      Haptics.send();
      _cancelEdit();
      await _load();
    } else {
      Haptics.error();
      showCustomNotification(context, l10n.scheduledEditFailed);
    }
  }

  MessagePartLimit _composerPartLimit() {
    final override = widget.partLimit;
    if (override != null) return override();
    if (!widget.encryptionEnabled || widget.accountId == 0) {
      return MessagePartLimit(
        maxLength: ServerLimits.of(widget.accountId).maxTextLength,
      );
    }
    return MessagePartLimit(
      maxBytes: E2eeService.instance.isActive(widget.accountId, widget.chatId)
          ? E2eeService.maxPlaintextBytes
          : kMaxEncryptedPlaintextBytes,
    );
  }

  Future<void> _scheduleComposerText() async {
    final l10n = AppLocalizations.of(context)!;
    final content = _composer.buildContent();
    final submittedText = content.text;
    final trimmed = submittedText.trim();
    if (trimmed.isEmpty || widget.accountId == 0) return;

    final picked = await showScheduleOptionsPicker(
      context,
      target: _targetKind,
    );
    if (picked == null || !mounted) return;

    final parts = splitMessage(
      trimmed,
      trimmedElements(content.elements, submittedText, trimmed),
      _composerPartLimit(),
    );
    if (parts.isEmpty) return;

    setState(() => _sending = true);
    final wires = <String>[];
    for (final part in parts) {
      if (widget.encryptionEnabled && widget.encryptOutgoing != null) {
        final wire = await widget.encryptOutgoing!(part.text);
        if (wire == null || !mounted) {
          if (mounted) setState(() => _sending = false);
          return;
        }
        wires.add(wire);
      } else {
        wires.add(part.text);
      }
    }

    var scheduledEnd = 0;
    try {
      for (final (index, part) in parts.indexed) {
        final encrypted = wires[index] != part.text;
        await _messagesModule.sendMessage(
          widget.accountId,
          widget.chatId,
          wires[index],
          notify: picked.notify,
          elements: encrypted ? const [] : part.elements,
          encryptedPayload: encrypted,
          scheduledTime: picked.time
              .add(_partGap * index)
              .millisecondsSinceEpoch,
        );
        scheduledEnd = part.end;
      }
      if (!mounted) return;
      if (_composer.text == submittedText) {
        _composer.clear();
      } else if (_composer.text.startsWith(submittedText)) {
        _composer.removeLeading(submittedText.length);
      }
      setState(() {
        _sending = false;
        _hasText = _composer.text.trim().isNotEmpty;
      });
      Haptics.send();
      showCustomNotification(
        context,
        l10n.chatScreenScheduledFor(formatDateTimeWords(l10n, picked.time)),
      );
      await _load();
    } catch (_) {
      if (!mounted) return;
      _composer.removeLeading(scheduledEnd);
      setState(() {
        _sending = false;
        _hasText = _composer.text.trim().isNotEmpty;
      });
      Haptics.error();
      showCustomNotification(context, l10n.chatScreenScheduleFailed);
    }
  }

  Future<void> _openAttachmentSheet() async {
    final l10n = AppLocalizations.of(context)!;
    final picked = await showScheduleOptionsPicker(
      context,
      target: _targetKind,
    );
    if (picked == null || !mounted) return;
    final scheduledTime = picked.time.millisecondsSinceEpoch;
    final notify = picked.notify;

    Future<void> schedulePhotos(
      List<PickedPhoto> items,
      String caption, {
      bool separate = false,
    }) async {
      if (widget.encryptionEnabled) {
        showCustomNotification(
          context,
          l10n.chatMediaSendScheduledEncryptedPhotos,
        );
        return;
      }
      final videos = items.where((p) => p.item.isVideo).toList();
      final photos = items.where((p) => !p.item.isVideo).toList();
      for (var i = 0; i < videos.length; i++) {
        final video = videos[i];
        final file =
            video.editedFile ??
            video.item.localFile ??
            await video.item.originFile();
        if (file == null) continue;
        if (DesktopVideoProbe.supported) {
          await DesktopVideoProbe.duration(file.path);
        }
        unawaited(
          UploadService.instance.sendVideo(
            accountId: widget.accountId,
            chatId: widget.chatId,
            tempId: UploadService.instance.newTempId(),
            file: file,
            caption: (photos.isEmpty && i == 0) ? caption : '',
            notify: notify,
            scheduledTime: scheduledTime,
          ),
        );
      }
      if (photos.isEmpty) return;
      final groups = separate && photos.length > 1
          ? [for (final p in photos) [p]]
          : [photos];
      for (var g = 0; g < groups.length; g++) {
        final jobs = <({File file, GalleryItem? item})>[];
        for (final photo in groups[g]) {
          final file =
              photo.editedFile ??
              photo.item.localFile ??
              await photo.item.originFile();
          if (file != null) {
            jobs.add((
              file: file,
              item: photo.editedFile == null ? photo.item : null,
            ));
          }
        }
        if (jobs.isEmpty) continue;
        unawaited(
          UploadService.instance.sendPhotos(
            accountId: widget.accountId,
            chatId: widget.chatId,
            tempId: UploadService.instance.newTempId(),
            jobs: jobs,
            caption: g == 0 ? caption : '',
            notify: notify,
            scheduledTime: scheduledTime,
          ),
        );
      }
      if (mounted) {
        Haptics.send();
        showCustomNotification(context, l10n.fontSettingsLoading);
      }
    }

    await showAttachmentSheet(
      context,
      title: widget.chatName,
      initialCaption: _composer.text.trim(),
      sendTarget: _targetKind,
      alreadyScheduled: true,
      onSend: (items, caption) => unawaited(schedulePhotos(items, caption)),
      onSendSeparately: (items, caption) =>
          unawaited(schedulePhotos(items, caption, separate: true)),
      videoNote: VideoNoteSend(
        limit: const Duration(milliseconds: VideoNoteController.maxMs),
        send: (file, durationMs, flags) => unawaited(
          UploadService.instance.sendVideoNote(
            accountId: widget.accountId,
            chatId: widget.chatId,
            tempId: UploadService.instance.newTempId(),
            file: file,
            durationMs: durationMs,
            flags: flags,
            notify: notify,
            scheduledTime: scheduledTime,
          ),
        ),
      ),
      onPickFile: widget.encryptionEnabled
          ? () => showCustomNotification(context, l10n.chatScreenNoEncryptFiles)
          : () => unawaited(
              _pickAndScheduleFile(scheduledTime: scheduledTime, notify: notify),
            ),
      onShareLocation: widget.encryptionEnabled
          ? () => showCustomNotification(
              context,
              l10n.chatScreenNoEncryptLocation,
            )
          : () => unawaited(
              _scheduleLocation(scheduledTime: scheduledTime, notify: notify),
            ),
      onCreatePoll: widget.encryptionEnabled
          ? () => showCustomNotification(context, l10n.chatScreenNoEncryptPolls)
          : () => unawaited(
              _schedulePoll(scheduledTime: scheduledTime, notify: notify),
            ),
      onSendContact: widget.encryptionEnabled
          ? (_) => showCustomNotification(
              context,
              l10n.chatScreenNoEncryptContacts,
            )
          : (contact) => unawaited(
              _scheduleContact(
                contact,
                scheduledTime: scheduledTime,
                notify: notify,
              ),
            ),
    );
  }

  Future<void> _pickAndScheduleFile({
    required int scheduledTime,
    required bool notify,
  }) async {
    final result = await AppLock.instance.external(
      () => FilePicker.platform.pickFiles(),
    );
    if (result == null || result.files.isEmpty) return;
    final picked = result.files.first;
    final path = picked.path;
    if (path == null) return;
    await UploadService.instance.sendFile(
      accountId: widget.accountId,
      chatId: widget.chatId,
      tempId: UploadService.instance.newTempId(),
      source: File(path),
      filename: picked.name,
      size: picked.size,
      notify: notify,
      scheduledTime: scheduledTime,
    );
  }

  Future<void> _scheduleLocation({
    required int scheduledTime,
    required bool notify,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (mounted) {
          showCustomNotification(context, l10n.chatMediaSendEnableLocation);
        }
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          showCustomNotification(context, l10n.chatMediaSendNoLocationAccess);
        }
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
      final sent = await _messagesModule.sendLocationMessage(
        widget.chatId,
        pos.latitude,
        pos.longitude,
        notify: notify,
        scheduledTime: scheduledTime,
      );
      if (!mounted) return;
      if (sent != null) {
        Haptics.send();
        showCustomNotification(
          context,
          l10n.chatMediaSendScheduledAt(
            formatDateTimeWords(
              l10n,
              DateTime.fromMillisecondsSinceEpoch(scheduledTime),
            ),
          ),
        );
        await _load();
      } else {
        Haptics.error();
        showCustomNotification(context, l10n.chatMediaSendScheduleFailed);
      }
    } catch (_) {
      if (mounted) {
        showCustomNotification(context, l10n.chatMediaSendLocationFailed);
      }
    }
  }

  Future<void> _scheduleContact(
    CachedContact contact, {
    required int scheduledTime,
    required bool notify,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final sent = await _messagesModule.sendContactMessage(
      widget.chatId,
      contact.id,
      notify: notify,
      scheduledTime: scheduledTime,
    );
    if (!mounted) return;
    if (sent != null) {
      Haptics.send();
      showCustomNotification(
        context,
        l10n.chatMediaSendScheduledAt(
          formatDateTimeWords(
            l10n,
            DateTime.fromMillisecondsSinceEpoch(scheduledTime),
          ),
        ),
      );
      await _load();
    } else {
      Haptics.error();
      showCustomNotification(context, l10n.chatMediaSendScheduleFailed);
    }
  }

  Future<void> _schedulePoll({
    required int scheduledTime,
    required bool notify,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final draft = await showCreatePollSheet(
      context,
      sendTarget: _targetKind,
      alreadyScheduled: true,
    );
    if (draft == null || !mounted) return;
    String? coverToken;
    if (draft.cover != null) {
      await imageFileDimensions(draft.cover!);
      coverToken = await UploadService.instance.uploadPhoto(
        draft.cover!,
        item: draft.coverItem,
        cancel: Completer<void>().future,
        onProgress: (_, _) {},
      );
      if (coverToken == null || !mounted) {
        if (mounted) {
          showCustomNotification(context, l10n.chatMediaSendScheduleFailed);
        }
        return;
      }
    }
    final sent = await _messagesModule.sendPollMessage(
      widget.chatId,
      draft.title,
      draft.answers,
      multiple: draft.multiple,
      anonymous: !draft.showVoters,
      canChangeAnswer: draft.canChangeAnswer,
      description: draft.description,
      coverToken: coverToken,
      notify: notify,
      scheduledTime: scheduledTime,
    );
    if (!mounted) return;
    if (sent != null) {
      Haptics.send();
      showCustomNotification(
        context,
        l10n.chatMediaSendScheduledAt(
          formatDateTimeWords(
            l10n,
            DateTime.fromMillisecondsSinceEpoch(scheduledTime),
          ),
        ),
      );
      await _load();
    } else {
      Haptics.error();
      showCustomNotification(context, l10n.chatMediaSendScheduleFailed);
    }
  }

  KeyEventResult _handleComposerKey(KeyEvent event) {
    if (isTouchPlatform || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final isEnter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!isEnter) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    final hasShift = keyboard.isShiftPressed;
    final hasModifier = keyboard.isControlPressed || keyboard.isMetaPressed;
    final sendOnEnter = AppSendOnEnter.current.value;
    if (sendOnEnter && !hasShift && !hasModifier) {
      unawaited(_submitComposer());
      return KeyEventResult.handled;
    }
    if (!sendOnEnter && hasModifier) {
      unawaited(_submitComposer());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final wp = _wallpaper;
    final hasWallpaper = wp != null && !wp.isNone;
    final canSendAllNow =
        _selectedMessages.isNotEmpty &&
        _selectedMessages.every(_messagesModule.canSendScheduledNow);

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: _isSelecting
          ? AppBar(
              backgroundColor: cs.surfaceContainerHigh,
              foregroundColor: cs.onSurface,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              leading: IconButton(
                icon: Icon(Symbols.close, color: cs.onSurface),
                onPressed: _clearSelection,
              ),
              title: Text(
                l10n.selectionBarSelectedCount(_selectedIds.length),
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  fontFamily: displayFontOf(context),
                ),
              ),
              actions: [
                if (canSendAllNow)
                  IconButton(
                    tooltip: l10n.scheduledSendNow,
                    icon: Icon(Symbols.send, color: cs.primary),
                    onPressed: () => unawaited(_sendSelectedNow()),
                  ),
                IconButton(
                  tooltip: l10n.scheduledReschedule,
                  icon: Icon(Symbols.schedule, color: cs.onSurface),
                  onPressed: () => unawaited(_rescheduleSelected()),
                ),
                IconButton(
                  tooltip: l10n.scheduledDeleteConfirmLabel,
                  icon: Icon(Symbols.delete, color: cs.error),
                  onPressed: () => unawaited(_deleteMany(_selectedMessages)),
                ),
              ],
            )
          : AppBar(
              backgroundColor: cs.surfaceContainerHigh,
              foregroundColor: cs.onSurface,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _titleFor(l10n),
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      fontFamily: displayFontOf(context),
                    ),
                  ),
                  Text(
                    _messages.isEmpty
                        ? widget.chatName
                        : '${widget.chatName} · ${_messages.length}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                      color: cs.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (hasWallpaper) ChatWallpaperView(wallpaper: wp),
                if (_loading)
                  const Center(child: SmallSpinner(size: 36))
                else if (_messages.isEmpty)
                  _emptyState(cs, l10n, hasWallpaper)
                else
                  _buildTimeline(cs, l10n),
              ],
            ),
          ),
          if (widget.canCompose) _buildComposer(cs, l10n),
        ],
      ),
    );
  }

  Widget _emptyState(
    ColorScheme cs,
    AppLocalizations l10n,
    bool hasWallpaper,
  ) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Symbols.schedule, size: 52, color: cs.primary),
        const SizedBox(height: 12),
        Text(
          l10n.scheduledEmpty,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: cs.onSurface,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.scheduledEmptyHint,
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
        ),
      ],
    );
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: hasWallpaper
            ? Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 20,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: content,
              )
            : content,
      ),
    );
  }

  Widget _buildTimeline(ColorScheme cs, AppLocalizations l10n) {
    return ExpressiveRefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        itemCount: _messages.length,
        itemBuilder: (context, index) {
          final msg = _messages[index];
          final fireMs = msg.delayedTimeToFire ?? msg.time;
          final prev = index > 0 ? _messages[index - 1] : null;
          final next = index + 1 < _messages.length ? _messages[index + 1] : null;
          final prevFire = prev == null
              ? null
              : (prev.delayedTimeToFire ?? prev.time);
          final nextFire = next == null
              ? null
              : (next.delayedTimeToFire ?? next.time);
          final showDateHeader = prevFire == null || !_isSameDay(prevFire, fireMs);
          final separatedBelow = nextFire == null || !_isSameDay(fireMs, nextFire);
          final selected = _selectedIds.contains(msg.id);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showDateHeader)
                _ScheduledDatePill(
                  label: _dateHeaderText(
                    l10n,
                    DateTime.fromMillisecondsSinceEpoch(fireMs),
                  ),
                ),
              _buildMessageRow(
                msg: msg,
                prev: showDateHeader ? null : prev,
                next: separatedBelow ? null : next,
                separatedAbove: showDateHeader,
                separatedBelow: separatedBelow,
                selected: selected,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildMessageRow({
    required CachedMessage msg,
    required CachedMessage? prev,
    required CachedMessage? next,
    required bool separatedAbove,
    required bool separatedBelow,
    required bool selected,
  }) {
    final bubble = Builder(
      builder: (bubbleContext) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_isSelecting) {
            _toggleSelection(msg.id);
            return;
          }
          final rect = globalRectOf(bubbleContext);
          if (rect != null) _openMessageMenu(msg, rect);
        },
        onLongPress: () {
          if (_isSelecting) {
            _toggleSelection(msg.id);
            return;
          }
          final rect = globalRectOf(bubbleContext);
          if (rect != null) _openMessageMenu(msg, rect);
        },
        onSecondaryTapUp: (details) =>
            _openMessageMenu(msg, anchorRectAt(details.globalPosition)),
        child: IgnorePointer(
          child: MessageBubble(
            message: msg,
            isMe: true,
            channelPost: widget.chatType == 'CHANNEL',
            myId: widget.accountId,
            prevMessage: prev,
            nextMessage: next,
            separatedAbove: separatedAbove,
            separatedBelow: separatedBelow,
            chatType: widget.chatType,
            chatId: widget.chatId,
            overrideStatus: 'scheduled',
          ),
        ),
      ),
    );

    if (!_isSelecting) return bubble;
    return InkWell(
      onTap: () => _toggleSelection(msg.id),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, right: 6, bottom: 10),
            child: SelectionCheckCircle(selected: selected),
          ),
          Expanded(child: bubble),
        ],
      ),
    );
  }

  Widget _buildComposer(ColorScheme cs, AppLocalizations l10n) {
    final editing = _editing;
    final editingTime = _editingTime;
    return Material(
      color: cs.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (editing != null && editingTime != null)
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.4),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Symbols.edit, size: 18, color: cs.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            l10n.scheduledEditTitle,
                            style: TextStyle(
                              color: cs.primary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => unawaited(_pickEditingTime()),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Symbols.schedule,
                                    size: 13,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      formatDateTimeWords(l10n, editingTime),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: cs.onSurfaceVariant,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Symbols.close, color: cs.onSurfaceVariant),
                      onPressed: _cancelEdit,
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (editing == null)
                    IconButton(
                      icon: Icon(
                        Symbols.attach_file,
                        color: cs.onSurfaceVariant,
                      ),
                      onPressed: _sending
                          ? null
                          : () => unawaited(_openAttachmentSheet()),
                    ),
                  Expanded(
                    child: Focus(
                      onKeyEvent: (_, event) => _handleComposerKey(event),
                      child: TextField(
                        controller: _composer,
                        focusNode: _composerFocus,
                        readOnly: _sending,
                        minLines: 1,
                        maxLines: 5,
                        textCapitalization: TextCapitalization.sentences,
                        inputFormatters: const [MessageLengthFormatter()],
                        style: TextStyle(color: cs.onSurface, fontSize: 15),
                        contextMenuBuilder: _sending
                            ? null
                            : (_, state) => FormatSelectionToolbar(
                                controller: _composer,
                                editableState: state,
                              ),
                        decoration: InputDecoration(
                          hintText: editing == null
                              ? l10n.scheduledComposerHint
                              : l10n.scheduledMessageTextHint,
                          hintStyle: TextStyle(color: cs.onSurfaceVariant),
                          filled: true,
                          fillColor: cs.surfaceContainerHighest,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 11,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: Material(
                      color: (editing != null || _hasText) && !_sending
                          ? cs.primary
                          : cs.surfaceContainerHighest,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: (editing != null || _hasText) && !_sending
                            ? () => unawaited(_submitComposer())
                            : null,
                        child: Center(
                          child: _sending
                              ? SmallSpinner(
                                  size: 18,
                                  color: cs.onPrimary,
                                )
                              : Icon(
                                  editing != null
                                      ? Symbols.check
                                      : Symbols.schedule_send,
                                  size: 22,
                                  color: editing != null || _hasText
                                      ? cs.onPrimary
                                      : cs.onSurfaceVariant,
                                ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScheduledDatePill extends StatelessWidget {
  final String label;

  const _ScheduledDatePill({required this.label});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
