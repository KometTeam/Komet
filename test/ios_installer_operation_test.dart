import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/ios_installer/install_operation.dart';

void main() {
  test('ignores environment events', () {
    final state = InstallRunState.idle
        .reduce(const {'ev': 'info', 'version': '0.5.23'})
        .reduce(const {'ev': 'devices', 'devices': []});
    expect(state.phase, InstallRunPhase.idle);
    expect(state.steps, isEmpty);
  });

  test('collects steps and progress', () {
    final state = InstallRunState.idle
        .reduce(const {'ev': 'step', 'step': 'session'})
        .reduce(const {'ev': 'step', 'step': 'signin'})
        .reduce(const {'ev': 'progress', 'step': 'sign', 'percent': 45})
        .reduce(const {'ev': 'step', 'step': 'session'});
    expect(state.phase, InstallRunPhase.running);
    expect(state.steps, ['session', 'signin']);
    expect(state.percent, 45);
  });

  test('clamps progress to 0..100', () {
    expect(
      InstallRunState.idle.reduce(const {
        'ev': 'progress',
        'percent': 140,
      }).percent,
      100,
    );
    expect(
      InstallRunState.idle.reduce(const {
        'ev': 'progress',
        'percent': -5,
      }).percent,
      0,
    );
  });

  test('done records the profile expiry', () {
    final before = DateTime.now();
    final state = InstallRunState.idle.reduce({
      'ev': 'done',
      'expires': 1900000000,
      'bundleId': 'ru.komet.app',
    });
    expect(state.phase, InstallRunPhase.done);
    expect(state.percent, 100);
    expect(state.installedAt, isNotNull);
    expect(
      state.installedAt!.isBefore(before.subtract(const Duration(seconds: 1))),
      isFalse,
    );
    expect(
      state.expiresAt,
      DateTime.fromMillisecondsSinceEpoch(1900000000 * 1000),
    );
  });

  test('session errors ask for sign-in', () {
    final state = InstallRunState.idle.reduce(const {
      'ev': 'error',
      'kind': 'session',
      'message': 'Apple ended the session: sign in again',
    });
    expect(state.phase, InstallRunPhase.failed);
    expect(state.needsSignIn, isTrue);
    expect(state.error?.code, 'SESSION_EXPIRED');
  });

  test('device errors do not ask for sign-in', () {
    final state = InstallRunState.idle.reduce(const {
      'ev': 'error',
      'kind': 'device',
      'message': 'device socket io failed',
    });
    expect(state.needsSignIn, isFalse);
    expect(state.error?.code, 'USBMUXD_UNAVAILABLE');
  });

  test('duplicate done keeps the first install time', () {
    final first = InstallRunState.idle.reduce(const {
      'ev': 'done',
      'expires': 1900000000,
    });
    final second = first.reduce(const {'ev': 'done', 'expires': 1900000001});
    expect(second.installedAt, first.installedAt);
    expect(second.expiresAt, first.expiresAt);
  });
}
