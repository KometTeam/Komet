import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/ios_installer/models.dart';
import 'package:komet/core/ios_installer/signing_state_store.dart';

void main() {
  const first = SigningState({
    'email': 'one@example.invalid',
    'xcode_token': 'a',
  });
  const second = SigningState({
    'email': 'two@example.invalid',
    'xcode_token': 'b',
  });

  test('keeps a state per device and falls back to the default', () {
    final store = const SigningStateStore()
        .withState('DEVICE-A', first)
        .withState('DEVICE-B', second);
    expect(store.forDevice('DEVICE-A').email, 'one@example.invalid');
    expect(store.forDevice('DEVICE-B').email, 'two@example.invalid');
    expect(store.forDevice('DEVICE-C').isEmpty, isTrue);
  });

  test('survives serialization', () {
    final store = const SigningStateStore()
        .withDefault(first)
        .withState('DEVICE-B', second);
    final restored = SigningStateStore.fromJson(store.toJson());
    expect(restored.defaultState.email, 'one@example.invalid');
    expect(restored.forDevice('DEVICE-B').email, 'two@example.invalid');
  });

  test('a device without its own state uses the default', () {
    final store = const SigningStateStore().withDefault(first);
    expect(store.forDevice('DEVICE-B').email, 'one@example.invalid');
  });
}
