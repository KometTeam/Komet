import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/config/server_limits.dart';

void main() {
  final limits = ServerLimits.fromServerConfig({
    'file-upload-enabled': true,
    'file-upload-max-size': 100,
    'file-upload-unsupported-types': ['exe', 'apk'],
    'image-size': 50,
    'max-audio-length': 60,
  });

  test('blocks listed extensions regardless of case and trailing dots', () {
    for (final name in ['a.exe', 'A.APK', 'a.b.exe', 'a.exe. ']) {
      expect(
        limits.checkFile(name, 1)?.kind,
        UploadViolationKind.blockedExtension,
      );
    }
    expect(limits.checkFile('exe', 1), isNull);
    expect(limits.checkFile('a.txt', 100), isNull);
  });

  test('rejects oversized files and images', () {
    expect(
      limits.checkFile('a.txt', 101)?.kind,
      UploadViolationKind.fileTooLarge,
    );
    expect(limits.checkImage(50), isNull);
    expect(limits.checkImage(51)?.kind, UploadViolationKind.imageTooLarge);
  });

  test('rejects every file when upload is disabled', () {
    final disabled = ServerLimits.fromServerConfig({
      'file-upload-enabled': false,
    });
    expect(
      disabled.checkFile('a.txt', 1)?.kind,
      UploadViolationKind.uploadDisabled,
    );
  });

  test('survives encoding', () {
    final restored = ServerLimits.fromServerConfig(
      jsonDecode(limits.encode()) as Map,
    );
    expect(restored.maxAudioSeconds, 60);
    expect(restored.blockedExtensions, {'exe', 'apk'});
  });

  test('messages can be edited only within the server window', () {
    final limited = ServerLimits.fromServerConfig({'edit-timeout': 60});
    final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
    int ago(int seconds) => now.millisecondsSinceEpoch - seconds * 1000;

    expect(limited.canEditSentAt(ago(59), now: now), isTrue);
    expect(limited.canEditSentAt(ago(60), now: now), isFalse);
    expect(const ServerLimits().canEditSentAt(0, now: now), isTrue);
  });

  test('text length follows the server limit', () {
    final limited = ServerLimits.fromServerConfig({'max-msg-length': 4});
    expect(limited.fitsText('abcd'), isTrue);
    expect(limited.fitsText('abcde'), isFalse);
    expect(const ServerLimits().fitsText('a' * 10000), isTrue);
  });

  test('poll refresh depends on the kind of chat', () {
    final limited = ServerLimits.fromServerConfig({
      'poll-ttl': {'chat': 4000, 'bigchat': 9000, 'channel': 1},
    });
    Duration of({bool channel = false, int participants = 2}) =>
        limited.pollRefresh(channel: channel, participants: participants);

    expect(of(), const Duration(seconds: 4));
    expect(of(participants: 101), const Duration(seconds: 9));
    expect(of(channel: true), const Duration(seconds: 2));
  });

  test('saved messages are found by alias and title', () {
    final limited = ServerLimits.fromServerConfig({
      'saved-messages-aliases': ['заметки', 'моё', ' ', 'saved'],
    });
    for (final query in ['Замет', 'мое', 'SAVED', 'избр']) {
      expect(
        limited.matchesSavedMessages(query, title: 'Избранное'),
        isTrue,
        reason: query,
      );
    }
    for (final query in ['', 'метки', 'работа']) {
      expect(
        limited.matchesSavedMessages(query, title: 'Избранное'),
        isFalse,
        reason: query,
      );
    }
  });

  test('text, edit, poll and alias values survive encoding', () {
    final restored = ServerLimits.fromServerConfig(
      jsonDecode(
            ServerLimits.fromServerConfig({
              'max-msg-length': 4,
              'edit-timeout': 60,
              'poll-ttl': {'chat': 4000},
              'saved-messages-aliases': ['заметки'],
            }).encode(),
          )
          as Map,
    );
    expect(restored.maxTextLength, 4);
    expect(restored.editWindow, const Duration(minutes: 1));
    expect(restored.chatPollRefresh, const Duration(seconds: 4));
    expect(restored.channelPollRefresh, const Duration(seconds: 25));
    expect(restored.savedMessagesAliases, ['заметки']);
  });

  test('several pins are allowed per chat type', () {
    final flags = ServerLimits.fromServerConfig({
      'multipin-dialog': true,
      'multipin-channel': false,
      'multipin-forme-limit': 5,
    });
    final restored = ServerLimits.fromServerConfig(
      jsonDecode(flags.encode()) as Map,
    );
    for (final limits in [flags, restored]) {
      expect(limits.multipinIn('DIALOG'), isTrue);
      expect(limits.multipinIn('CHANNEL'), isFalse);
      expect(limits.multipinIn('CHAT'), isFalse);
      expect(limits.maxPins(forMe: true), 5);
      expect(limits.maxPins(forMe: false), ServerLimits.defaultMaxPins);
    }
    expect(const ServerLimits().multipinIn('DIALOG'), isFalse);
  });

  test('allows everything without server values', () {
    const empty = ServerLimits();
    expect(empty.checkFile('a.exe', 1 << 40), isNull);
    expect(empty.checkImage(1 << 40), isNull);
  });

  test('photos of an encrypted chat follow the file limits', () {
    expect(
      limits.checkPhoto(51, encrypted: false)?.kind,
      UploadViolationKind.imageTooLarge,
    );
    expect(limits.checkPhoto(51, encrypted: true), isNull);
    expect(
      limits.checkPhoto(101, encrypted: true)?.kind,
      UploadViolationKind.fileTooLarge,
    );
    expect(
      ServerLimits.fromServerConfig({
        'file-upload-enabled': false,
      }).checkPhoto(1, encrypted: true)?.kind,
      UploadViolationKind.uploadDisabled,
    );
  });
}
