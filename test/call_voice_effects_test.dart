import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/calls/call_session.dart';
import 'package:komet/core/calls/call_voice_effects.dart';
import 'package:komet/core/calls/ws2_signaling.dart';
import 'package:komet/frontend/screens/calls/call_voice_effects_section.dart';
import 'package:komet/l10n/app_localizations.dart';

const _channel = MethodChannel('ru.komet.app/call_voice_effects');

class _Native {
  int? lease;
  CallVoiceEffect preset = CallVoiceEffect.original;
  final calls = <String>[];
  Completer<bool>? delayedBegin;
  Completer<bool>? delayedSelect;
  bool rejectSelect = false;

  Future<bool> handle(MethodCall call) async {
    calls.add(call.method);
    final owner = call.arguments['lease'] as int;
    switch (call.method) {
      case 'begin':
        lease = owner;
        preset = CallVoiceEffect.original;
        final pending = delayedBegin;
        return pending == null ? true : await pending.future;
      case 'select':
        if (lease != owner || rejectSelect) return false;
        preset = CallVoiceEffect.values.byName(
          call.arguments['preset'] as String,
        );
        final pending = delayedSelect;
        return pending == null ? true : await pending.future;
      case 'end':
        if (lease != owner) return false;
        lease = null;
        preset = CallVoiceEffect.original;
        return true;
    }
    return false;
  }
}

Widget _host(CallVoiceEffects effects) => MaterialApp(
  locale: const Locale('ru'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: CallVoiceEffectsSection(effects: effects)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Native native;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    native = _Native();
    messenger.setMockMethodCallHandler(_channel, native.handle);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('other platforms do not expose or invoke voice effects', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final effects = CallVoiceEffects();
    await effects.start();
    expect(effects.selected, isNull);
    expect(await effects.select(CallVoiceEffect.robot), isFalse);
    await effects.end();
    expect(native.calls, isEmpty);
  });

  test('missing native channel does not block calls', () async {
    messenger.setMockMethodCallHandler(_channel, null);
    final effects = CallVoiceEffects();
    await effects.start();
    expect(effects.selected, isNull);
    await effects.end();
  });

  test(
    'effect selection and original are acknowledged by native code',
    () async {
      final effects = CallVoiceEffects();
      await effects.start();
      expect(effects.selected, CallVoiceEffect.original);
      expect(await effects.select(CallVoiceEffect.robot), isTrue);
      expect(native.preset, CallVoiceEffect.robot);
      expect(effects.selected, CallVoiceEffect.robot);
      expect(await effects.select(CallVoiceEffect.original), isTrue);
      expect(native.preset, CallVoiceEffect.original);
      expect(effects.selected, CallVoiceEffect.original);
      await effects.end();
      expect(effects.selected, isNull);
      expect(native.lease, isNull);
    },
  );

  test('rejected selection preserves prior state', () async {
    final effects = CallVoiceEffects();
    await effects.start();
    native.rejectSelect = true;
    expect(await effects.select(CallVoiceEffect.robot), isFalse);
    expect(effects.state.value, (CallVoiceEffect.original, false));
    expect(native.preset, CallVoiceEffect.original);
    await effects.end();
  });

  test('ending while begin is pending never resurrects the controls', () async {
    final effects = CallVoiceEffects();
    native.delayedBegin = Completer<bool>();
    final started = effects.start();
    await Future<void>.delayed(Duration.zero);
    await effects.end();
    native.delayedBegin!.complete(true);
    await started;
    expect(effects.selected, isNull);
    expect(native.lease, isNull);
    expect(await effects.select(CallVoiceEffect.robot), isFalse);
  });

  test(
    'a new call starts original even during an older pending selection',
    () async {
      final first = CallVoiceEffects();
      final second = CallVoiceEffects();
      await first.start();
      native.delayedSelect = Completer<bool>();
      final oldSelection = first.select(CallVoiceEffect.robot);
      await Future<void>.delayed(Duration.zero);
      expect(native.preset, CallVoiceEffect.robot);
      expect(first.state.value, (CallVoiceEffect.original, true));
      await second.start();
      expect(first.selected, isNull);
      expect(second.selected, CallVoiceEffect.original);
      expect(native.preset, CallVoiceEffect.original);
      native.delayedSelect!.complete(true);
      expect(await oldSelection, isFalse);
      await first.end();
      expect(native.lease, isNotNull);
      expect(await second.select(CallVoiceEffect.robot), isTrue);
      expect(native.preset, CallVoiceEffect.robot);
      await second.end();
      expect(native.preset, CallVoiceEffect.original);
    },
  );

  test('hangup resets native effects without editing the mute state', () async {
    final session = CallSession(
      ws2Config: Ws2Config(
        uri: Uri.parse('wss://calls.invalid/ws2'),
        userId: 1,
      ),
      role: CallRole.caller,
    );
    await session.voiceEffects.start();
    expect(session.isMuted, isFalse);
    expect(await session.voiceEffects.select(CallVoiceEffect.robot), isTrue);
    expect(session.isMuted, isFalse);
    await session.hangup();
    await Future<void>.delayed(Duration.zero);
    expect(session.currentState, CallSessionState.ended);
    expect(session.voiceEffects.selected, isNull);
    expect(native.preset, CallVoiceEffect.original);
    expect(native.lease, isNull);
  });

  test(
    'a stalled native begin disables the effect and releases its lease',
    () async {
      final effects = CallVoiceEffects();
      native.delayedBegin = Completer<bool>();
      await effects.start();
      await Future<void>.delayed(Duration.zero);
      expect(effects.selected, isNull);
      expect(native.lease, isNull);
      native.delayedBegin!.complete(true);
      expect(await effects.select(CallVoiceEffect.robot), isFalse);
    },
  );

  test(
    'a stalled selection restores original and disables the controls',
    () async {
      final effects = CallVoiceEffects();
      await effects.start();
      native.delayedSelect = Completer<bool>();
      expect(await effects.select(CallVoiceEffect.robot), isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(effects.selected, isNull);
      expect(native.lease, isNull);
      expect(native.preset, CallVoiceEffect.original);
      native.delayedSelect!.complete(true);
    },
  );

  testWidgets('picker displays the acknowledged effect and resets on end', (
    tester,
  ) async {
    final effects = CallVoiceEffects();
    await effects.start();
    await tester.pumpWidget(_host(effects));
    expect(find.text('Изменение голоса'), findsOneWidget);
    ListTile tile(String label) => tester.widget<ListTile>(
      find.ancestor(of: find.text(label), matching: find.byType(ListTile)),
    );
    expect(tile('Оригинал').selected, isTrue);
    expect(tile('Робот').selected, isFalse);
    await tester.tap(find.text('Робот'));
    await tester.pumpAndSettle();
    expect(tile('Оригинал').selected, isFalse);
    expect(tile('Робот').selected, isTrue);
    expect(native.preset, CallVoiceEffect.robot);
    await effects.end();
    await tester.pumpAndSettle();
    expect(find.text('Изменение голоса'), findsNothing);
    expect(find.text('Робот'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
