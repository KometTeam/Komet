import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../backend/api.dart';
import '../../backend/modules/account/account_models.dart';
import '../../backend/modules/chat_preview.dart';
import '../../backend/modules/chats.dart';
import '../../backend/modules/messages.dart';
import '../../core/protocol/opcode_map.dart';
import '../../core/protocol/packet.dart';
import '../crypto/e2ee_service.dart';
import '../../core/storage/app_database.dart';
import '../../core/storage/token_storage.dart';
import '../config/komet_settings.dart';
import '../utils/logger.dart';
import 'fkm_bridge.dart';
import 'launcher_badge.dart';
import 'push_service.dart';

const _fallbackSender = 'MAX';
const _hiddenPreview = 'Новое сообщение';
const _unreadThrottle = Duration(milliseconds: 300);

// #***! FKM, своё фоновое уведомление для флейвора без гугла
/// FKM — уведомления через собственное фоновое соединение, без FCM.
///
/// Пуш из сокета превращается в тот же набор полей, что присылает FCM, и
/// отрисовывается нативным `KometNotifier` — общий код с пушевой версией.
class FkmController {
  FkmController._();
  static final FkmController instance = FkmController._();

  // #***! enabled, на него подписан переключатель в настройках
  final ValueNotifier<bool> enabled = ValueNotifier(false);

  final ValueNotifier<bool> dismissed = ValueNotifier(false);

  Api? _api;
  StreamSubscription<Packet>? _pushSub;
  StreamSubscription<SessionState>? _stateSub;
  Timer? _unreadTimer;
  int? _sentUnread;
  bool _started = false;
  Future<void>? _initializing;

  bool get isSupported => FkmBridge.instance.isSupported;

  Future<void> get ready => _initializing ?? Future.value();

  // #***! подписка на пуши сокета и сессию
  Future<void> init(Api api) {
    if (_started || !isSupported) return ready;
    _started = true;
    return _initializing = _init(api);
  }

  Future<void> _init(Api api) async {
    _api = api;

    FkmBridge.instance.setCallbacks(
      onDisabled: _onDisabledFromNotification,
      onDismissed: _onDismissedFromShade,
    );
    enabled.value = await FkmBridge.instance.isEnabled();
    if (enabled.value) {
      dismissed.value = await FkmBridge.instance.isDismissed();
    }

    _pushSub = api.pushStream
        .where(
          (packet) =>
              packet.opcode == Opcode.notifMessage ||
              packet.opcode == Opcode.notifMsgDelete,
        )
        .listen(_onPush);
    _stateSub = api.stateStream.listen(_onSessionState);
    for (final source in BadgeCount.chatSources) {
      source.addListener(_scheduleUnread);
    }

    if (enabled.value) {
      await initLocalNotificationActions();
      await FkmBridge.instance.setEnabled(true);
      await _pushConnectionState();
      _scheduleUnread();
    }
  }

  // #***! включение и выключение сервиса
  /// Возвращает false, если пользователь не выдал разрешение на уведомления.
  Future<bool> setEnabled(bool value) async {
    if (!isSupported) return false;
    if (value && !await FkmBridge.instance.requestNotificationPermission()) {
      return false;
    }
    if (value) await initLocalNotificationActions();
    await FkmBridge.instance.setEnabled(value);
    enabled.value = value;
    dismissed.value = false;
    _sentUnread = null;
    if (value) {
      await _pushConnectionState();
      _scheduleUnread();
    }
    return true;
  }

  // #***! выключили FKM кнопкой в уведомлении
  void _onDisabledFromNotification() {
    enabled.value = false;
    dismissed.value = false;
    _sentUnread = null;
  }

  // #***! смахнули постоянное уведомление, сервис живёт, но без него в шторке
  void _onDismissedFromShade() {
    if (enabled.value) dismissed.value = true;
  }

  Future<void> refreshDismissed() async {
    if (!_started || !enabled.value) return;
    dismissed.value = await FkmBridge.instance.isDismissed();
  }

  Future<void> restoreNotification() async {
    await FkmBridge.instance.restoreNotification();
    dismissed.value = false;
  }

  void _onSessionState(SessionState state) {
    if (!enabled.value) return;
    unawaited(FkmBridge.instance.setConnected(state == SessionState.online));
  }

  // #***! говорим нативу есть ли связь, от этого текст постоянного уведомления
  Future<void> _pushConnectionState() =>
      FkmBridge.instance.setConnected(_api?.state == SessionState.online);

  // #***! в постоянном уведомлении непрочитанные в чатах со звуком, не всё принятое
  void _scheduleUnread() {
    if (!enabled.value || _unreadTimer != null) return;
    _unreadTimer = Timer(_unreadThrottle, _syncUnread);
  }

  void _syncUnread() {
    _unreadTimer = null;
    if (!enabled.value) return;
    if (_sentUnread == null && !chats.chatsLoaded) return;
    final count = BadgeCount.live(
      enabled: true,
      includeMuted: false,
      countMessages: true,
    ).count;
    if (count == _sentUnread) return;
    _sentUnread = count;
    unawaited(FkmBridge.instance.setUnread(count));
  }

  // #***! входящий звонок, натив рисует полноэкранное
  /// Входящий звонок, когда приложение не на переднем плане.
  ///
  /// Отдаётся тому же нативному коду, что и FCM-пуш: CallStyle, полноэкранный
  /// интент, рингтон, приём и отклонение уже реализованы там.
  Future<void> showIncomingCall(Map<dynamic, dynamic> payload) async {
    if (!enabled.value) return;
    try {
      final data = await _buildCallNotification(payload);
      if (data != null) await FkmBridge.instance.showCall(data);
    } catch (e) {
      logger.w('FKM: не удалось показать звонок: $e');
    }
  }

  Future<Map<String, String>?> _buildCallNotification(
    Map<dynamic, dynamic> payload,
  ) async {
    final vcp = payload['vcp'];
    final conversationId = payload['conversationId'];
    final callerId = payload['callerId'];
    if (vcp is! String || conversationId is! String || callerId is! int) {
      return null;
    }

    final accountId = await TokenStorage.getActiveAccountId();
    if (accountId == null) return null;

    final rawConfig = await AppDatabase.getPrivacyConfig(accountId);
    if (rawConfig != null &&
        PrivacyConfig.fromJson(rawConfig).mCallPushNotification != 'ON') {
      return null;
    }

    final name = ContactCache.get(callerId) ?? _fallbackSender;

    return {
      'type': 'InboundCall',
      'vcp': vcp,
      'conversationId': conversationId,
      'callerId': '$callerId',
      'suid': '$callerId',
      'userName': name,
      'title': name,
      'c': '$accountId',
      'iv': payload['type'] == 'VIDEO' ? 'true' : 'false',
    };
  }

  // #***! роутер пушей, новое правка удаление
  Future<void> _onPush(Packet packet) async {
    if (!enabled.value) return;
    try {
      if (packet.opcode == Opcode.notifMsgDelete) {
        await _onDeletePush(packet);
      } else {
        await _onMessagePush(packet);
      }
    } catch (e) {
      logger.w('FKM: не удалось обновить уведомления: $e');
    }
  }

  // #***! новое сообщение в уведомление
  Future<void> _onMessagePush(Packet packet) async {
    final payload = packet.payload;
    if (payload is! Map) return;

    final chatId = payload['chatId'];
    if (chatId is! int) return;

    final msg = payload['message'];
    if (msg is! Map) return;

    if (payload['postId'] != null || msg['postId'] != null) return;

    final msgId = msg['id']?.toString();
    switch (msg['status']?.toString()) {
      case 'REMOVED':
        if (msgId != null) await _removeNotification(chatId, msgId);
        return;
      case 'EDITED':
        if (msgId != null) await _editNotification(chatId, msgId, msg);
        return;
    }

    final data = await _buildNotification(chatId, msg);
    if (data != null) await FkmBridge.instance.showMessage(data);
  }

  // #***! сообщение удалили, гасим уведомление
  Future<void> _onDeletePush(Packet packet) async {
    final payload = packet.payload;
    if (payload is! Map) return;

    final chat = payload['chat'];
    final chatId = (chat is Map && chat['id'] is int)
        ? chat['id'] as int
        : payload['chatId'];
    if (chatId is! int) return;

    final ids = payload['messageIds'];
    if (ids is! List) return;
    for (final raw in ids) {
      final id = raw?.toString();
      if (id == null || id.isEmpty) continue;
      await _removeNotification(chatId, id);
    }
  }

  /// Удалённое сообщение уезжает из шторки, а при включённом «показывать
  /// удалённые сообщения» остаётся в ней зачёркнутым.
  Future<void> _removeNotification(int chatId, String msgId) =>
      FkmBridge.instance.removeMessage({
        'mc': '$chatId',
        'msgid': msgId,
        'keep': KometSettings.viewDeleted.value ? 'true' : 'false',
      });

  // #***! отредактировали, правим показанное
  Future<void> _editNotification(
    int chatId,
    String msgId,
    Map<dynamic, dynamic> msg,
  ) async {
    final accountId = await TokenStorage.getActiveAccountId();
    if (accountId == null) return;

    final rawConfig = await AppDatabase.getPrivacyConfig(accountId);
    if (rawConfig != null && !PrivacyConfig.fromJson(rawConfig).pushDetails) {
      return;
    }

    final text = previewText(msg);
    if (text == _hiddenPreview) return;

    await FkmBridge.instance.editMessage({
      'mc': '$chatId',
      'msgid': msgId,
      'msg': text,
    });
  }

  // #***! сборка уведомления, заголовок текст аватарка
  Future<Map<String, String>?> _buildNotification(
    int chatId,
    Map<dynamic, dynamic> msg,
  ) async {
    final senderId = msg['sender'];
    if (senderId is! int) return null;

    final accountId = await TokenStorage.getActiveAccountId();
    if (accountId == null || senderId == accountId) return null;

    final rows = await AppDatabase.loadChat(accountId, chatId);
    final chat = rows.isEmpty ? null : CachedChat.fromDbRow(rows.first);
    if (chat != null && chat.isMuted) return null;

    final rawConfig = await AppDatabase.getPrivacyConfig(accountId);
    final config = rawConfig == null ? null : PrivacyConfig.fromJson(rawConfig);
    if (config != null && !_pushAllowed(config, chat, msg, accountId)) {
      return null;
    }
    final showPreview = config?.pushDetails ?? true;

    final senderName =
        ContactCache.get(senderId) ?? chat?.title ?? _fallbackSender;
    final chatTitle = (chat != null && chat.isGroupChat)
        ? (chat.title ?? senderName)
        : senderName;

    await E2eeService.instance.ensureLoaded(accountId);
    final text = showPreview && !E2eeService.instance.isOn(accountId, chatId)
        ? previewText(msg)
        : _hiddenPreview;
    final time = msg['time'];
    final msgId = msg['id'];

    return {
      'mc': '$chatId',
      'c': '$accountId',
      'suid': '$senderId',
      'userName': senderName,
      'title': chatTitle,
      'msg': text,
      'ctime': '${time is int ? time : DateTime.now().millisecondsSinceEpoch}',
      if (msgId != null) 'msgid': '$msgId',
    };
  }

  bool _pushAllowed(
    PrivacyConfig config,
    CachedChat? chat,
    Map<dynamic, dynamic> msg,
    int accountId,
  ) {
    if (chat == null || chat.type == 'DIALOG') {
      return config.dialogsPushNotification != PrivacyConfig.pushOff;
    }
    return switch (config.chatsPushNotification) {
      PrivacyConfig.pushOff => false,
      PrivacyConfig.pushReplies =>
        _repliesTo(msg, accountId) || messageMentionsUser(msg, accountId),
      _ => true,
    };
  }

  bool _repliesTo(Map<dynamic, dynamic> msg, int accountId) {
    final link = msg['link'];
    if (link is! Map || link['type']?.toString() != 'REPLY') return false;
    final replied = link['message'];
    return replied is Map && replied['sender'] == accountId;
  }

  // #***! текст превью, для вложений их описание
  @visibleForTesting
  static String previewText(Map<dynamic, dynamic> msg) {
    final text = messagePreviewText(msg)?.trim();
    return text == null || text.isEmpty ? _hiddenPreview : text;
  }

  void dispose() {
    _pushSub?.cancel();
    _stateSub?.cancel();
    _unreadTimer?.cancel();
    for (final source in BadgeCount.chatSources) {
      source.removeListener(_scheduleUnread);
    }
    _pushSub = null;
    _stateSub = null;
    _unreadTimer = null;
    _sentUnread = null;
    _started = false;
    _initializing = null;
  }
}
