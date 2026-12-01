class AutomationPlan {
  const AutomationPlan({this.release, this.profile});

  final DateTime? release;
  final DateTime? profile;

  DateTime? get next {
    final releaseAt = release;
    final profileAt = profile;
    if (releaseAt == null) return profileAt;
    if (profileAt == null) return releaseAt;
    return releaseAt.isBefore(profileAt) ? releaseAt : profileAt;
  }

  bool releaseDue(DateTime now) {
    final at = release;
    return at != null && !now.isBefore(at);
  }

  bool profileDue(DateTime now) {
    final at = profile;
    return at != null && !now.isBefore(at);
  }

  AutomationPlan withRelease(DateTime? at) =>
      AutomationPlan(release: at, profile: profile);

  AutomationPlan withProfile(DateTime? at) =>
      AutomationPlan(release: release, profile: at);

  Map<String, Object?> toJson() => {
    'release': release?.millisecondsSinceEpoch,
    'profile': profile?.millisecondsSinceEpoch,
  };

  static AutomationPlan fromJson(Object? raw) {
    if (raw is! Map) return const AutomationPlan();
    DateTime? read(String key) {
      final value = raw[key];
      return value is int ? DateTime.fromMillisecondsSinceEpoch(value) : null;
    }

    return AutomationPlan(release: read('release'), profile: read('profile'));
  }
}
