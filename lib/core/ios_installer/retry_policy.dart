import 'models.dart';

class IosRetryState {
  const IosRetryState({
    this.attempt = 0,
    this.lastCode = '',
    this.lastFailureAt,
    this.nextAttemptAt,
  });

  final int attempt;
  final String lastCode;
  final DateTime? lastFailureAt;
  final DateTime? nextAttemptAt;

  IosRetryState recordFailure(IosInstallerException error) {
    final nextAttempt = attempt + 1;
    return IosRetryState(
      attempt: nextAttempt,
      lastCode: error.code,
      lastFailureAt: DateTime.now(),
      nextAttemptAt: DateTime.now().add(IosRetryPolicy.delayFor(nextAttempt)),
    );
  }

  static const reset = IosRetryState();

  Map<String, Object?> toJson() => {
    'attempt': attempt,
    'lastCode': lastCode,
    'lastFailureAt': lastFailureAt?.millisecondsSinceEpoch,
    'nextAttemptAt': nextAttemptAt?.millisecondsSinceEpoch,
  };

  static IosRetryState fromJson(Object? raw) {
    if (raw is! Map) return reset;
    final attempt = raw['attempt'];
    final last = raw['lastFailureAt'];
    final next = raw['nextAttemptAt'];
    return IosRetryState(
      attempt: attempt is int && attempt > 0 ? attempt : 0,
      lastCode: raw['lastCode'] is String ? raw['lastCode'] as String : '',
      lastFailureAt: last is int
          ? DateTime.fromMillisecondsSinceEpoch(last)
          : null,
      nextAttemptAt: next is int
          ? DateTime.fromMillisecondsSinceEpoch(next)
          : null,
    );
  }
}

abstract final class IosRetryPolicy {
  static const delays = [
    Duration(hours: 1),
    Duration(hours: 3),
    Duration(hours: 6),
    Duration(hours: 12),
    Duration(hours: 24),
  ];

  static bool retryable(IosInstallerException error) =>
      error.kind == IosSignerErrorKind.transient;

  static Duration delayFor(int attempt) {
    if (attempt <= 1) return delays.first;
    return delays[attempt - 1 < delays.length
        ? attempt - 1
        : delays.length - 1];
  }
}
