import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;

import '../api.dart';
import '../../core/config/app_language.dart';
import '../../core/config/launch_flags.dart';
import '../../core/config/komet_settings.dart';
import '../../core/cache/chat_scroll_memory.dart';
import '../../core/protocol/chat_cache_fingerprint.dart';
import '../../core/protocol/opcode_map.dart';
import '../../core/protocol/packet.dart';
import '../../core/media/media_playback.dart';
import '../../core/crypto/e2ee_service.dart';
import '../../core/crypto/encrypted_photo_cache.dart';
import '../../core/crypto/decrypted_photo_store.dart';
import '../../core/crypto/chat_crypto_service.dart';
import '../../core/crypto/message_decryption_cache.dart';
import '../../core/storage/chat_tones_store.dart';
import '../../core/storage/search_history_store.dart';
import '../../core/storage/chat_encryption_store.dart';
import '../../core/storage/webapp_storage.dart';
import '../../core/storage/app_database.dart';
import '../../core/utils/parse.dart';
import '../../core/storage/profile_deletion_store.dart';
import '../../core/storage/spoofing_service.dart';
import '../../core/storage/token_storage.dart';
import '../../core/plugins/plugin_storage.dart';
import '../../core/share/native_share_account_channel.dart';
import '../../core/utils/device_locale.dart';
import '../../core/utils/logger.dart';
import '../../models/login_info.dart';
import '../../models/spoof_profile.dart';
import '../../core/webpush/max_web_socket.dart' show MaxWebDevice;
import 'banners.dart';
import 'chats.dart';
import 'complaints.dart';
import 'contacts.dart';
import 'folders.dart';
import 'messages.dart';
import 'phonebook_sync.dart';
import 'webapp.dart';

import 'account/account_models.dart';
import 'account/privacy_module.dart';
import 'account/profile_module.dart';
import 'account/sessions_module.dart';
import 'account/two_factor_module.dart';
import '../../core/config/server_limits.dart';
export 'account/account_models.dart';

// #***! номер к виду который ждёт сервер
String _normalizeAuthPhone(String phone) {
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  return '+$digits';
}

// #***! маскируем номер, в логе ему делать нечего
String _maskPhone(String phone) {
  if (phone.length <= 5) return '***';
  return '${phone.substring(0, 3)}***${phone.substring(phone.length - 2)}';
}

String _describeSecret(String? value) =>
    value == null || value.isEmpty ? 'нет' : 'есть (${value.length} симв.)';

// #***! аккаунт целиком, вход регистрация мультиаккаунт
class AccountModule {
  final Api _api;
  late final SessionsModule _sessions = SessionsModule(_api);
  late final PrivacyModule _privacy = PrivacyModule(_api);
  late final ProfileModule _profile = ProfileModule(_api);
  late final TwoFactorModule _twoFactor = TwoFactorModule(_api, _profile);
  late final BannersModule banners = BannersModule(_api);
  late final PhonebookSync phonebook = PhonebookSync(_api);
  final _loginStatusController = StreamController<LoginStatus>.broadcast();
  final _noticeController = StreamController<AccountNotice>.broadcast();
  bool _loggedIn = false;

  // #***! тяжёлое в подмодулях, тут только оркестрация
  AccountModule(this._api) {
    _api.stateStream.listen((state) {
      if (state != SessionState.online) _loggedIn = false;
    });
  }

  Stream<LoginStatus> get loginStatusStream => _loginStatusController.stream;

  Stream<AccountNotice> get noticeStream => _noticeController.stream;

  /// `true`, только когда сервер считает сессию ONLINE — после успешного
  /// login (opcode 19), а не просто после хэндшейка (opcode 6).
  bool get isLoggedIn => _loggedIn;

  // #***! дальше обёртки над подмодулями, единая точка для юишки
  Future<PrivacyConfig> getPrivacyConfig() => _privacy.getPrivacyConfig();

  Future<List<BlockedContact>> getBlockedContacts() =>
      _privacy.getBlockedContacts();

  Future<PrivacyConfig> updatePrivacyConfig(Map<String, dynamic> settings) =>
      _privacy.updatePrivacyConfig(settings);

  Future<PrivacyConfig> setSafeMode(bool value) => _privacy.setSafeMode(value);

  ValueListenable<String?> get doubleTapReaction => _privacy.doubleTapReaction;

  Future<void> restoreDoubleTapReaction() =>
      _privacy.restoreDoubleTapReaction();

  Future<PrivacyConfig> setDoubleTapReaction(String? emoji) =>
      _privacy.setDoubleTapReaction(emoji);

  Future<PrivacyConfig> setDialogsPushNotification(String mode) =>
      _privacy.setDialogsPushNotification(mode);

  Future<PrivacyConfig> setChatsPushNotification(String mode) =>
      _privacy.setChatsPushNotification(mode);

  Future<PrivacyConfig> setMessagePreview(bool value) =>
      _privacy.setMessagePreview(value);

  Future<PrivacyConfig> setCallNotifications(bool value) =>
      _privacy.setCallNotifications(value);

  Future<PrivacyConfig> setNewContacts(bool value) =>
      _privacy.setNewContacts(value);

  Future<void> registerPushToken(String pushToken) =>
      _privacy.registerPushToken(pushToken);

  Future<void> unregisterPushToken(String pushToken) =>
      _privacy.unregisterPushToken(pushToken);

  Future<ProfileData> updateProfile(
    String firstName,
    String? lastName, {
    String? description,
  }) => _profile.updateProfile(firstName, lastName, description: description);

  Future<ProfileData> updateProfileAvatar(
    String photoToken, {
    String avatarType = 'USER_AVATAR',
  }) => _profile.updateProfileAvatar(photoToken, avatarType: avatarType);

  Future<String> getAvatarUploadUrl() => _profile.getAvatarUploadUrl();

  Future<ProfileData> removeProfilePhoto(int photoId) =>
      _profile.removeProfilePhoto(photoId);

  Future<String> create2faTrack() => _twoFactor.create2faTrack();

  Future<void> set2faPassword(String trackId, String password) =>
      _twoFactor.set2faPassword(trackId, password);

  Future<void> set2faHint(String trackId, String hint) =>
      _twoFactor.set2faHint(trackId, hint);

  Future<int> verify2faEmail(String trackId, String email) =>
      _twoFactor.verify2faEmail(trackId, email);

  Future<String> verify2faCode(String trackId, String code) =>
      _twoFactor.verify2faCode(trackId, code);

  Future<ProfileData> confirm2fa({
    required String trackId,
    required String password,
    String? hint,
    bool withEmail = true,
  }) => _twoFactor.confirm2fa(
    trackId: trackId,
    password: password,
    hint: hint,
    withEmail: withEmail,
  );

  Future<String> enter2faPanel() => _twoFactor.enter2faPanel();

  Future<TwoFactorDetails> get2faDetails(String trackId) =>
      _twoFactor.get2faDetails(trackId);

  Future<TwoFactorDetails> get2faStatus() => _twoFactor.get2faStatus();

  Future<void> check2faPassword(String trackId, String password) =>
      _twoFactor.check2faPassword(trackId, password);

  Future<ProfileData> update2faPassword({
    required String trackId,
    required String newPassword,
    String? hint,
  }) => _twoFactor.update2faPassword(
    trackId: trackId,
    newPassword: newPassword,
    hint: hint,
  );

  Future<ProfileData> commit2faEmailChange(String trackId) =>
      _twoFactor.commit2faEmailChange(trackId);

  Future<ProfileData> remove2fa(String trackId) =>
      _twoFactor.remove2fa(trackId);

  // #***! запрос кода, первый и повторный отличаются типом
  Future<RequestCodeResult> requestCode(String phone, {String? language}) =>
      _requestCodeInternal(phone, AuthRequestType.startAuth, language);

  Future<RequestCodeResult> resendCode(String phone, {String? language}) =>
      _requestCodeInternal(phone, AuthRequestType.resend, language);

  // #***! проверка кода, дальше вход регистрация или 2FA
  Future<VerifyCodeResult> verifyCode(String code, String token) async {
    _ensureOnline();

    final payload = <dynamic, dynamic>{
      'token': token,
      'verifyCode': code,
      'authTokenType': AuthRequestType.checkCode.value,
    };

    logger.i('Отправка OTP-кода (opcode=${Opcode.auth})');

    final packet = await _api.sendRequest(Opcode.auth, payload, silent: true);

    return _acceptVerification(
      _requireMapPayload(packet, 'verifyCode'),
      'verifyCode',
    );
  }

  Future<CallOutCheck> checkCallOut(String trackId) async {
    _ensureOnline();

    final packet = await _api.sendRequest(Opcode.authCheckCall, {
      'trackId': trackId,
    });

    final check = CallOutCheck.fromPayload(
      _requireMapPayload(packet, 'checkCallOut').cast<dynamic, dynamic>(),
    );
    logger.d(
      '[${_api.debugTag}] checkCallOut: статус=${check.status?.name} '
      'номер для звонка=${check.callNumber != null}',
    );
    return check;
  }

  Future<VerifyCodeResult> loginByTrack(String trackId) async {
    _ensureOnline();

    logger.i('Вход после звонка (opcode=${Opcode.authByTrack})');

    final packet = await _api.sendRequest(Opcode.authByTrack, {
      'trackId': trackId,
    }, silent: true);

    return _acceptVerification(
      _requireMapPayload(packet, 'loginByTrack'),
      'loginByTrack',
    );
  }

  Future<VerifyCodeResult> _acceptVerification(Map data, String method) async {
    final result = VerifyCodeResult(payload: data.cast<dynamic, dynamic>());

    final loginToken = result.loginToken;
    final verifiedProfile = _profileFromVerifyPayload(result.payload);
    final accountId = result.accountId ?? verifiedProfile?.id;
    logger.d(
      '[${_api.debugTag}] $method: нужен пароль=${result.requiresPassword} '
      'регистрация=${result.isRegistration} '
      'login-токен ${_describeSecret(loginToken)} accountId=$accountId '
      'профиль в ответе=${verifiedProfile != null} '
      'ключи ответа=${data.keys.toList()}',
    );

    // #***! токен сохраняем сразу и переносим спуф профиль
    if (loginToken != null && accountId != null) {
      if (verifiedProfile != null) {
        await AppDatabase.saveProfile(verifiedProfile, isActive: true);
      }
      await TokenStorage.saveToken(loginToken, accountId);
      await TokenStorage.setActiveAccount(accountId);
      await SpoofingService.commitPendingSpoof(accountId);
      await _api.clearWebIdentity(accountId);
    }

    return result;
  }

  ProfileData? _profileFromVerifyPayload(Map<dynamic, dynamic> payload) {
    final profileMap = payload['profile'];
    if (profileMap is! Map) return null;
    return ProfileData.fromServerProfile(profileMap.cast<dynamic, dynamic>());
  }

  // #***! регистрация после кода
  Future<RegistrationResult> completeRegistration({
    required String token,
    required String firstName,
    String? lastName,
    int? photoId,
  }) async {
    _ensureOnline();

    final payload = <dynamic, dynamic>{
      'token': token,
      'tokenType': AuthRequestType.register.value,
      'firstName': firstName,
    };
    if (lastName != null && lastName.isNotEmpty) {
      payload['lastName'] = lastName;
    }
    if (photoId != null) {
      payload['photoId'] = photoId;
      payload['avatarType'] = 'PRESET_AVATAR';
    }

    logger.i('Завершение регистрации (opcode=${Opcode.authConfirm})');

    final packet = await _api.sendRequest(Opcode.authConfirm, payload);

    final data = _requireMapPayload(packet, 'completeRegistration');

    final profileMap = data['profile'];
    if (profileMap is! Map) {
      throw Exception('completeRegistration: отсутствует profile в ответе');
    }
    final contact = profileMap['contact'];
    if (contact is! Map) {
      throw Exception('completeRegistration: отсутствует profile.contact');
    }
    final accountId = contact['id'] as int?;
    if (accountId == null) {
      throw Exception('completeRegistration: отсутствует id аккаунта');
    }

    final loginToken = data['token'];
    if (loginToken is! String || loginToken.isEmpty) {
      throw Exception('completeRegistration: отсутствует token в ответе');
    }

    final profile = ProfileData.fromServerProfile(
      profileMap.cast<dynamic, dynamic>(),
    );
    await AppDatabase.saveProfile(profile, isActive: true);
    await TokenStorage.saveToken(loginToken, accountId);
    await TokenStorage.setActiveAccount(accountId);
    await SpoofingService.commitPendingSpoof(accountId);

    logger.i('Регистрация завершена, accountId=$accountId');
    return RegistrationResult(loginToken: loginToken, accountId: accountId);
  }

  // #***! основной вход, syncParams говорят серверу что у нас есть
  Future<LoginResult> login({
    int? accountId,
    String? token,
    LoginSyncParams? syncParams,
    String? accountPhone,
  }) async {
    _ensureOnline();

    int? resolvedAccountId =
        accountId ?? await TokenStorage.getActiveAccountId();

    String? authToken = token == null || token.isEmpty ? null : token;
    if (authToken == null) {
      if (resolvedAccountId == null) {
        throw StateError('login: нет активного аккаунта');
      }
      authToken = await TokenStorage.readToken(resolvedAccountId);
      if (authToken == null) {
        throw StateError('login: нет токена для аккаунта $resolvedAccountId');
      }
    }

    logger.d(
      '[${_api.debugTag}] login: accountId=$resolvedAccountId '
      'токен ${_describeSecret(authToken)} '
      'боевой сокет=${_api.isAuthenticatedHandshake} '
      'sync=${syncParams == null ? 'с нуля' : 'по маркерам'}',
    );
    // #***! сокет мог быть pre-login (прошлая версия): токен шлём только по
    // боевой версии, поэтому при необходимости переподнимаем соединение
    if (!_api.isAuthenticatedHandshake) {
      await _api.reconnectForLogin();
      _ensureOnline();
    }

    final requestPayload = buildLoginPayload(authToken, sync: syncParams);

    _loginStatusController.add(LoginStatus.loading);
    try {
      final packet = await _api.sendRequest(Opcode.login, requestPayload);

      final data = _requireMapPayload(packet, 'login');

      final dataMap = data.cast<dynamic, dynamic>();

      // #***! вошли по чужому токену, id узнаём из ответа
      if (resolvedAccountId == null) {
        resolvedAccountId = await resolveLoginAccountId(
          dataMap,
          phone: accountPhone,
          lookupByPhone: (phone) async =>
              (await ContactsModule.findByPhone(_api, phone, silent: true))?.id,
        );
        if (resolvedAccountId == null) {
          logger.e(
            'login: accountId не найден в ответе; '
            '${describeResponseShape(dataMap)}',
          );
          throw Exception('login: не удалось определить accountId из ответа');
        }
        logger.i('login: accountId=$resolvedAccountId определён из ответа');
        await TokenStorage.saveToken(authToken, resolvedAccountId);
        await TokenStorage.setActiveAccount(resolvedAccountId);
        await SpoofingService.commitPendingSpoof(resolvedAccountId);
      }

      final result = await _processLoginResponse(dataMap, resolvedAccountId);
      _loggedIn = true;
      _loginStatusController.add(LoginStatus.success);
      logger.d('[${_api.debugTag}] login: успех, accountId=$resolvedAccountId');
      return result;
    } catch (e, st) {
      logger.d('[${_api.debugTag}] login: ошибка $e\n$st');
      _loginStatusController.add(LoginStatus.error);
      rethrow;
    }
  }

  Future<void> refreshServerLanguage() async {
    if (_api.state == SessionState.disconnected) return;
    logger.i(
      'Язык сервера: ${AppLanguage.serverLanguageCode ?? 'по умолчанию'}, '
      'переподключаюсь',
    );
    final online = await _api.reconnectToEndpoint();
    if (!online || !_loggedIn) return;
    final accountId = await TokenStorage.getActiveAccountId();
    if (accountId == null) return;
    await FoldersModule.syncFromServer(_api, accountId);
  }

  Future<List<SessionInfo>> getSessions() => _sessions.getSessions();

  Future<void> terminateOtherSessions() => _sessions.terminateOtherSessions();

  Future<void> authorizeWebQrLogin(String qrLink) =>
      _sessions.authorizeWebQrLogin(qrLink);

  // #***! второй аккаунт, рвём сессию чистим кэши готовим спуф
  Future<void> beginAddAccount() async {
    final existing = await AppDatabase.loadAllProfiles();
    await SpoofingService.prepareNewAccountSpoof(
      existing.map((p) => p.id).toList(growable: false),
    );

    try {
      await _api.disconnect();
    } catch (_) {}

    await TokenStorage.clearActiveAccount();

    ChatCryptoService.instance.clearKeys();
    MessageDecryptionCache.instance.clear();
    EncryptedPhotoCache.instance.clear();
    ContactCache.clear();
    TranscriptionCache.clear();
    ComplaintsModule.clear();
    ContactsModule.clearBlockedCache();
    banners.clear();
    chats.resetForAccountSwitch();

    logger.i('Добавление аккаунта: сессия сброшена, активный аккаунт очищен');
  }

  // #***! вход по чужому токену из дев меню
  Future<LoginResult> loginWithToken(String token, {String? accountPhone}) async {
    if (token.isEmpty) {
      throw StateError('loginWithToken: пустой токен');
    }
    await TokenStorage.clearActiveAccount();
    try {
      await _api.disconnect();
    } catch (_) {}

    ChatCryptoService.instance.clearKeys();
    MessageDecryptionCache.instance.clear();
    EncryptedPhotoCache.instance.clear();
    ContactCache.clear();
    TranscriptionCache.clear();
    ComplaintsModule.clear();
    ContactsModule.clearBlockedCache();
    banners.clear();
    chats.resetForAccountSwitch();

    await _api.connect(authenticated: true);
    logger.d(
      '[${_api.debugTag}] loginWithToken: токен ${_describeSecret(token)} '
      'сессия=${_api.state.name}',
    );
    if (_api.state != SessionState.online) {
      throw StateError('loginWithToken: нет соединения с сервером');
    }

    logger.i('Вход по токену: сессия поднята со спуфом, выполняю login');
    return login(token: token, accountPhone: accountPhone);
  }

  Future<LoginResult> loginWithWebToken(
    String token,
    MaxWebDevice identity,
  ) async {
    if (token.isEmpty) {
      throw StateError('loginWithWebToken: пустой токен');
    }
    await TokenStorage.clearActiveAccount();
    try {
      await _api.disconnect();
    } catch (_) {}

    ChatCryptoService.instance.clearKeys();
    MessageDecryptionCache.instance.clear();
    EncryptedPhotoCache.instance.clear();
    ContactCache.clear();
    TranscriptionCache.clear();
    ComplaintsModule.clear();
    ContactsModule.clearBlockedCache();
    banners.clear();
    chats.resetForAccountSwitch();

    final previousPendingSpoof = await SpoofingService.loadProfile(
      SpoofingService.pendingScope,
    );
    await SpoofingService.saveProfile(
      SpoofingService.pendingScope,
      const SpoofProfile(enabled: false),
    );

    _api.beginWebLogin(identity);
    try {
      await _api.connect(authenticated: true);
      if (_api.state != SessionState.online) {
        throw StateError('loginWithWebToken: нет web-соединения');
      }
      logger.i('Вход по QR: web-сессия поднята, выполняю login');
      final result = await login(token: token);
      await _api.commitWebIdentity(result.profile.id);
      logger.i('QR-аккаунт ${result.profile.id} закреплён как web');
      return result;
    } catch (_) {
      await SpoofingService.restoreProfile(
        SpoofingService.pendingScope,
        previousPendingSpoof,
      );
      await _api.cancelWebLogin();
      rethrow;
    }
  }

  // #***! переключение аккаунта, реконнект с другим спуфом
  Future<ProfileData> switchAccount(int accountId) async {
    final profile = await AppDatabase.loadProfile(accountId);
    final token = await TokenStorage.tryReadToken(accountId);
    if (profile == null || token == null) {
      logger.w(
        'switchAccount: у аккаунта $accountId нет сохранённой сессии '
        '(профиль: ${profile != null}, токен: ${token != null})',
      );
      throw AccountSessionLostException(accountId);
    }
    MediaPlayback.instance.closeAudioFile();

    try {
      await _api.disconnect();
    } catch (_) {}

    await AppDatabase.setActiveAccount(accountId);
    await TokenStorage.setActiveAccount(accountId);
    await _privacy.restoreDoubleTapReaction();

    ChatCryptoService.instance.clearKeys();
    MessageDecryptionCache.instance.clear();
    EncryptedPhotoCache.instance.clear();
    ContactCache.clear();
    TranscriptionCache.clear();
    ComplaintsModule.clear();
    ContactsModule.clearBlockedCache();
    banners.clear();
    chats.resetForAccountSwitch();
    await ContactsModule.primeCacheFromDb(accountId);
    await ChatScrollMemory.prime(accountId);

    await _api.connect(authenticated: true);
    if (_api.state != SessionState.online) {
      logger.w(
        'switchAccount: $accountId переключён без связи, сессия поднимется '
        'при переподключении',
      );
    }

    logger.i('Активный аккаунт переключён на $accountId');
    return profile;
  }

  Future<List<ProfileData>> listAccounts() async {
    return AppDatabase.loadAllProfiles();
  }

  Future<bool> hasStoredSession(int accountId) async =>
      await TokenStorage.tryReadToken(accountId) != null;

  // #***! удаляем локально, база токен спуф и заявка
  Future<void> removeAccount(int accountId) async {
    await NativeShareAccountChannel.instance.remove(accountId);
    await PluginStorage.eraseAccount(accountId);
    ChatCryptoService.instance.clearKeys();
    MessageDecryptionCache.instance.clear();
    EncryptedPhotoCache.instance.clear();
    await DecryptedPhotoStore.clear();
    await ChatEncryptionStore.instance.eraseAccount(accountId);
    await WebAppStorage.eraseAccount(accountId);
    await E2eeService.instance.eraseAccount(accountId);
    await AppDatabase.deleteAccount(accountId);
    await TokenStorage.deleteAccount(accountId);
    await SpoofingService.clearAccountSpoof(accountId);
    await _api.clearWebIdentity(accountId);
    await ProfileDeletionStore.clear(accountId);
    await SearchHistoryStore.instance.clear(accountId);
    await ChatTonesStore.instance.eraseAccount(accountId);
    logger.i('Аккаунт $accountId удалён локально');
  }

  Future<DateTime?> profileDeletionScheduledAt() async {
    final accountId = await TokenStorage.getActiveAccountId();
    if (accountId == null) return null;
    return ProfileDeletionStore.scheduledAt(accountId);
  }

  // #***! заявка на удаление профиля, сервер вернёт дату
  Future<DateTime?> setProfileDeletion(bool delete) async {
    _ensureOnline();

    final packet = await _api.sendRequest(Opcode.profileDelete, {
      'delete': delete,
      'type': 0,
    });
    final data = _requireMapPayload(packet, 'setProfileDeletion');

    final raw = data['timestamp'];
    final millis = raw is int ? raw : 0;

    final accountId = await TokenStorage.getActiveAccountId();
    if (accountId != null) {
      await ProfileDeletionStore.save(accountId, millis);
    }

    logger.i(
      'Профиль: заявка на удаление '
      '${delete ? 'создана' : 'отменена'} (timestamp=$millis)',
    );

    if (millis <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(millis);
  }

  // #***! выход, сначала сервер потом чистка
  Future<void> logout() async {
    MediaPlayback.instance.closeAudioFile();
    final accountId = await TokenStorage.getActiveAccountId();
    if (accountId != null) {
      try {
        await _logoutOnServer(accountId);
      } on SessionExpiredException catch (e) {
        logger.w('logout: сервер отклонил сессию: ${e.message}');
      }
    }
    _loggedIn = false;
    phonebook.stop();
    try {
      await _api.disconnect();
    } catch (_) {}
    if (accountId != null) {
      await removeAccount(accountId);
      ChatScrollMemory.forgetAccount(accountId);
    }
    ChatCryptoService.instance.clearKeys();
    MessageDecryptionCache.instance.clear();
    EncryptedPhotoCache.instance.clear();
    ContactCache.clear();
    TranscriptionCache.clear();
    ComplaintsModule.clear();
    ContactsModule.clearBlockedCache();
    banners.clear();
    chats.resetForAccountSwitch();
  }

  Future<void> _logoutOnServer(int? accountId) async {
    await _ensureLogoutSession(accountId);
    await _api.sendRequestOrThrow(Opcode.logout, <dynamic, dynamic>{});
  }

  // #***! чтоб выйти нужна живая сессия, при чём логинимся заново
  Future<void> _ensureLogoutSession(int? accountId) async {
    if (_api.state == SessionState.disconnected) {
      await _api.connect(authenticated: true);
    }
    if (_api.state != SessionState.online) {
      await _api.stateStream
          .firstWhere((state) => state == SessionState.online)
          .timeout(const Duration(seconds: 20));
    }
    if (_loggedIn) return;
    if (accountId == null) return;
    final token = await TokenStorage.readToken(accountId);
    if (token == null || token.isEmpty) {
      throw StateError('logout: нет токена для серверного выхода');
    }
    await _api.sendRequestOrThrow(
      Opcode.login,
      buildLoginPayload(token, interactive: false),
    );
    _loggedIn = true;
  }

  // #***! второй шаг входа при 2FA
  Future<TwoFactorResult> checkPassword({
    required String password,
    required String trackId,
  }) async {
    _ensureOnline();

    final payload = <dynamic, dynamic>{
      'trackId': trackId,
      'password': password,
    };

    logger.i('Проверка 2FA-пароля');

    final packet = await _api.sendRequest(
      Opcode.authLoginCheckPassword,
      payload,
    );

    final data = _requireMapPayload(packet, 'checkPassword');
    logger.d(
      '[${_api.debugTag}] checkPassword: ключи ответа=${data.keys.toList()} '
      'ошибка=${data['error']}',
    );

    if (data['error'] != null) {
      throw const WrongPasswordException();
    }

    final tokenAttrs = data['tokenAttrs'];
    if (tokenAttrs is! Map) {
      throw Exception('checkPassword: отсутствует tokenAttrs в ответе');
    }

    final loginEntry = tokenAttrs['LOGIN'];
    if (loginEntry is! Map) {
      throw Exception('checkPassword: отсутствует tokenAttrs.LOGIN в ответе');
    }

    final loginToken = loginEntry['token'] as String?;
    if (loginToken == null || loginToken.isEmpty) {
      throw Exception('checkPassword: отсутствует токен в ответе');
    }

    final accountId = extractAccountId(data);
    if (accountId == null) {
      throw Exception('checkPassword: отсутствует accountId в ответе');
    }

    final profileMap = data['profile'];
    if (profileMap is Map) {
      final profile = ProfileData.fromServerProfile(
        profileMap.cast<dynamic, dynamic>(),
      );
      await AppDatabase.saveProfile(profile, isActive: true);
    }

    await TokenStorage.saveToken(loginToken, accountId);
    await TokenStorage.setActiveAccount(accountId);
    await SpoofingService.commitPendingSpoof(accountId);

    logger.i('2FA пройдена, получен login-токен');
    return TwoFactorResult(loginToken: loginToken, accountId: accountId);
  }

  // #***! тело login, токен невидимка и маркеры синхры
  Map<dynamic, dynamic> buildLoginPayload(
    String token, {
    LoginSyncParams? sync,
    bool? interactive,
  }) {
    final payload = <dynamic, dynamic>{
      'token': token,
      'interactive': interactive ?? !KometSettings.ghostMode.value,
      // #***! exp это экспериментальные фичи которые просим
      'exp': {
        'chatsCountGroups': Uint8List.fromList([0x0b, 0x32]),
      },
    };

    final callsSeed = _api.callsSeed;
    final deviceId = _api.deviceId;
    // #***! без отпечатка сборки сервер не отдаст кэш чатов
    if (callsSeed != null && deviceId != null) {
      payload['chatCacheFingerprint'] = ChatCacheFingerprint.compute(
        callsSeed,
        deviceId,
        arch: _api.architecture,
        preLogin: !_api.isAuthenticatedHandshake,
      );
    }

    if (sync != null) {
      payload['presenceSync'] = sync.presenceSync;
      payload['chatsSync'] = sync.chatsSync;
      payload['contactsSync'] = sync.contactsSync;
      payload['callsSync'] = sync.callsSync;
      payload['draftsSync'] = sync.draftsSync;
      payload['bannersSync'] = sync.bannersSync;
      payload['lastLogin'] = sync.lastLogin;
      if (sync.serverConfigSeen && sync.configHash != null) {
        payload['configHash'] = sync.configHash;
      }
      // #***! нет маркеров, просим всё с нуля
    } else {
      payload['presenceSync'] = -1;
      payload['chatsSync'] = -1;
    }

    return payload;
  }

  // #***! разбор login, профиль чаты контакты папки баннеры
  Future<LoginResult> _processLoginResponse(
    Map<dynamic, dynamic> data,
    int accountId,
  ) async {
    final serverTime =
        (data['time'] as int?) ?? DateTime.now().millisecondsSinceEpoch;

    final updatedToken = data['token'] as String?;
    if (updatedToken != null) {
      await TokenStorage.saveToken(updatedToken, accountId);
    }

    ProfileData profile;
    final profileMap = data['profile'];
    // #***! берсерк ломает профиль специально чтоб проверить восстановление
    if (!LaunchFlags.berserk &&
        profileMap is Map &&
        profileMap['contact'] is Map) {
      profile = ProfileData.fromServerProfile(
        profileMap.cast<dynamic, dynamic>(),
      );
    } else {
      profile = await _resurrectProfile(accountId);
    }
    await AppDatabase.saveProfile(profile, isActive: true);
    await AppDatabase.setActiveAccount(profile.id);

    await _saveSyncState(data, serverTime, profile.id);
    await ContactsModule.syncFromLoginPayload(data, profile.id);
    await chats.syncFromLoginPayload(data, profile.id, profile.id);
    // #***! остальные страницы чатов в фоне, вход не ждёт
    unawaited(chats.paginateChats(_api, profile.id, profile.id, data));

    // #***! каждый блок в try, упавший кусок не должен ронять вход
    try {
      await ContactsModule.syncFromServer(_api, profile.id);
    } catch (e) {
      logger.w('Контакты: $e');
    }
    phonebook.start(profile.id);

    final config = data['config'];
    if (config is Map) {
      await FoldersModule.applyFromLoginConfig(
        profile.id,
        config.cast<dynamic, dynamic>(),
      );
      await chats.applyFavorites(profile.id);
      final userConfig = config['user'];
      if (userConfig is Map) {
        await _privacy.storeLoginConfig(profile.id, userConfig);
      }
    }
    try {
      await FoldersModule.syncFromServer(_api, profile.id);
    } catch (e) {
      logger.w('Папки чатов: $e');
    }
    await chats.applyFavorites(profile.id);

    try {
      await banners.initFromLogin(profile.id, data);
    } catch (e) {
      logger.w('Баннеры: $e');
    }

    try {
      await _saveLoginInfo(data, profile.id);
    } catch (e) {
      logger.w('Info: $e');
    }

    return LoginResult(
      profile: profile,
      updatedToken: updatedToken,
      serverTime: serverTime,
      raw: data,
    );
  }

  // #***! профиля нет нигде, тянем через контакт иначе заглушка
  Future<ProfileData> _resurrectProfile(int accountId) async {
    if (LaunchFlags.berserk) {
      await AppDatabase.deleteAccount(accountId);
      logger.w(
        'login: [BERSERK] профиль удалён из БД, форсирую регенерацию (id=$accountId)',
      );
    } else {
      final cached = await AppDatabase.loadProfile(accountId);
      if (cached != null) return cached;
    }

    _noticeController.add(AccountNotice.resurrectingProfile);

    try {
      final fetched = await ContactsModule.fetchSelfProfile(_api, accountId);
      if (fetched != null) {
        logger.i(
          'login: профиль восстановлен через CONTACT_INFO (id=$accountId)',
        );
        return fetched;
      }
    } catch (e) {
      logger.w(
        'login: восстановление профиля через CONTACT_INFO не удалось: $e',
      );
    }

    logger.w('login: профиль недоступен, использую заглушку (id=$accountId)');
    return ProfileData.stub(accountId);
  }

  // #***! маркеры синхры, считаем что знаем всё до serverTime
  Future<void> _saveSyncState(
    Map<dynamic, dynamic> data,
    int serverTime,
    int accountId,
  ) async {
    final ts = serverTime.toString();

    Future<void> set(String key, String value) =>
        AppDatabase.setSyncValue(accountId, key, value);

    await set(SyncKey.serverTime, ts);
    await set(SyncKey.lastLogin, ts);
    await set(SyncKey.chatsSync, ts);
    await set(SyncKey.contactsSync, ts);
    await set(SyncKey.callsSync, ts);
    await set(SyncKey.draftsSync, ts);
    await set(SyncKey.bannersSync, ts);
    await set(SyncKey.presenceSync, '-1');

    final config = data['config'];
    if (config is Map) {
      final hash = config['hash'] as String?;
      if (hash != null) await set(SyncKey.configHash, hash);
    }
  }

  // #***! сводка login для отладочного экрана
  Future<void> _saveLoginInfo(Map<dynamic, dynamic> data, int accountId) async {
    final config = data['config'] as Map?;
    final serverConfig = config?['server'] as Map?;
    if (serverConfig != null) {
      await AppDatabase.setSyncValue(
        accountId,
        SyncKey.serverConfigSeen,
        LoginSyncParams.serverConfigRevision,
      );
      await AppDatabase.setSyncValue(
        accountId,
        SyncKey.profileInviteLink,
        serverConfig['invite-link']?.toString().trim() ?? '',
      );
      await AppDatabase.setWelcomeStickerIds(
        accountId,
        parseIntList(serverConfig['welcome-sticker-ids']),
      );
      await AppDatabase.setSyncValue(
        accountId,
        SyncKey.channelsFolderSuggested,
        serverConfig['channels-suggests-folder'] == true ? '1' : '0',
      );
      await AppDatabase.setSyncValue(
        accountId,
        SyncKey.folderFiltersEnabled,
        serverConfig['enable-filters-for-folders'] == true ? '1' : '0',
      );
      await AppDatabase.setSyncValue(
        accountId,
        SyncKey.viewsCountEnabled,
        serverConfig['views-count-enabled'] == true ? '1' : '0',
      );
      await _persistEntryBannerApps(accountId, serverConfig);
      await ServerLimits.save(accountId, serverConfig);
      final moneyBotId = parseIntOrNull(
        serverConfig[MoneyTransferApp.configKey],
      );
      if (moneyBotId != null) {
        await AppDatabase.setSyncValue(
          accountId,
          MoneyTransferApp.syncKey,
          '$moneyBotId',
        );
      }
    }
    await ServerLimits.load(accountId);
    final info = LoginInfo.fromPayload(data);

    await AppDatabase.saveLoginInfo(accountId, jsonEncode(info));
  }

  Future<void> _persistEntryBannerApps(int accountId, Map serverConfig) async {
    final resolved = EntryBannerApps.appIdsFrom(serverConfig);
    for (final entry in resolved.entries) {
      await AppDatabase.setSyncValue(
        accountId,
        entry.key,
        entry.value.toString(),
      );
    }
  }

  // #***! общий запрос кода
  Future<RequestCodeResult> _requestCodeInternal(
    String phone,
    AuthRequestType type,
    String? language,
  ) async {
    _ensureOnline();

    final normalizedPhone = _normalizeAuthPhone(phone);

    final payload = <dynamic, dynamic>{
      'phone': normalizedPhone,
      'type': type.value,
      'language':
          language ?? AppLanguage.serverLanguageCode ?? defaultLanguageCode,
    };

    final callsSeed = _api.callsSeed;
    final deviceId = _api.deviceId;
    if (callsSeed != null && deviceId != null) {
      payload['mode'] = ChatCacheFingerprint.compute(
        callsSeed,
        deviceId,
        arch: _api.architecture,
        preLogin: !_api.isAuthenticatedHandshake,
      );
    }

    logger.i(
      'Запрос OTP-кода: phone=${_maskPhone(normalizedPhone)} type=${type.value}',
    );
    logger.d(
      '[${_api.debugTag}] requestCode: mode-отпечаток='
      '${payload.containsKey('mode')} callsSeed=${callsSeed != null} '
      'deviceId=${deviceId != null} язык=$language',
    );

    final packet = await _api.sendRequest(Opcode.authRequest, payload);

    final data = _requireMapPayload(packet, 'requestCode');

    final token = data['token'];
    if (token is! String || token.isEmpty) {
      throw Exception('requestCode: отсутствует token в ответе сервера');
    }

    final rawCallOut = data['callOutParams'];
    final callOut = CallOutParams.tryParse(rawCallOut);
    if (rawCallOut != null && callOut == null) {
      logger.w('requestCode: callOutParams без trackId/ttl/pollingInterval');
    }

    logger.i(
      callOut == null
          ? 'OTP-код запрошен, получен временный токен'
          : 'Сервер ждёт звонка с номера, опрос раз в '
                '${callOut.pollingInterval.inMilliseconds} мс',
    );
    logger.d(
      '[${_api.debugTag}] requestCode: ключи ответа=${data.keys.toList()}',
    );
    return RequestCodeResult(token: token, callOut: callOut);
  }

  // #***! дальше три помощника
  void _ensureOnline() {
    if (_api.state != SessionState.online) {
      throw StateError(
        'AccountModule: сессия не онлайн (текущее состояние: ${_api.state.name})',
      );
    }
  }

  Map _requireMapPayload(Packet packet, String method) {
    _checkPacketError(packet, method);
    final data = packet.payload;
    if (data is! Map) {
      throw Exception('$method: неожиданный тип payload: ${data.runtimeType}');
    }
    return data;
  }

  void _checkPacketError(Packet packet, String method) {
    throwIfPacketError(packet);
  }
}
