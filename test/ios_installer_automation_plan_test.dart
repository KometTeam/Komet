import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/ios_installer/automation_plan.dart';

void main() {
  test('next is the earliest of the two schedules', () {
    final plan = AutomationPlan(
      release: DateTime(2026, 1, 1, 8),
      profile: DateTime(2026, 1, 1, 6),
    );
    expect(plan.next, DateTime(2026, 1, 1, 6));
    expect(plan.releaseDue(DateTime(2026, 1, 1, 7)), isFalse);
    expect(plan.profileDue(DateTime(2026, 1, 1, 7)), isTrue);
  });

  test('null schedule is not due and does not win next', () {
    final plan = AutomationPlan(release: DateTime(2026, 1, 1, 8));
    expect(plan.next, DateTime(2026, 1, 1, 8));
    expect(plan.profileDue(DateTime(2027, 1, 1)), isFalse);
  });

  test('serializes both timestamps and restores them', () {
    final plan = AutomationPlan(
      release: DateTime(2026, 1, 1, 8),
      profile: DateTime(2026, 1, 1, 9),
    );
    final restored = AutomationPlan.fromJson(plan.toJson());
    expect(restored.release, plan.release);
    expect(restored.profile, plan.profile);
  });
}
