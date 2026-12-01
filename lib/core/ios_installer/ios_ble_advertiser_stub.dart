class IosBleAdvertiser {
  bool get isSupported => false;
  bool get running => false;

  Future<bool> probe() async => false;

  Future<bool> start(String name) async => false;

  Future<void> stop() async {}
}
