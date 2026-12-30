import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/calls/call_session.dart';
import 'package:komet/core/calls/ringback_tone.dart';
import 'package:komet/core/calls/ringback_wav.dart';
import 'package:komet/core/notifications/tone_picker.dart';
import 'package:komet/core/storage/chat_tones_store.dart';
import 'package:komet/frontend/widgets/chat_info/chat_tones_card.dart';
import 'package:komet/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const int _me = 660001;
const int _peer = 660101;
const String _chime = 'content://media/internal/audio/media/11';
const String _bell = 'content://media/internal/audio/media/12';

int get _dialog => ChatTonesStore.dialogWith(_me, _peer);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = ChatTonesStore.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await store.clearAll();
    await store.load();
  });

  group('ChatTonesStore', () {
    test('keeps message and call tones apart and resets them', () async {
      await store.setMessageTone(_me, _dialog, _chime);
      await store.setCallTone(_me, _dialog, _bell);
      expect(
        store.tonesOf(_me, _dialog),
        const ChatTones(message: _chime, call: _bell),
      );

      await store.setMessageTone(_me, _dialog, null);
      expect(store.tonesOf(_me, _dialog), const ChatTones(call: _bell));

      await store.setCallTone(_me, _dialog, null);
      expect(store.tonesOf(_me, _dialog), ChatTones.none);
    });

    test('a call is matched to its dialog by the caller id', () async {
      await store.setCallTone(_me, _dialog, _bell);
      expect(store.callToneFrom(_me, _peer), _bell);
      expect(store.callToneFrom(_me, _peer + 1), isNull);
      expect(store.callToneFrom(_me + 1, _peer), isNull);
    });

    test('is written at once in the shape the Android side reads', () async {
      await store.setMessageTone(_me, _dialog, _chime);
      await store.setCallTone(_me, _dialog, _bell);

      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString('chat_tones')!) as Map;
      expect(saved['$_me/$_dialog'], {'m': _chime, 'c': _bell});

      await store.setMessageTone(_me, _dialog, null);
      await store.setCallTone(_me, _dialog, null);
      final cleared = jsonDecode(prefs.getString('chat_tones')!) as Map;
      expect(cleared.containsKey('$_me/$_dialog'), isFalse);
    });

    test('forgets one account and keeps the others', () async {
      await store.setMessageTone(_me, _dialog, _chime);
      await store.setCallTone(_me + 1, _dialog, _bell);

      await store.eraseAccount(_me);

      expect(store.tonesOf(_me, _dialog), ChatTones.none);
      expect(store.tonesOf(_me + 1, _dialog), const ChatTones(call: _bell));
      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString('chat_tones')!) as Map;
      expect(saved.keys, ['${_me + 1}/$_dialog']);
    });

    test('ignores damaged records', () {
      expect(ChatTones.fromJson('oops'), isNull);
      expect(ChatTones.fromJson({'m': ''}), isNull);
      expect(
        ChatTones.fromJson({'m': 7, 'c': _bell}),
        const ChatTones(call: _bell),
      );
    });
  });

  group('TonePicker', () {
    test('reads the picker reply', () {
      expect(
        TonePicker.pickOf({'status': 'picked', 'uri': _chime}),
        isA<TonePicked>().having((p) => p.uri, 'uri', _chime),
      );
      expect(TonePicker.pickOf({'status': 'default'}), isA<ToneDefault>());
      expect(TonePicker.pickOf({'status': 'cancelled'}), isA<ToneCancelled>());
      expect(TonePicker.pickOf({'status': 'picked'}), isA<ToneCancelled>());
      expect(TonePicker.pickOf(null), isA<ToneCancelled>());
    });
  });

  group('ChatTonesCard', () {
    const channel = MethodChannel('ru.komet.app/tones');
    late List<MethodCall> calls;
    late Object? Function(MethodCall call) reply;

    setUp(() {
      calls = [];
      TonePicker.debugSupported = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'title') {
              return call.arguments['uri'] == _chime ? 'Колокольчик' : null;
            }
            return reply(call);
          });
    });

    tearDown(() {
      TonePicker.debugSupported = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    Future<void> pump(WidgetTester tester, {bool allowCall = true}) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ChatTonesCard(
              accountId: _me,
              chatId: _dialog,
              allowCall: allowCall,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('picking a sound stores it and shows its name', (tester) async {
      reply = (_) => {'status': 'picked', 'uri': _chime};
      await pump(tester);
      expect(find.text('По умолчанию'), findsNWidgets(2));

      await tester.tap(find.text('Звук сообщений'));
      await tester.pumpAndSettle();

      final pick = calls.firstWhere((c) => c.method == 'pick');
      expect(pick.arguments['kind'], 'message');
      expect(store.tonesOf(_me, _dialog).message, _chime);
      expect(find.text('Колокольчик'), findsOneWidget);
    });

    testWidgets('the ringtone row asks for a ringtone', (tester) async {
      reply = (_) => {'status': 'picked', 'uri': _bell};
      await pump(tester);

      await tester.tap(find.text('Мелодия звонка'));
      await tester.pumpAndSettle();

      final pick = calls.firstWhere((c) => c.method == 'pick');
      expect(pick.arguments['kind'], 'call');
      expect(store.tonesOf(_me, _dialog).call, _bell);
      expect(find.text('Своя мелодия'), findsOneWidget);
    });

    testWidgets('choosing default or resetting forgets the sound', (
      tester,
    ) async {
      await store.setMessageTone(_me, _dialog, _chime);
      await store.setCallTone(_me, _dialog, _bell);
      reply = (_) => {'status': 'default'};
      await pump(tester);

      await tester.tap(find.text('Звук сообщений'));
      await tester.pumpAndSettle();
      expect(store.tonesOf(_me, _dialog).message, isNull);

      await tester.tap(find.byTooltip('Сбросить'));
      await tester.pumpAndSettle();
      expect(store.tonesOf(_me, _dialog), ChatTones.none);
    });

    testWidgets('cancelling keeps the current sound', (tester) async {
      await store.setMessageTone(_me, _dialog, _chime);
      reply = (_) => {'status': 'cancelled'};
      await pump(tester);

      await tester.tap(find.text('Звук сообщений'));
      await tester.pumpAndSettle();

      expect(store.tonesOf(_me, _dialog).message, _chime);
    });

    testWidgets('groups and bots get no ringtone row', (tester) async {
      await pump(tester, allowCall: false);
      expect(find.text('Звук сообщений'), findsOneWidget);
      expect(find.text('Мелодия звонка'), findsNothing);
    });
  });

  group('ringback', () {
    test('plays only while our own call is ringing', () {
      for (final state in CallSessionState.values) {
        for (final role in CallRole.values) {
          expect(
            RingbackTone.wanted(role: role, state: state),
            role == CallRole.caller && state == CallSessionState.ringing,
            reason: '$role $state',
          );
        }
      }
    });

    test('the tone is one cadence of 425 Hz: a second on, four off', () {
      const cadence = RingbackCadence();
      final wav = ringbackWav(cadence);
      final data = ByteData.sublistView(wav);
      String ascii(int at, int length) =>
          String.fromCharCodes(wav.sublist(at, at + length));

      expect(ascii(0, 4), 'RIFF');
      expect(ascii(8, 4), 'WAVE');
      expect(ascii(36, 4), 'data');
      expect(data.getUint16(22, Endian.little), 1);
      expect(data.getUint32(24, Endian.little), cadence.sampleRate);
      expect(data.getUint16(34, Endian.little), 16);
      expect(data.getUint32(40, Endian.little), cadence.sampleRate * 5 * 2);
      expect(wav.length, 44 + cadence.sampleRate * 5 * 2);

      int sample(int i) => data.getInt16(44 + i * 2, Endian.little);
      final tone = [for (var i = 0; i < cadence.onSamples; i++) sample(i)];
      final silence = [
        for (var i = cadence.onSamples; i < cadence.periodSamples; i++)
          sample(i),
      ];
      expect(silence.every((s) => s == 0), isTrue);
      expect(tone.first, 0);
      expect(tone.last.abs(), lessThan(200));

      var crossings = 0;
      for (var i = 1; i < tone.length; i++) {
        if (tone[i - 1] < 0 && tone[i] >= 0) crossings++;
      }
      expect(crossings, inInclusiveRange(424, 426));

      final peak = tone.map((s) => s.abs()).reduce((a, b) => a > b ? a : b);
      expect(peak, closeTo(cadence.amplitude * 32767, 50));
    });
  });
}
