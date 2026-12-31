import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../backend/api.dart';
import '../../../../backend/modules/chats.dart';
import '../../../../backend/modules/comments.dart';
import '../../../../backend/modules/message_copy.dart';
import '../../../../backend/modules/messages.dart';
import '../../../../backend/modules/outbox.dart';
import '../../../../backend/modules/outgoing_reply.dart';
import '../../../../backend/modules/sent_message.dart';
import '../../../../core/config/app_commands.dart';
import '../../../../core/crypto/message_decryption_cache.dart';
import '../../../../core/plugins/plugin_outgoing_text.dart';
import '../../../../core/storage/app_database.dart';
import '../../../../core/cache/message_session_cache.dart';
import '../../../../core/storage/draft_store.dart';
import '../../../../core/crypto/e2ee_service.dart';
import '../../../../core/crypto/outgoing_message_policy.dart';
import '../../../../core/utils/haptics.dart';
import '../../../../core/utils/logger.dart';
import '../../../../core/utils/message_splitter.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../../main.dart';
import '../../../commands/commands.dart';
import '../../../widgets/rich_message_controller.dart';
import 'chat_controller.dart';
import '../../../../backend/modules/forward_sender.dart';

class _OutgoingText {
  _OutgoingText({required this.message, required this.plaintext, this.reply});

  CachedMessage message;
  final String plaintext;
  final OutgoingReply? reply;

  bool get encrypted => message.text != plaintext;
}

// #***! текстовые сообщения + пересылка + reply-состояние; медиа-отправка
// живёт отдельно в ChatMediaSendController — здесь то, что завязано на
// reply/draft/slash-команды/подтверждение отправки
class ChatTextSendController {
  final Api _api;
  final MessagesModule _messages;
  final CommentsModule _comments;
  // #***! сквозное шифрование живёт рядом: открытый текст запечатывается локально
  final ChatController chatController;
  final RichMessageController messageController;
  final ValueNotifier<bool> hasText;
  final ValueNotifier<CachedMessage?> replyTo;
  final ValueNotifier<ForwardRequest?> pendingForward;
  final bool commentsMode;
  final String? commentPostId;
  final VoidCallback bumpMessages;
  final VoidCallback scrollToBottom;
  final VoidCallback focusComposer;
  final void Function(String?) setLastSentId;
  final void Function(String) notify;
  final bool Function() isMounted;
  final AppLocalizations Function() l10nOf;
  final CachedChat? Function() chatOf;
  final Future<String?> Function(String text, {bool notify}) encryptOutgoing;
  final Future<void> Function(SlashCommand command, String args) executeCommand;
  final void Function(CachedMessage) checkPrankTrigger;
  final Future<bool> Function({int parts}) confirmSend;
  final MessagePartLimit Function() partLimit;

  ChatTextSendController({
    Api? apiClient,
    MessagesModule? messageSender,
    CommentsModule? commentSender,
    required this.chatController,
    required this.messageController,
    required this.hasText,
    required this.replyTo,
    required this.pendingForward,
    required this.commentsMode,
    required this.commentPostId,
    required this.bumpMessages,
    required this.scrollToBottom,
    required this.focusComposer,
    required this.setLastSentId,
    required this.notify,
    required this.isMounted,
    required this.l10nOf,
    required this.chatOf,
    required this.encryptOutgoing,
    required this.executeCommand,
    required this.checkPrankTrigger,
    required this.confirmSend,
    required this.partLimit,
  }) : _api = apiClient ?? api,
       _messages = messageSender ?? messagesModule,
       _comments = commentSender ?? commentsModule;

  int get _myId => chatController.myId;
  int get _chatId => chatController.chatId;

  bool get _encrypted =>
      OutgoingMessagePolicy.requiresEncryption(_myId, _chatId);

  Future<Uint8List?> _seal(int accountId, int chatId, String plaintext) =>
      E2eeService.instance.isActive(accountId, chatId)
      ? E2eeService.instance.sealText(accountId, chatId, plaintext)
      : Future.value(null);

  static const int _maxClockSkewMs = 24 * 60 * 60 * 1000;

  static int _serverTimeOf(String messageId, {required int fallback}) {
    final id = int.tryParse(messageId);
    if (id == null || id <= 0) return fallback;
    final time = messageIdToTime(id);
    return (time - fallback).abs() < _maxClockSkewMs ? time : fallback;
  }

  // #***! доступен _pickReplyChat (остаётся в chat_screen.dart, навигация)
  int? replySourceChatId;
  bool _forwardSending = false;
  bool _composing = false;
  Future<void>? _splitDispatch;

  void startReply(CachedMessage message) {
    cancelForward();
    replyTo.value = message;
    replySourceChatId = null;
    focusComposer();
  }

  void cancelReply() {
    replyTo.value = null;
    replySourceChatId = null;
  }

  bool canRetry(CachedMessage message) =>
      !commentsMode &&
      message.status == 'error' &&
      (message.attachments?.isEmpty ?? true) &&
      (message.text?.isNotEmpty ?? false);

  Future<void> retry(CachedMessage failed) async {
    if (!canRetry(failed)) return;
    final accountId = _myId;
    final chatId = _chatId;
    if (!await AppDatabase.requeueFailedMessage(accountId, chatId, failed.id)) {
      return;
    }
    final queued = failed.copyWith(status: 'pending');
    final index = chatController.indexOfId(failed.id);
    if (index != -1 && isMounted()) {
      chatController.setMessageAt(index, queued);
      bumpMessages();
    }
    MessageSessionCache.replace(accountId, chatId, failed.id, (_) => queued);
    await chats.reconcileLastMessage(accountId, chatId);
    unawaited(OutboxService.instance.flush());
  }

  OutgoingReply? takeReply() {
    final reply = OutgoingReply.of(
      replyTo.value,
      sourceChatId: replySourceChatId,
    );
    cancelReply();
    return reply;
  }

  void setForwardRequest(ForwardRequest request) {
    cancelReply();
    pendingForward.value = request;
  }

  void cancelForward() {
    pendingForward.value = null;
  }

  void toggleForwardSender() {
    final request = pendingForward.value;
    if (request == null || _forwardSending) return;
    if (!request.hideSender && !request.canHideSender) {
      Haptics.error();
      notify(l10nOf().forwardHideSenderUnavailable);
      return;
    }
    Haptics.selection();
    pendingForward.value = request.withHideSender(!request.hideSender);
  }

  Future<void> _syncForwardOutgoing(
    CachedMessage message, {
    String? removeId,
  }) async {
    try {
      if (removeId != null && removeId != message.id) {
        await AppDatabase.deleteMessage(
          message.accountId,
          message.chatId,
          removeId,
        );
      }
      await AppDatabase.saveMessages([message.toDbRow()]);
    } catch (e) {
      logger.w('Пересылаемое ${message.id} не сохранилось: $e');
    }
    try {
      await ForwardSender.recordInChatList(message);
    } catch (e) {
      logger.w('Пересылаемое ${message.id} не попало в список чатов: $e');
    }
  }

  Future<bool> sendForwardRequest({bool notify = true}) async {
    var request = pendingForward.value;
    if (request == null) return true;
    if (_encrypted) {
      cancelForward();
      this.notify(l10nOf().e2eeForwardBlocked);
      return false;
    }
    if (_api.state != SessionState.online) {
      this.notify(l10nOf().forwardOffline);
      return false;
    }
    final accountId = _myId;
    final chatId = _chatId;
    final epoch = _messages.sessionEpoch;
    Haptics.send();
    while (request != null && request.messages.isNotEmpty) {
      if (!identical(pendingForward.value, request)) return false;
      if (_myId != accountId ||
          _chatId != chatId ||
          _messages.sessionEpoch != epoch) {
        return false;
      }
      final source = request.messages.first;
      final sent = request.hideSender
          ? await _sendOneCopy(source, accountId, chatId, epoch, notify: notify)
          : await _sendOneForward(
              source,
              request,
              accountId,
              chatId,
              epoch,
              notify: notify,
            );
      if (!sent || !isMounted()) return false;
      if (!identical(pendingForward.value, request)) return false;
      final remaining = request.messages.skip(1).toList(growable: false);
      if (remaining.isEmpty) break;
      request = request.withMessages(remaining);
      pendingForward.value = request;
    }
    cancelForward();
    return true;
  }

  Future<bool> _sendOneForward(
    CachedMessage source,
    ForwardRequest request,
    int accountId,
    int chatId,
    int epoch, {
    bool notify = true,
  }) {
    final optimistic = request.optimisticForward(
      source,
      myId: accountId,
      targetChatId: chatId,
      tempId: chatController.nextTempId(),
      status: 'sending',
    );
    return _deliverForwarded(
      optimistic,
      () => ForwardSender.sendForward(
        optimistic.accountId,
        optimistic.chatId,
        request,
        source,
        optimistic: optimistic,
        sender: _messages,
        expectedSessionEpoch: epoch,
        notify: notify,
      ),
    );
  }

  Future<bool> _sendOneCopy(
    CachedMessage source,
    int accountId,
    int chatId,
    int epoch, {
    bool notify = true,
  }) async {
    final copy = MessageCopy.of(source);
    if (copy == null) return false;
    final optimistic = copy.toOutgoing(
      accountId: accountId,
      chatId: chatId,
      tempId: chatController.nextTempId(),
      time: DateTime.now().millisecondsSinceEpoch,
    );
    return _deliverForwarded(
      optimistic,
      () => ForwardSender.sendCopy(
        optimistic.accountId,
        optimistic.chatId,
        source,
        sender: _messages,
        expectedSessionEpoch: epoch,
        notify: notify,
      ),
    );
  }

  Future<bool> _deliverForwarded(
    CachedMessage optimistic,
    Future<CachedMessage> Function() send,
  ) async {
    bool canUpdateChat() =>
        isMounted() &&
        _myId == optimistic.accountId &&
        _chatId == optimistic.chatId;
    chatController.addMessage(optimistic);
    bumpMessages();
    scrollToBottom();
    await _syncForwardOutgoing(optimistic);
    try {
      final sent = await send();
      if (canUpdateChat()) {
        final index = chatController.indexOfId(optimistic.id);
        if (index != -1) {
          chatController.setMessageAt(index, sent);
          bumpMessages();
        }
      }
      await _syncForwardOutgoing(sent, removeId: optimistic.id);
      return true;
    } catch (_) {
      final index = chatController.indexOfId(optimistic.id);
      if (index != -1 && canUpdateChat()) {
        chatController.removeMessageAt(index);
        bumpMessages();
      }
      try {
        await AppDatabase.deleteMessage(
          optimistic.accountId,
          optimistic.chatId,
          optimistic.id,
        );
        await chats.reconcileLastMessage(
          optimistic.accountId,
          optimistic.chatId,
        );
      } catch (e) {
        logger.w('Несостоявшаяся пересылка ${optimistic.id} не убрана: $e');
      }
      if (canUpdateChat()) {
        Haptics.error();
        notify(l10nOf().forwardFailed);
      }
      return false;
    }
  }

  Future<void> sendMessage({bool notify = true}) async {
    if (pendingForward.value == null) {
      await sendTextMessage(notify: notify);
      return;
    }
    if (_forwardSending || _myId == 0) return;
    _forwardSending = true;
    try {
      if (!await confirmSend(parts: composerParts().length) || !isMounted()) {
        return;
      }
      final forwarded = await sendForwardRequest(notify: notify);
      if (!forwarded || !isMounted()) return;
      if (messageController.text.trim().isEmpty) return;
      await sendTextMessage(confirmed: true, notify: notify);
    } finally {
      _forwardSending = false;
    }
  }

  List<MessagePart> composerParts() {
    final content = messageController.buildContent();
    return splitMessage(content.text, content.elements, partLimit());
  }

  Future<void> sendTextMessage({
    bool confirmed = false,
    bool notify = true,
  }) async {
    if (_myId == 0 || _composing) return;
    final text = messageController.buildContent().text.trim();
    if (text.isEmpty) return;

    final command = AppCommands.current.value && text.startsWith('/')
        ? CommandRegistry.instance.find(text)
        : null;
    if (command != null) {
      final args = commandArgs(text);
      messageController.clear();
      hasText.value = false;
      unawaited(executeCommand(command, args));
      return;
    }

    final epoch = _messages.sessionEpoch;
    _composing = true;
    final List<_OutgoingText> outgoing;
    try {
      outgoing = await _composeText(confirmed: confirmed);
    } finally {
      _composing = false;
    }
    if (outgoing.isEmpty) return;

    _showComposed(outgoing);
    await _queueForDispatch(outgoing, epoch, notify: notify);
  }

  Future<List<_OutgoingText>> _composeText({required bool confirmed}) async {
    final accountId = _myId;
    final chatId = _chatId;
    bool showing() => _isShowing(accountId, chatId);

    final parts = composerParts();
    if (!confirmed && (!await confirmSend(parts: parts.length) || !showing())) {
      return const [];
    }

    final sealed = <({MessagePart part, String wire, Uint8List? seal})>[];
    for (final part in parts) {
      final wire = await encryptOutgoing(part.text);
      if (wire == null || !showing()) return const [];
      final seal = wire == part.text
          ? null
          : await _seal(accountId, chatId, part.text);
      if (!showing()) return const [];
      sealed.add((part: part, wire: wire, seal: seal));
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final online = _api.state == SessionState.online;
    final reply = takeReply();
    final splitId = parts.length > 1 ? MessagesModule.newClientId() : null;
    return [
      for (final (index, (:part, :wire, :seal)) in sealed.indexed)
        _OutgoingText(
          plaintext: part.text,
          reply: index == 0 ? reply : null,
          message: CachedMessage(
            id: chatController.nextTempId(),
            accountId: accountId,
            chatId: chatId,
            senderId: accountId,
            text: wire,
            time: now + index,
            status: online ? 'sending' : 'pending',
            payload: {
              'cid': MessagesModule.newClientId(),
              CachedMessage.splitKey: ?splitId,
              if (index == 0 && reply != null) 'link': reply.linkIn(chatId),
              if (wire == part.text && part.elements.isNotEmpty)
                'elements': part.elements,
            },
            sealedText: seal,
            e2ee: seal == null
                ? CachedMessage.e2eeNone
                : CachedMessage.e2eeText,
          ),
        ),
    ];
  }

  bool _isShowing(int accountId, int chatId) =>
      isMounted() && _myId == accountId && _chatId == chatId;

  void _showComposed(List<_OutgoingText> outgoing) {
    final first = outgoing.first.message;
    hasText.value = false;
    setLastSentId(outgoing.last.message.id);
    for (final part in outgoing) {
      final message = part.message;
      if (part.encrypted) {
        MessageDecryptionCache.instance.seed(
          message.id,
          part.plaintext,
          accountId: message.accountId,
          chatId: message.chatId,
          cipherText: message.text!,
        );
      }
      chatController.addMessage(message);
    }
    clearComposer(first.accountId, first.chatId);
    bumpMessages();

    // Instant tactile "whoosh" the moment the message leaves the composer,
    // not after the network round-trip — feedback must feel immediate.
    Haptics.send();

    scrollToBottom();
    checkPrankTrigger(first);
  }

  Future<void> _queueForDispatch(
    List<_OutgoingText> outgoing,
    int epoch, {
    bool notify = true,
  }) {
    final ahead = _splitDispatch;
    Future<void> run() async {
      if (!await _saveComposed(outgoing)) return;
      if (outgoing.first.message.status != 'sending') return;
      if (ahead != null) await ahead;
      await _dispatch(outgoing, epoch, notify: notify);
    }

    final own = run();
    if (outgoing.length > 1) {
      late final Future<void> barrier;
      void release() {
        if (identical(_splitDispatch, barrier)) _splitDispatch = null;
      }

      barrier = own.then((_) => release(), onError: (_) => release());
      _splitDispatch = barrier;
    }
    return own;
  }

  Future<void> _dispatch(
    List<_OutgoingText> outgoing,
    int epoch, {
    bool notify = true,
  }) async {
    for (final (index, part) in outgoing.indexed) {
      final rest = outgoing.sublist(index + 1);
      try {
        final sentAt = await _deliver(
          part,
          epoch,
          isLast: rest.isEmpty,
          notify: notify,
        );
        if (sentAt != null && rest.isNotEmpty) await _keepAfter(sentAt, rest);
      } catch (e) {
        await _settleFailure(e, [part, ...rest]);
        return;
      }
    }
  }

  Future<bool> _saveComposed(List<_OutgoingText> outgoing) async {
    if (commentsMode) return true;
    try {
      await AppDatabase.saveMessages([
        for (final part in outgoing) part.message.toDbRow(),
      ]);
    } catch (e) {
      logger.e('Не удалось сохранить исходящее сообщение: $e');
      final first = outgoing.first.message;
      if (_isShowing(first.accountId, first.chatId)) {
        for (final part in outgoing) {
          _updateShown(part.message.copyWith(status: 'error'));
        }
        bumpMessages();
        notify(l10nOf().chatTextSendSaveFailed);
      }
      return false;
    }
    await _previewInChatList(outgoing.last.message);
    return true;
  }

  Future<void> _previewInChatList(CachedMessage message) async {
    try {
      await chats.applyOutgoing(
        message.accountId,
        message.chatId,
        messageId: message.id,
        time: message.time,
        text: message.text ?? '',
        status: message.status!,
        elements: _elementsOf(message),
      );
    } catch (e) {
      logger.w('Строка чата ${message.chatId} не обновлена: $e');
    }
  }

  static List<Map<String, dynamic>> _elementsOf(CachedMessage message) =>
      (message.payload?['elements'] as List?)?.cast<Map<String, dynamic>>() ??
      const [];

  bool _updateShown(CachedMessage message) {
    final index = chatController.indexOfId(message.id);
    if (index == -1 || !_isShowing(message.accountId, message.chatId)) {
      return false;
    }
    chatController.setMessageAt(index, message);
    return true;
  }

  Future<int?> _deliver(
    _OutgoingText part,
    int epoch, {
    required bool isLast,
    bool notify = true,
  }) async {
    final composed = part.message;
    final accountId = composed.accountId;
    final chatId = composed.chatId;
    final tempId = composed.id;
    final wireText = composed.text!;
    final encrypted = part.encrypted;
    final elements = _elementsOf(composed);

    if (!commentsMode) {
      final stored = await AppDatabase.loadMessage(accountId, chatId, tempId);
      if (stored == null ||
          stored['status'] != 'sending' ||
          stored['deleted'] != 0) {
        await chats.reconcileLastMessage(accountId, chatId);
        return null;
      }
    }
    void checkSession() {
      if (_messages.sessionEpoch != epoch) {
        throw StateError('Сессия изменилась до отправки');
      }
    }

    checkSession();
    final accepted = commentsMode
        ? SentMessage(
            await _comments.sendComment(
              accountId,
              chatId,
              commentPostId!,
              wireText,
              replyToMessageId: part.reply?.messageId,
              elements: elements,
            ),
          )
        : await _messages.sendMessage(
            accountId,
            chatId,
            wireText,
            notify: notify,
            replyToMessageId: part.reply?.messageId,
            replySourceChatId: part.reply?.sourceChatId,
            elements: elements,
            beforeSend: checkSession,
            encryptedPayload: encrypted,
            clientId: composed.clientId,
          );

    final showing = _isShowing(accountId, chatId);
    final index = chatController.indexOfId(tempId);
    final sentAt = _serverTimeOf(accepted.id, fallback: composed.time);
    if (showing && index == -1) return sentAt;

    final sent = CachedMessage(
      id: accepted.id.isNotEmpty ? accepted.id : tempId,
      accountId: accountId,
      chatId: chatId,
      senderId: accountId,
      text: encrypted ? wireText : (accepted.text ?? wireText),
      time: sentAt,
      status: 'sent',
      payload: encrypted
          ? composed.payload
          : accepted.payloadOver(composed.payload),
      sealedText: composed.sealedText,
      e2ee: composed.e2ee,
    );
    if (encrypted) {
      MessageDecryptionCache.instance.adopt(
        tempId,
        sent.id,
        accountId: accountId,
        chatId: chatId,
      );
    }
    if (showing) {
      chatController.setMessageAt(index, sent);
      bumpMessages();
    }
    if (commentsMode) return sentAt;

    MessageSessionCache.replace(accountId, chatId, tempId, (_) => sent);
    if (sent.id != tempId) {
      await AppDatabase.deleteMessage(accountId, chatId, tempId);
    }
    await chatController.persistOutgoing(sent);
    if (isLast) {
      unawaited(
        chats.applyOutgoing(
          accountId,
          chatId,
          messageId: sent.id,
          time: sentAt,
          text: sent.text!,
          status: 'sent',
          elements: encrypted ? elements : (accepted.elements ?? elements),
          replacesTime: composed.time,
        ),
      );
    }
    return sentAt;
  }

  Future<void> _keepAfter(int sentAt, List<_OutgoingText> rest) async {
    final delta = sentAt + 1 - rest.first.message.time;
    if (delta <= 0) return;
    for (final part in rest) {
      final moved = part.message.copyWith(time: part.message.time + delta);
      part.message = moved;
      _updateShown(moved);
      if (!commentsMode) {
        MessageSessionCache.replace(
          moved.accountId,
          moved.chatId,
          moved.id,
          (_) => moved,
        );
      }
    }
    if (commentsMode) return;
    final last = rest.last.message;
    await AppDatabase.shiftSendingMessages(last.accountId, last.chatId, [
      for (final part in rest) part.message.id,
    ], delta);
    await _previewInChatList(last);
  }

  Future<void> _settleFailure(Object error, List<_OutgoingText> parts) async {
    final failed = parts.first;
    final accountId = failed.message.accountId;
    final chatId = failed.message.chatId;
    if (failed.reply?.sourceChatId != null && parts.length == 1) {
      await _dropRejectedReply(error, failed.message);
      return;
    }

    final status = failed.message.withSendFailure(error).status!;
    if (status == 'error') logger.w('Отправка отклонена сервером: $error');
    var shown = false;
    var stored = false;
    for (final part in parts) {
      final queued = part.message.copyWith(status: status);
      if (!commentsMode) {
        if (!await AppDatabase.updateSendingMessageStatus(
          accountId,
          chatId,
          queued.id,
          status,
        )) {
          continue;
        }
        stored = true;
        MessageSessionCache.replace(
          accountId,
          chatId,
          queued.id,
          (_) => queued,
        );
      }
      shown = _updateShown(queued) || shown;
    }
    if (shown) bumpMessages();
    if (stored) await chats.reconcileLastMessage(accountId, chatId);
    if (status == 'pending' && !commentsMode) {
      OutboxService.instance.retrySoon();
    }
  }

  Future<void> _dropRejectedReply(Object error, CachedMessage message) async {
    logger.w('Cross-chat reply rejected: $error');
    final showing = _isShowing(message.accountId, message.chatId);
    final index = chatController.indexOfId(message.id);
    if (index != -1 && showing) {
      chatController.removeMessageAt(index);
      bumpMessages();
    }
    unawaited(
      AppDatabase.deleteMessage(message.accountId, message.chatId, message.id),
    );
    if (showing) {
      Haptics.error();
      notify(error.toString());
    }
  }

  CachedMessage _replaceMessage(
    int index, {
    String? id,
    String? text,
    String? status,
  }) {
    final old = chatController.messages[index];
    final updated = CachedMessage(
      id: id ?? old.id,
      accountId: old.accountId,
      chatId: old.chatId,
      senderId: old.senderId,
      text: text ?? old.text,
      time: old.time,
      status: status ?? old.status,
      payload: old.payload,
      attachments: old.attachments,
      isControl: old.isControl,
      editHistory: old.editHistory,
      sealedText: old.sealedText,
      e2ee: old.e2ee,
    );
    chatController.setMessageAt(index, updated);
    bumpMessages();
    return updated;
  }

  Future<String> postCommandMessage(String text) async {
    if (!isMounted() || _myId == 0) return '';
    final outgoing = await preparePluginOutgoingText(
      text,
      (plaintext) => encryptOutgoing(plaintext, notify: false),
    );
    if (!isMounted()) return '';
    final tempId = chatController.nextTempId();
    final now = DateTime.now().millisecondsSinceEpoch;
    final online = _api.state == SessionState.online;
    final composed = CachedMessage(
      id: tempId,
      accountId: _myId,
      chatId: _chatId,
      senderId: _myId,
      text: outgoing.wireText,
      time: now,
      status: online ? 'sending' : 'pending',
    );
    if (outgoing.encrypted) {
      MessageDecryptionCache.instance.seed(
        tempId,
        outgoing.plaintext,
        accountId: _myId,
        chatId: _chatId,
        cipherText: outgoing.wireText,
      );
    }
    chatController.addMessage(composed);
    bumpMessages();
    scrollToBottom();
    unawaited(chatController.persistOutgoing(composed));
    unawaited(
      chats.applyOutgoing(
        _myId,
        _chatId,
        messageId: tempId,
        time: now,
        text: outgoing.wireText,
        status: composed.status ?? 'sending',
      ),
    );
    if (!online) return tempId;
    try {
      final actualId = (await _messages.sendMessage(
        _myId,
        _chatId,
        outgoing.wireText,
        encryptedPayload: outgoing.encrypted,
      )).id;
      final realId = actualId.isNotEmpty ? actualId : tempId;
      final i = chatController.indexOfId(tempId);
      if (i != -1) {
        final sent = _replaceMessage(i, id: realId, status: 'sent');
        if (outgoing.encrypted) {
          MessageDecryptionCache.instance.adopt(
            tempId,
            realId,
            accountId: _myId,
            chatId: _chatId,
          );
        }
        unawaited(chatController.persistOutgoing(sent, removeId: tempId));
        unawaited(
          chats.applyOutgoing(
            _myId,
            _chatId,
            messageId: realId,
            time: now,
            text: outgoing.wireText,
            status: 'sent',
          ),
        );
      }
      return realId;
    } catch (_) {
      return tempId;
    }
  }

  Future<void> updateCommandMessage(String id, String text) async {
    if (id.isEmpty) return;
    final outgoing = await preparePluginOutgoingText(
      text,
      (plaintext) => encryptOutgoing(plaintext, notify: false),
    );
    if (!isMounted()) return;
    final i = chatController.indexOfId(id);
    if (i != -1) {
      final edited = _replaceMessage(
        i,
        text: outgoing.wireText,
        status: 'EDITED',
      );
      if (outgoing.encrypted) {
        MessageDecryptionCache.instance.seed(
          id,
          outgoing.plaintext,
          accountId: _myId,
          chatId: _chatId,
          cipherText: outgoing.wireText,
        );
      }
      unawaited(chatController.persistOutgoing(edited));
    }
    if (!id.startsWith('temp_')) {
      await _messages.editMessage(
        _chatId,
        id,
        text: outgoing.wireText,
        encryptedPayload: outgoing.encrypted,
      );
    }
  }

  void clearComposer(int accountId, int chatId) {
    hasText.value = false;
    messageController.clear();
    if (!commentsMode && DraftStore.instance.get(accountId, chatId) != null) {
      unawaited(DraftStore.instance.clear(accountId, chatId));
    }
  }
}
