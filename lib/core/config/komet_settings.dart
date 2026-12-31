import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/token_storage.dart';
import 'build_profile.dart';

// #***! фирменные настройки комета которых нет в оригинале
class KometSettings {
  static const _kViewDeleted = 'komet_view_deleted';
  static const _kViewRedacted = 'komet_view_redacted';
  static const _kFullTimestamp = 'komet_full_timestamp';
  static const _kShowForward = 'komet_show_forward';
  static const _kShowTypingTime = 'komet_show_typing_time';
  static const _kGhostMode = 'komet_ghost_mode';
  static const _kAntiRead = 'komet_anti_read';
  static const _kAntiReadExceptionPrefix = 'komet_anti_read_exception_';
  static const _kAntiStoryView = 'komet_anti_story_view';
  static const _kSelfOnlineCheck = 'komet_self_online_check';
  static const _kHideAllChatsFolder = 'komet_hide_all_chats_folder';
  static const _kShowHiddenChats = 'komet_show_hidden_chats';
  static const _kArchiveOnPull = 'komet_archive_on_pull';
  static const _kAutoDownloadPhoto = 'komet_auto_download_photo';
  static const _kAutoDownloadVideo = 'komet_auto_download_video';
  static const _kAutoDownloadVoice = 'komet_auto_download_voice';
  static const _kAutoDownloadVideoNote = 'komet_auto_download_video_note';
  static const _kAutoplayVideo = 'komet_autoplay_video';
  static const _kAutoplayGif = 'komet_autoplay_gif';
  static const _kAutoplayAnimoji = 'komet_autoplay_animoji';
  static const _kAutoplayVideoNote = 'komet_autoplay_video_note';
  static const _kRecordDebugLogs = 'komet_record_debug_logs';
  static const _kDebugSnow = 'komet_debug_snow';
  static const _kHideChannelRecommendations =
      'komet_hide_channel_recommendations';
  static const _kRecommendationsHiddenIn = 'komet_recommendations_hidden_in';
  static const _kCallExtras = 'komet_call_extras';

  // #***! каждая настройка это ValueNotifier, юишка подписана напрямую
  static final ValueNotifier<bool> viewDeleted = ValueNotifier(false);
  static final ValueNotifier<bool> viewRedacted = ValueNotifier(false);
  static final ValueNotifier<bool> fullTimestamp = ValueNotifier(false);
  static final ValueNotifier<bool> showForward = ValueNotifier(false);
  static final ValueNotifier<bool> showTypingTime = ValueNotifier(false);
  static final ValueNotifier<bool> ghostMode = ValueNotifier(false);
  static final ValueNotifier<bool> antiRead = ValueNotifier(false);
  static bool get readReceiptsStayLocal => antiRead.value;
  static bool get readsHeldLocally => ghostMode.value || antiRead.value;
  static final _antiReadExceptions = ValueNotifier<Set<String>>(const {});
  static final _antiReadExceptionWrites = <String, Future<bool>>{};
  static final _revokedAntiReadExceptions = <String>{};
  static final _revokedAntiReadAccounts = <int>{};
  static final _antiReadAccountGenerations = <int, int>{};
  static final _antiReadAccountErases = <int, Future<void>>{};
  static ValueListenable<Set<String>> get antiReadExceptions =>
      _antiReadExceptions;

  static String _antiReadAccountPrefix(int accountId) =>
      '$_kAntiReadExceptionPrefix${accountId}_';

  static String _antiReadExceptionKey(int accountId, int chatId) =>
      '${_antiReadAccountPrefix(accountId)}$chatId';

  static int antiReadAccountGeneration(int accountId) =>
      _antiReadAccountGenerations[accountId] ?? 0;

  static bool _validReadException(int accountId, int chatId) =>
      BuildProfile.stealthPresence && accountId > 0 && chatId != 0;

  static bool isAntiReadException(int accountId, int chatId) =>
      _validReadException(accountId, chatId) &&
      !_revokedAntiReadAccounts.contains(accountId) &&
      _antiReadExceptions.value.contains(
        _antiReadExceptionKey(accountId, chatId),
      );

  static bool readReceiptsStayLocalFor(
    int accountId,
    int chatId, {
    int? authenticatedSessionAccountId,
  }) =>
      antiRead.value &&
      ((authenticatedSessionAccountId ?? TokenStorage.knownActiveAccountId) !=
              accountId ||
          !isAntiReadException(accountId, chatId));

  static bool readsHeldLocallyFor(int accountId, int chatId) =>
      ghostMode.value || readReceiptsStayLocalFor(accountId, chatId);

  static Future<bool> readReceiptsStayLocalFromPrefs(
    int accountId,
    int chatId,
  ) async {
    if (!BuildProfile.stealthPresence) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final setting = prefs.get(_kAntiRead);
      if (setting == null || setting == false) return false;
      if (setting != true || !_validReadException(accountId, chatId)) {
        return true;
      }
      final key = _antiReadExceptionKey(accountId, chatId);
      return _revokedAntiReadAccounts.contains(accountId) ||
          _revokedAntiReadExceptions.contains(key) ||
          (_antiReadExceptionWrites.containsKey(key) &&
              !_antiReadExceptions.value.contains(key)) ||
          prefs.get(key) != true;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> setAntiReadException(
    int accountId,
    int chatId,
    bool value,
  ) async {
    if (!_validReadException(accountId, chatId) ||
        _revokedAntiReadAccounts.contains(accountId)) {
      return false;
    }
    final key = _antiReadExceptionKey(accountId, chatId);
    if (!value) {
      _revokedAntiReadExceptions.add(key);
      _setExceptionInMemory(key, false);
    }

    final previous = _antiReadExceptionWrites[key] ?? Future.value(true);
    late final Future<bool> operation;
    operation = previous.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (_revokedAntiReadAccounts.contains(accountId)) return false;
        final saved = value
            ? await prefs.setBool(key, true)
            : await prefs.remove(key);
        if (_revokedAntiReadAccounts.contains(accountId)) return false;
        if (saved && identical(_antiReadExceptionWrites[key], operation)) {
          _revokedAntiReadExceptions.remove(key);
          _setExceptionInMemory(key, value);
        }
        return saved;
      } catch (_) {
        return false;
      }
    });
    _antiReadExceptionWrites[key] = operation;
    final saved = await operation;
    if (identical(_antiReadExceptionWrites[key], operation)) {
      _antiReadExceptionWrites.remove(key);
    }
    return saved;
  }

  static Future<void> eraseAntiReadExceptions(int accountId) {
    final existing = _antiReadAccountErases[accountId];
    if (existing != null) return existing;
    final prefix = _antiReadAccountPrefix(accountId);
    _antiReadAccountGenerations[accountId] =
        antiReadAccountGeneration(accountId) + 1;
    _revokedAntiReadAccounts.add(accountId);
    _revokedAntiReadExceptions.addAll(
      {
        ..._antiReadExceptions.value,
        ..._antiReadExceptionWrites.keys,
      }.where((key) => key.startsWith(prefix)),
    );
    _antiReadExceptions.value = Set.unmodifiable(
      _antiReadExceptions.value.where((key) => !key.startsWith(prefix)),
    );
    final pending = [
      for (final entry in _antiReadExceptionWrites.entries)
        if (entry.key.startsWith(prefix)) entry.value,
    ];
    final operation = Future.wait(pending)
        .then((_) async {
          final prefs = await SharedPreferences.getInstance();
          final keys = {...prefs.getKeys(), ..._revokedAntiReadExceptions};
          var removed = true;
          for (final key in keys.where((key) => key.startsWith(prefix))) {
            _revokedAntiReadExceptions.add(key);
            if (!await prefs.remove(key)) removed = false;
          }
          if (!removed) {
            throw StateError('Could not erase anti read exceptions');
          }
          _revokedAntiReadAccounts.remove(accountId);
        })
        .whenComplete(() {
          _antiReadAccountErases.remove(accountId);
        });
    _antiReadAccountErases[accountId] = operation;
    return operation;
  }

  static void _setExceptionInMemory(String key, bool value) {
    _antiReadExceptions.value = Set.unmodifiable({
      ..._antiReadExceptions.value.where((entry) => entry != key),
      if (value) key,
    });
  }

  static final ValueNotifier<bool> antiStoryView = ValueNotifier(false);
  static final ValueNotifier<bool> selfOnlineCheck = ValueNotifier(true);
  static final ValueNotifier<bool> hideAllChatsFolder = ValueNotifier(false);
  static final ValueNotifier<bool> showHiddenChats = ValueNotifier(false);
  static final ValueNotifier<bool> archiveOnPull = ValueNotifier(false);
  static final ValueNotifier<bool> autoDownloadPhoto = ValueNotifier(true);
  static final ValueNotifier<bool> autoDownloadVideo = ValueNotifier(true);
  static final ValueNotifier<bool> autoDownloadVoice = ValueNotifier(true);
  static final ValueNotifier<bool> autoDownloadVideoNote = ValueNotifier(true);
  static final ValueNotifier<bool> autoplayVideo = ValueNotifier(true);
  static final ValueNotifier<bool> autoplayGif = ValueNotifier(true);
  static final ValueNotifier<bool> autoplayAnimoji = ValueNotifier(true);
  static final ValueNotifier<bool> autoplayVideoNote = ValueNotifier(true);
  static final ValueNotifier<bool> recordDebugLogs = ValueNotifier(true);
  static final ValueNotifier<bool> debugSnow = ValueNotifier(false);
  static final ValueNotifier<bool> hideChannelRecommendations = ValueNotifier(
    false,
  );
  static final ValueNotifier<Set<int>> recommendationsHiddenIn = ValueNotifier(
    const {},
  );
  static final ValueNotifier<bool> callExtras = ValueNotifier(false);

  // #***! читаем всё разом на старте
  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    // #***! просмотр удалённого только вне store сборки
    viewDeleted.value =
        BuildProfile.hiddenContentViewers &&
        (prefs.getBool(_kViewDeleted) ?? false);
    viewRedacted.value =
        BuildProfile.hiddenContentViewers &&
        (prefs.getBool(_kViewRedacted) ?? false);
    fullTimestamp.value = prefs.getBool(_kFullTimestamp) ?? false;
    showForward.value = prefs.getBool(_kShowForward) ?? false;
    showTypingTime.value = prefs.getBool(_kShowTypingTime) ?? false;
    ghostMode.value =
        BuildProfile.stealthPresence && (prefs.getBool(_kGhostMode) ?? false);
    antiRead.value =
        BuildProfile.stealthPresence && (prefs.getBool(_kAntiRead) ?? false);
    _antiReadExceptions.value = Set.unmodifiable({
      if (BuildProfile.stealthPresence)
        for (final key in prefs.getKeys())
          if (key.startsWith(_kAntiReadExceptionPrefix) &&
              !_revokedAntiReadExceptions.contains(key) &&
              !_revokedAntiReadAccounts.any(
                (id) => key.startsWith(_antiReadAccountPrefix(id)),
              ) &&
              (!_antiReadExceptionWrites.containsKey(key) ||
                  _antiReadExceptions.value.contains(key)) &&
              prefs.get(key) == true)
            key,
    });
    antiStoryView.value =
        BuildProfile.stealthPresence &&
        (prefs.getBool(_kAntiStoryView) ?? false);
    selfOnlineCheck.value = prefs.getBool(_kSelfOnlineCheck) ?? true;
    hideAllChatsFolder.value = prefs.getBool(_kHideAllChatsFolder) ?? false;
    showHiddenChats.value = prefs.getBool(_kShowHiddenChats) ?? false;
    archiveOnPull.value = prefs.getBool(_kArchiveOnPull) ?? false;
    autoDownloadPhoto.value = prefs.getBool(_kAutoDownloadPhoto) ?? true;
    autoDownloadVideo.value = prefs.getBool(_kAutoDownloadVideo) ?? true;
    autoDownloadVoice.value = prefs.getBool(_kAutoDownloadVoice) ?? true;
    autoDownloadVideoNote.value =
        prefs.getBool(_kAutoDownloadVideoNote) ?? true;
    autoplayVideo.value = prefs.getBool(_kAutoplayVideo) ?? true;
    autoplayGif.value = prefs.getBool(_kAutoplayGif) ?? true;
    autoplayAnimoji.value = prefs.getBool(_kAutoplayAnimoji) ?? true;
    autoplayVideoNote.value = prefs.getBool(_kAutoplayVideoNote) ?? true;
    recordDebugLogs.value = prefs.getBool(_kRecordDebugLogs) ?? true;
    debugSnow.value = prefs.getBool(_kDebugSnow) ?? false;
    hideChannelRecommendations.value =
        prefs.getBool(_kHideChannelRecommendations) ?? false;
    callExtras.value =
        BuildProfile.callExtras && (prefs.getBool(_kCallExtras) ?? false);
    recommendationsHiddenIn.value = {
      for (final raw
          in prefs.getStringList(_kRecommendationsHiddenIn) ?? const [])
        ?int.tryParse(raw),
    };
  }

  // #***! дальше по сеттеру на настройку, память потом диск
  static Future<void> setViewDeleted(bool value) async {
    viewDeleted.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kViewDeleted, value);
  }

  static Future<void> setViewRedacted(bool value) async {
    viewRedacted.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kViewRedacted, value);
  }

  static Future<void> setFullTimestamp(bool value) async {
    fullTimestamp.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kFullTimestamp, value);
  }

  static Future<void> setShowForward(bool value) async {
    showForward.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kShowForward, value);
  }

  static Future<void> setShowTypingTime(bool value) async {
    showTypingTime.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kShowTypingTime, value);
  }

  // #***! невидимка влияет на пинг, с interactive false сервер не считает нас онлайн
  static Future<void> setGhostMode(bool value) async {
    ghostMode.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kGhostMode, value);
  }

  static Future<void> setAntiRead(bool value) async {
    antiRead.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAntiRead, value);
  }

  static Future<void> setAntiStoryView(bool value) async {
    antiStoryView.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAntiStoryView, value);
  }

  static Future<void> setSelfOnlineCheck(bool value) async {
    selfOnlineCheck.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSelfOnlineCheck, value);
  }

  static Future<void> setHideAllChatsFolder(bool value) async {
    hideAllChatsFolder.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kHideAllChatsFolder, value);
  }

  static Future<void> setAutoDownloadPhoto(bool value) =>
      _setFlag(autoDownloadPhoto, _kAutoDownloadPhoto, value);

  static Future<void> setAutoDownloadVideo(bool value) =>
      _setFlag(autoDownloadVideo, _kAutoDownloadVideo, value);

  static Future<void> setAutoDownloadVoice(bool value) =>
      _setFlag(autoDownloadVoice, _kAutoDownloadVoice, value);

  static Future<void> setAutoDownloadVideoNote(bool value) =>
      _setFlag(autoDownloadVideoNote, _kAutoDownloadVideoNote, value);

  static Future<void> setAutoplayVideo(bool value) =>
      _setFlag(autoplayVideo, _kAutoplayVideo, value);

  static Future<void> setAutoplayGif(bool value) =>
      _setFlag(autoplayGif, _kAutoplayGif, value);

  static Future<void> setAutoplayAnimoji(bool value) =>
      _setFlag(autoplayAnimoji, _kAutoplayAnimoji, value);

  static Future<void> setAutoplayVideoNote(bool value) =>
      _setFlag(autoplayVideoNote, _kAutoplayVideoNote, value);

  static Future<void> _setFlag(
    ValueNotifier<bool> notifier,
    String key,
    bool value,
  ) async {
    notifier.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  static Future<void> setArchiveOnPull(bool value) async {
    archiveOnPull.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kArchiveOnPull, value);
  }

  static Future<void> setShowHiddenChats(bool value) async {
    showHiddenChats.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kShowHiddenChats, value);
  }

  static Future<void> setRecordDebugLogs(bool value) async {
    recordDebugLogs.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kRecordDebugLogs, value);
  }

  static Future<void> setDebugSnow(bool value) =>
      _setFlag(debugSnow, _kDebugSnow, value);

  static Future<void> setHideChannelRecommendations(bool value) =>
      _setFlag(hideChannelRecommendations, _kHideChannelRecommendations, value);

  static Future<void> setCallExtras(bool value) =>
      _setFlag(callExtras, _kCallExtras, value);

  static Future<void> hideRecommendationsIn(int chatId) async {
    final hidden = recommendationsHiddenIn.value;
    if (hidden.contains(chatId)) return;
    final next = {...hidden, chatId};
    recommendationsHiddenIn.value = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kRecommendationsHiddenIn, [
      for (final id in next) '$id',
    ]);
  }
}
