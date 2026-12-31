import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:kolibri/kolibri.dart' show initKolibri;
import 'package:shared_preferences/shared_preferences.dart';

import '../../backend/api.dart';
import '../../backend/modules/account.dart';
import '../../backend/modules/messages.dart';
import '../calls/conversation_params.dart';
import '../calls/ws2_signaling.dart';
import '../config/komet_settings.dart';
import '../protocol/opcode_map.dart';
import '../storage/app_instance.dart';
import '../storage/app_database.dart';
import '../storage/token_storage.dart';
import '../transport/network_core.dart';
import '../utils/logger.dart';
import 'notification_bridge.dart';

const _channelId = 'komet_messages';
const _channelName = 'Сообщения';
const _prefsTokenKey = 'fcm_push_token';

// #***! фоновые обработчики, отдельный изолят без доступа к состоянию приложения
// #***! нажали кнопку в уведомлении, ответить или отклонить
@pragma('vm:entry-point')
void _onNotificationResponse(NotificationResponse response) {
  if (response.actionId == 'call_decline') {
    final payload = response.payload;
    if (payload != null) unawaited(_handleCallDecline(payload));
    return;
  }
  if (response.actionId == 'read') {
    final payload = response.payload;
    if (payload != null) unawaited(_handleMarkRead(payload));
    return;
  }
  if (response.actionId != 'reply') return;
  final text = response.input?.trim();
  final payload = response.payload;
  if (text == null || text.isEmpty || payload == null) return;
  unawaited(_handleReply(payload, text));
}

Future<void>? _isolateReady;

// #***! фоновый изолят живёт между нажатиями, готовим его один раз
Future<void> _prepareIsolate() => _isolateReady ??= _initIsolate();

Future<void> _initIsolate() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initKolibri();
  if (AppInstance.isNamed) {
    try {
      SharedPreferences.setPrefix('flutter.${AppInstance.id}.');
    } catch (_) {}
  }
  await NetworkCore.configure();
}

// #***! своя сессия аккаунта ради одного запроса, после него отключаемся
Future<bool> _withSession(
  int account,
  Future<bool> Function(Api api) action,
) async {
  final token = await TokenStorage.readToken(account);
  if (token == null || token.isEmpty) return false;
  final api = Api()..spoofScope = '$account';
  try {
    await api.connect(authenticated: true);
    if (api.state != SessionState.online) {
      await api.stateStream
          .firstWhere((s) => s == SessionState.online)
          .timeout(const Duration(seconds: 20));
    }
    final login = await api.sendRequest(
      Opcode.login,
      AccountModule(api).buildLoginPayload(token, interactive: false),
    );
    if (!login.isOk) return false;
    return await action(api);
  } catch (_) {
    return false;
  } finally {
    await api.disconnect();
  }
}

// #***! прочитано из шторки, натив её уже погасил, осталось сказать серверу
Future<void> _handleMarkRead(String payloadJson) async {
  int account;
  int chatId;
  int messageId;
  int mark;
  try {
    final decoded = jsonDecode(payloadJson);
    if (decoded is! Map) return;
    account = (decoded['c'] as num?)?.toInt() ?? 0;
    chatId = (decoded['chat'] as num?)?.toInt() ?? 0;
    messageId = (decoded['mid'] as num?)?.toInt() ?? 0;
    mark = (decoded['mark'] as num?)?.toInt() ?? 0;
  } catch (_) {
    return;
  }
  if (account <= 0 || chatId == 0 || messageId == 0) return;

  await _prepareIsolate();
  if (await KometSettings.readReceiptsStayLocalFromPrefs(account, chatId)) {
    return;
  }
  await KometSettings.load();

  await _withSession(account, (api) async {
    if (await KometSettings.readReceiptsStayLocalFromPrefs(account, chatId)) {
      return false;
    }
    await KometSettings.load();
    if (KometSettings.readReceiptsStayLocalFor(
      account,
      chatId,
      authenticatedSessionAccountId: account,
    )) {
      return false;
    }
    final response = await api.sendRequest(
      Opcode.chatMark,
      {
        'type': 'READ_MESSAGE',
        'chatId': chatId,
        'messageId': messageId,
        'mark': mark,
      },
      beforeSend: () {
        if (KometSettings.readReceiptsStayLocalFor(
          account,
          chatId,
          authenticatedSessionAccountId: account,
        )) {
          throw StateError('Read receipt policy changed');
        }
      },
    );
    return response.isOk;
  });
}

// #***! отклонить звонок из уведомления, поднимаем сигналку ради одного сообщения
Future<void> _handleCallDecline(String payloadJson) async {
  String vcp;
  String conversationId;
  try {
    final decoded = jsonDecode(payloadJson);
    if (decoded is! Map) return;
    vcp = decoded['vcp']?.toString() ?? '';
    conversationId = decoded['conversationId']?.toString() ?? '';
  } catch (_) {
    return;
  }
  if (vcp.isEmpty || conversationId.isEmpty) return;

  // Фоновый изолят: инициализируем ядро перед vcp-декодом/сигналингом.
  await initKolibri();
  await NetworkCore.configure();

  final params = ConversationParams.decode(vcp);
  if (params == null) return;

  final config = Ws2Config.fromVcp(params, conversationId: conversationId);
  final signaling = Ws2Signaling(config);
  try {
    await signaling.connect();
    await signaling.hangup(reason: 'REJECTED');
  } catch (_) {
  } finally {
    await signaling.close();
  }
}

// #***! быстрый ответ, поднимаем сессию шлём и обновляем уведомление
Future<void> _handleReply(String payloadJson, String text) async {
  int account;
  int chatId;
  int? replyTo;
  try {
    final decoded = jsonDecode(payloadJson);
    if (decoded is! Map) return;
    account = (decoded['c'] as num?)?.toInt() ?? 0;
    chatId = (decoded['chat'] as num?)?.toInt() ?? 0;
    replyTo = (decoded['mid'] as num?)?.toInt();
  } catch (_) {
    return;
  }
  if (account == 0 || chatId == 0) return;

  await _prepareIsolate();

  final plugin = FlutterLocalNotificationsPlugin();
  final notifId = chatId & 0x7fffffff;
  final sent = await _withSession(account, (api) async {
    final session = await AppDatabase.loadE2eeSession(account, chatId);
    if (session != null) return false;
    await MessagesModule(
      api,
    ).sendMessage(account, chatId, text, replyToMessageId: replyTo);
    return true;
  });

  if (sent) {
    await plugin.cancel(id: notifId);
  } else {
    await plugin.show(
      id: notifId,
      title: 'Komet',
      body: 'Не удалось отправить ответ',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
    );
  }
}

bool _localActionsReady = false;

// #***! каналы и обработчики уведомлений при старте
/// Инициализация локальных уведомлений и их action-коллбэков.
///
/// Нужна и FCM, и FKM: без неё кнопка «Ответить» в уведомлении не доезжает
/// до фонового изолята.
Future<void> initLocalNotificationActions() async {
  if (_localActionsReady) return;
  _localActionsReady = true;
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('ic_notification'),
    ),
    onDidReceiveNotificationResponse: _onNotificationResponse,
    onDidReceiveBackgroundNotificationResponse: _onNotificationResponse,
  );
  await plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()
      ?.createNotificationChannel(
        const AndroidNotificationChannel(
          _channelId,
          _channelName,
          importance: Importance.high,
        ),
      );
}

// #***! фаербейз пуши, только флейвор oneme
class PushService {
  PushService._();
  static final PushService instance = PushService._();

  static Future<void> clearChatNotification(int chatId) =>
      NotificationBridge.instance.cancelChat(chatId);

  Api? _api;
  AccountModule? _account;
  String? _token;
  bool _initialized = false;

  // #***! подписка на токен и входящие пуши
  Future<void> init({required Api api, required AccountModule account}) async {
    if (_initialized) return;
    _api = api;
    _account = account;

    try {
      await Firebase.initializeApp();
    } catch (e) {
      logger.w('Push: Firebase init не удался: $e');
      return;
    }

    _initialized = true;

    await initLocalNotificationActions();

    final messaging = FirebaseMessaging.instance;
    await messaging.requestPermission();

    messaging.onTokenRefresh.listen((t) async {
      _token = t;
      await _persistToken(t);
      await _registerWithServer();
    });

    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString(_prefsTokenKey);
    try {
      _token = await messaging.getToken() ?? _token;
      if (_token != null) await _persistToken(_token!);
      logger.i('Push: FCM-токен получен (${_token?.length ?? 0} симв.)');
    } catch (e) {
      logger.w('Push: getToken не удался: $e');
    }
  }

  // #***! токен регистрируем после логина, до него сервер не примет
  Future<void> onLoginSuccess() async {
    if (!_initialized) return;
    if (_token == null) {
      try {
        _token = await FirebaseMessaging.instance.getToken();
        if (_token != null) await _persistToken(_token!);
      } catch (_) {}
    }
    await _registerWithServer();
  }

  // #***! при выходе токен отзываем
  Future<void> unregister() async {
    if (!_initialized || _token == null) return;
    final account = _account;
    if (account != null) {
      try {
        await account.unregisterPushToken(_token!);
      } catch (e) {
        logger.w('Push: unregister не удался: $e');
      }
    }
    try {
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
    _token = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsTokenKey);
  }

  Future<void> _registerWithServer() async {
    final account = _account;
    final api = _api;
    if (account == null || api == null) return;
    if (api.state != SessionState.online) return;
    final token = _token;
    if (token == null || token.isEmpty) return;

    try {
      await account.registerPushToken(token);
      logger.i('Push: токен зарегистрирован на сервере MAX');
    } on WrongDeviceTokenException {
      logger.w('Push: WRONG_DEVICE_TOKEN, переполучаю токен');
      try {
        await FirebaseMessaging.instance.deleteToken();
        final fresh = await FirebaseMessaging.instance.getToken();
        if (fresh != null && fresh.isNotEmpty) {
          _token = fresh;
          await _persistToken(fresh);
          await account.registerPushToken(fresh);
          logger.i('Push: токен перерегистрирован');
        }
      } catch (e) {
        logger.w('Push: повторная регистрация не удалась: $e');
      }
    } catch (e) {
      logger.w('Push: регистрация токена не удалась: $e');
    }
  }

  Future<void> _persistToken(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsTokenKey, token);
  }
}
