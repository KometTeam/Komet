import 'models.dart';

class SigningStateStore {
  const SigningStateStore({
    this.defaultState = SigningState.empty,
    this.devices = const {},
  });

  static const empty = SigningStateStore();

  final SigningState defaultState;
  final Map<String, SigningState> devices;

  SigningState forDevice(String? udid) {
    final state = udid == null ? null : devices[udid];
    if (state != null && !state.isEmpty) return state;
    return defaultState;
  }

  SigningStateStore withDefault(SigningState state) =>
      SigningStateStore(defaultState: state, devices: devices);

  SigningStateStore withState(String? udid, SigningState state) {
    if (udid == null || udid.isEmpty) return withDefault(state);
    return SigningStateStore(
      defaultState: defaultState,
      devices: {...devices, udid: state},
    );
  }

  SigningStateStore withoutSession(String? udid) {
    if (udid == null || udid.isEmpty) {
      return withDefault(defaultState.withoutSession());
    }
    final state = devices[udid];
    if (state == null) return this;
    return withState(udid, state.withoutSession());
  }

  Map<String, Object?> toJson() => {
    'default': defaultState.toJson(),
    'devices': {
      for (final entry in devices.entries) entry.key: entry.value.toJson(),
    },
  };

  static SigningStateStore fromJson(Object? raw) {
    if (raw is! Map) return empty;
    final devices = <String, SigningState>{};
    final rawDevices = raw['devices'];
    if (rawDevices is Map) {
      for (final entry in rawDevices.entries) {
        if (entry.key is! String) continue;
        final state = SigningState.fromJson(entry.value);
        if (!state.isEmpty) devices[entry.key as String] = state;
      }
    }
    return SigningStateStore(
      defaultState: SigningState.fromJson(raw['default']),
      devices: devices,
    );
  }
}
