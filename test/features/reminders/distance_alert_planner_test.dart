import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/features/reminders/distance_alert_planner.dart';

DistanceAlert _alert({
  required DistanceAlertStage stage,
  required int remaining,
  String label = 'Oil change',
  bool custom = false,
}) {
  return DistanceAlert(
    ruleId: 'r1',
    vehicleId: 'v1',
    vehicleNickname: 'Blue Civic',
    reminderLabel: label,
    isCustomLabel: custom,
    distanceUnit: 'km',
    stage: stage,
    distanceRemaining: remaining,
    dueOdometer: 50000,
  );
}

void main() {
  group('approachThreshold', () {
    test('is 500 for long intervals', () {
      expect(DistanceAlertPlanner.approachThreshold(10000), 500);
      expect(DistanceAlertPlanner.approachThreshold(15000), 500);
    });

    test('is a tenth of a short interval', () {
      expect(DistanceAlertPlanner.approachThreshold(3000), 300);
      expect(DistanceAlertPlanner.approachThreshold(1000), 100);
    });
  });

  group('stageFor', () {
    DistanceAlertStage? stage(int? interval, int? remaining) =>
        DistanceAlertPlanner.stageFor(
          intervalDistance: interval,
          distanceRemaining: remaining,
        );

    test('nothing while still far off', () {
      expect(stage(10000, 501), isNull);
      expect(stage(3000, 301), isNull);
    });

    test('approaching inside the threshold, due reading included', () {
      expect(stage(10000, 500), DistanceAlertStage.approaching);
      expect(stage(3000, 300), DistanceAlertStage.approaching);
      expect(stage(10000, 0), DistanceAlertStage.approaching);
    });

    test('passed once beyond the due reading', () {
      expect(stage(10000, -1), DistanceAlertStage.passed);
    });

    test('nothing without a distance figure', () {
      expect(stage(null, 100), isNull);
      expect(stage(10000, null), isNull);
    });
  });

  group('isFresh', () {
    final now = DateTime(2026, 12, 2, 18);

    test('within three days', () {
      expect(DistanceAlertPlanner.isFresh(now, now), isTrue);
      expect(
        DistanceAlertPlanner.isFresh(
          now.subtract(const Duration(days: 3)),
          now,
        ),
        isTrue,
      );
    });

    test('not after three days, nor without a reading', () {
      expect(
        DistanceAlertPlanner.isFresh(
          now.subtract(const Duration(days: 3, minutes: 1)),
          now,
        ),
        isFalse,
      );
      expect(DistanceAlertPlanner.isFresh(null, now), isFalse);
    });

    test('a reading stamped by a clock running ahead counts', () {
      expect(
        DistanceAlertPlanner.isFresh(now.add(const Duration(hours: 1)), now),
        isTrue,
      );
    });
  });

  group('copy', () {
    test('approaching names the car, the reminder and the distance', () {
      final alert = _alert(
        stage: DistanceAlertStage.approaching,
        remaining: 1200,
      );
      expect(alert.notificationTitle, 'Blue Civic: Oil change in 1,200 km');
      expect(alert.notificationBody, 'Tap to plan it.');
      expect(alert.message, 'Blue Civic: 1,200 km to oil change');
    });

    test('passed says by how much', () {
      final alert = _alert(stage: DistanceAlertStage.passed, remaining: -120);
      expect(
        alert.notificationTitle,
        'Blue Civic: Oil change overdue by 120 km',
      );
      expect(alert.notificationBody, 'Already done? Tap to log it.');
      expect(alert.message, 'Blue Civic: Oil change overdue by 120 km');
    });

    test('a custom name keeps its case mid-sentence', () {
      final alert = _alert(
        stage: DistanceAlertStage.approaching,
        remaining: 80,
        label: 'Chain lube',
        custom: true,
      );
      expect(alert.message, 'Blue Civic: 80 km to Chain lube');
    });
  });
}
