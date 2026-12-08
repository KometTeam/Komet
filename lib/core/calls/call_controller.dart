import 'dart:async';

import '../../backend/api.dart';
import '../../backend/modules/calls.dart';
import '../protocol/opcode_map.dart';
import '../push/fkm_controller.dart';
import '../storage/chat_tones_store.dart';
import '../storage/token_storage.dart';
import '../protocol/packet.dart';
import '../utils/logger.dart';
import '../utils/parse.dart';
import 'call_bridge.dart';
import 'call_link.dart';
import 'call_permissions.dart';
import 'call_session.dart';
import 'conversation_params.dart';
import 'ws2_signaling.dart';

// #***! входящий из пуша или с нативного экрана
class IncomingCall {
  final String conversationId;

  final int callerId;
  final bool isVideo;
  final ConversationParams params;

  final String? country;
  final bool? isContact;
  final String? callerName;

  final bool autoAccept;

  const IncomingCall({
    required this.conversationId,
    required this.callerId,
    required this.isVideo,
    required this.params,
    this.country,
    this.isContact,
    this.callerName,
    this.autoAccept = false,
  });
}

// #***! управление звонками поверх сессии
class CallController {
  CallController._();
  static final CallController instance = CallController._();

  Api? _api;
  CallsModule? _calls;
  StreamSubscription<Packet>? _pushSub;

  // #***! три стрима наружу
  final _incoming = StreamController<IncomingCall>.broadcast();
  final _ended = StreamController<void>.broadcast();
  final _canceled = StreamController<void>.broadcast();

  // #***! приложение в фоне, звонок показывает натив а не мы
  bool appResumed = false;

  Stream<IncomingCall> get incomingCalls => _incoming.stream;

  Stream<void> get callEnded => _ended.stream;

  Stream<void> get incomingCanceled => _canceled.stream;

  CallSession? _active;
  StreamSubscription<CallSessionState>? _activeSub;
  CallSession? get activeSession => _active;

  String? _activeJoinLink;
  String? get activeJoinLink => _active == null ? null : _activeJoinLink;

  Future<String?> ensureJoinLink() async {
    final session = _active;
    if (session == null) return null;
    final known = _activeJoinLink;
    if (known != null) return known;
    final conversationId = session.info.conversationId;
    if (conversationId == null) return null;
    final raw = await _calls!.createJoinLink(conversationId);
    final token = raw == null ? null : CallLink.normalizeToken(raw);
    if (token != null && identical(_active, session)) _activeJoinLink = token;
    return token;
  }

  IncomingCall? _pending;
  IncomingCall? get pendingIncoming => _pending;

  bool _starting = false;

  // #***! занято, второй звонок не берём
  bool get isBusy => _active != null || _starting;

  // #***! подписка на пуши звонков
  void init(Api api) {
    if (_api != null) return;
    _api = api;
    _calls = CallsModule(api);
    _pushSub = api.pushStream.listen(_onPush);
  }

  // #***! разбор пуша входящего
  void _onPush(Packet packet) {
    if (packet.opcode != Opcode.notifCallStart) return;
    final payload = packet.payload;
    if (payload is! Map) return;

    final vcp = payload['vcp'];
    final conversationId = payload['conversationId']?.toString();
    final callerId = parseIntOrNull(payload['callerId']);
    if (vcp is! String || conversationId == null || callerId == null) {
      logger.w(
        '[call] incoming push skipped: '
        '${payload.map((k, v) => MapEntry(k, v.runtimeType))}',
      );
      return;
    }
    logger.i(
      '[call] incoming push conversation=$conversationId caller=$callerId '
      'resumed=$appResumed',
    );

    // Приложение свёрнуто — звонок показывает FKM отдельным уведомлением,
    // приём оттуда вернётся через injectFromNative.
    if (!appResumed && FkmController.instance.isSupported) {
      unawaited(FkmController.instance.showIncomingCall(payload));
      return;
    }

    final params = ConversationParams.decode(vcp);
    if (params == null) {
      logger.w('[call] incoming push: vcp не разобран');
      return;
    }

    _emitIncoming(
      IncomingCall(
        conversationId: conversationId,
        callerId: callerId,
        isVideo: payload['type'] == 'VIDEO' || params.isVideo,
        params: params,
        country: payload['country'] as String?,
        isContact: payload['isContact'] as bool?,
      ),
    );
  }

  // #***! звонок с натива, autoAccept значит там уже нажали принять
  void injectFromNative(Map<dynamic, dynamic> data, {bool autoAccept = false}) {
    final vcp = data['vcp']?.toString();
    if (vcp == null || vcp.isEmpty) return;

    final params = ConversationParams.decode(vcp);
    if (params == null) return;

    final conversationId = (data['conversationId'] ?? data['vcId'])?.toString();
    if (conversationId == null || conversationId.isEmpty) return;

    final callerId = parseIntOrNull(data['callerId'] ?? data['suid']);
    if (callerId == null) return;

    final type = (data['type'] ?? data['callType'])?.toString();
    final iv = data['iv'];
    final isVideo =
        params.isVideo || type == 'VIDEO' || iv == true || iv == 'true';

    _emitIncoming(
      IncomingCall(
        conversationId: conversationId,
        callerId: callerId,
        isVideo: isVideo,
        params: params,
        country: data['country']?.toString(),
        isContact: data['isContact'] is bool ? data['isContact'] as bool : null,
        callerName: data['userName']?.toString(),
        autoAccept: autoAccept,
      ),
    );
  }

  // #***! входящий наружу, юишка решит что показать
  void _emitIncoming(IncomingCall incoming) {
    if (isBusy) return;
    if (_pending?.conversationId == incoming.conversationId) return;
    _pending = incoming;
    _incoming.add(incoming);
    if (!incoming.autoAccept) unawaited(_ring(incoming));
  }

  Future<void> _ring(IncomingCall incoming) async {
    final accountId = TokenStorage.knownActiveAccountId;
    String? tone;
    if (accountId != null && accountId != 0) {
      await ChatTonesStore.instance.load();
      tone = ChatTonesStore.instance.callToneFrom(accountId, incoming.callerId);
    }
    if (!identical(_pending, incoming)) return;
    await CallBridge.instance.ringIncoming(
      conversationId: incoming.conversationId,
      tone: tone,
    );
  }

  void abandonIncoming(IncomingCall call) {
    if (!identical(_pending, call)) return;
    _pending = null;
    unawaited(
      CallBridge.instance.cancelIncoming(conversationId: call.conversationId),
    );
  }

  void dismissIncoming() {
    final pending = _pending;
    if (pending == null) return;
    _pending = null;
    CallBridge.instance.cancelIncoming(
      conversationId: pending.conversationId,
    );
    _canceled.add(null);
  }

  // #***! исходящий звонок
  Future<CallSession> startOutgoing(int calleeId, {bool isVideo = false}) =>
      _startExclusive(() async {
        await CallPermissions.requireMicrophone();
        final out = await _calls!.initiateCall(calleeId, isVideo: isVideo);
        final config = Ws2Config.fromEndpoint(
          out.endpoint,
          userId: out.callsUserId,
          device: _api?.callsDevice,
          osVersion: _api?.callsOsVersion,
        );
        final session = CallSession(ws2Config: config, role: CallRole.caller);
        return _launch(session, session.start);
      });

  // #***! конференция со ссылкой
  Future<CreatedCall> createConference() async {
    if (isBusy) throw StateError('уже идёт звонок');
    return _calls!.createConference();
  }

  Future<CallLinkPreview?> previewCallLink(String url) =>
      _calls!.resolveCallLink(url);

  // #***! вход по ссылке
  Future<CallSession> joinByLink(String token, {bool isVideo = false}) =>
      _startExclusive(() async {
        await CallPermissions.requireMicrophone();
        final params = await _calls!.joinByLink(token, isVideo: isVideo);
        final config = Ws2Config.fromEndpoint(
          params.endpoint,
          userId: params.callsUserId,
          device: _api?.callsDevice,
          osVersion: _api?.callsOsVersion,
        );
        final session = CallSession(
          ws2Config: config,
          role: CallRole.joiner,
          isGroup: true,
        );
        _activeJoinLink = token;
        return _launch(session, session.start);
      });

  Future<CallSession> _startExclusive(
    Future<CallSession> Function() start,
  ) async {
    if (isBusy) throw StateError('уже идёт звонок');
    _starting = true;
    try {
      return await start();
    } finally {
      _starting = false;
    }
  }

  // #***! принятие входящего
  Future<CallSession> acceptIncoming(IncomingCall call) async {
    await CallPermissions.requireMicrophone();
    _pending = null;
    unawaited(
      CallBridge.instance.cancelIncoming(conversationId: call.conversationId),
    );
    final config = Ws2Config.fromVcp(
      call.params,
      conversationId: call.conversationId,
      device: _api?.callsDevice,
      osVersion: _api?.callsOsVersion,
    );
    final session = CallSession(
      ws2Config: config,
      params: call.params,
      role: CallRole.callee,
    );
    return _launch(session, () async {
      await session.start();
      await session.accept();
    }, caller: call.callerName);
  }

  // #***! отклонение
  Future<void> rejectIncoming(IncomingCall call) async {
    _pending = null;
    CallBridge.instance.notifyEnded(conversationId: call.conversationId);
    final config = Ws2Config.fromVcp(
      call.params,
      conversationId: call.conversationId,
      device: _api?.callsDevice,
      osVersion: _api?.callsOsVersion,
    );
    final signaling = Ws2Signaling(config);
    try {
      await signaling.connect();
      await signaling.hangup(reason: 'REJECTED');
    } catch (_) {
    } finally {
      await signaling.close();
    }
  }

  Future<void> endActive() => _active?.hangup() ?? Future.value();

  // #***! сигналим собеседнику про микрофон
  Future<bool> sendMicSignal(bool enabled) async {
    final session = _active;
    if (session == null) return false;
    await session.sendAudioEnabledSignal(enabled);
    return true;
  }

  // #***! общий запуск сессии
  Future<CallSession> _launch(
    CallSession session,
    Future<void> Function() open, {
    String? caller,
  }) async {
    _bind(session);
    try {
      await open();
    } catch (_) {
      await _release(session);
      try {
        await session.hangup();
      } catch (_) {}
      rethrow;
    }
    CallBridge.instance.notifyAccepted(
      caller: caller,
      conversationId: session.info.conversationId,
    );
    return session;
  }

  // #***! следим за состоянием, конец сессии освобождает контроллер
  void _bind(CallSession session) {
    unawaited(_activeSub?.cancel());
    _active = session;
    _activeSub = session.stateStream.listen((state) {
      if (state != CallSessionState.ended) return;
      unawaited(_release(session));
    });
  }

  Future<void> _release(CallSession session) async {
    if (!identical(_active, session)) return;
    _active = null;
    _activeJoinLink = null;
    await _activeSub?.cancel();
    _activeSub = null;
    CallBridge.instance.notifyEnded(
      conversationId: session.info.conversationId,
    );
    _ended.add(null);
  }

  void dispose() {
    _activeSub?.cancel();
    _pushSub?.cancel();
    _incoming.close();
    _ended.close();
    _canceled.close();
  }
}
