import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/features/reminders/mileage_estimator.dart';
import 'package:ourgarage/features/reminders/reminder_notification_planner.dart';
import 'package:ourgarage/services/notification_service.dart';

/// 30 km a day, last read at 43,000 on the morning of 2 Dec.
final _now = DateTime(2026, 12, 2, 8);
final _pace = MileageEstimate(
  perDay: 30,
  latest: OdometerSample(odometer: 43000, at: _now),
);

ReminderNotification? _plan({
  int dueOdometer = 49500,
  int approach = 500,
  MileageEstimate? pace,
  DateTime? now,
  DateTime? dateSeriesStart,
}) {
  return ReminderNotificationPlanner.planEstimate(
    vehicleNickname: 'Blue Civic',
    typeLabel: 'Oil change',
    distanceUnit: 'km',
    estimate: pace ?? _pace,
    dueOdometer: dueOdometer,
    approachDistance: approach,
    now: now ?? _now,
    dateSeriesStart: dateSeriesStart,
  );
}

void main() {
  test('fires on the day the car is expected within reach of due', () {
    // 49,000 is 6,000 km away: 200 days at 30 a day.
    final estimate = _plan()!;

    expect(estimate.kind, ReminderNotificationKind.distanceEstimate);
    expect(estimate.date, DateTime(2027, 6, 20));
    expect(estimate.title, 'Blue Civic: Oil change in about 500 km');
    expect(
      estimate.body,
      'Estimated from your recent readings. Tap to update the odometer.',
    );
  });

  test('says "about" in round figures', () {
    String title(int remaining) => ReminderNotificationCopy.estimateTitle(
      'Blue Civic',
      'Oil change',
      distanceRemaining: remaining,
      distanceUnit: 'km',
    );

    expect(title(1987), 'Blue Civic: Oil change in about 2,000 km');
    expect(title(512), 'Blue Civic: Oil change in about 500 km');
    expect(title(20), 'Blue Civic: Oil change in about 50 km');
    expect(title(0), 'Blue Civic: Oil change may be due');
  });

  group('one notification for several reminders', () {
    String title(List<(String, bool)> reminders, {int remaining = 512}) =>
        ReminderNotificationCopy.combinedEstimateTitle(
          'Blue Civic',
          reminders,
          distanceRemaining: remaining,
          distanceUnit: 'km',
        );

    test('names each, with the nearest distance', () {
      expect(
        title([('Oil change', false), ('Tire rotation', false)]),
        'Blue Civic: Oil change and tire rotation coming up — about 500 km',
      );
    });

    test('lists three, keeping a custom name as written', () {
      expect(
        title([
          ('Oil change', false),
          ('Chain lube', true),
          ('Brake fluid', false),
        ]),
        'Blue Civic: Oil change, Chain lube and brake fluid coming up — '
        'about 500 km',
      );
    });

    test('says "may be due" once the estimate is past due', () {
      expect(
        title([('Oil change', false), ('Tire rotation', false)], remaining: 0),
        'Blue Civic: Oil change and tire rotation may be due',
      );
    });
  });

  test('nothing once the latest reading is already within reach', () {
    // The alert from that reading has said so already.
    expect(_plan(dueOdometer: 43400), isNull);
  });

  test('nothing beyond 18 months', () {
    expect(_plan(dueOdometer: 60000), isNull);
  });

  test('a day already passed moves to the next notification hour', () {
    // The pace says 49,500 was reached long ago: last read 200 days back.
    final stale = MileageEstimate(
      perDay: 30,
      latest: OdometerSample(
        odometer: 43000,
        at: _now.subtract(const Duration(days: 300)),
      ),
    );

    final beforeNine = _plan(pace: stale)!;
    expect(beforeNine.date, DateTime(2026, 12, 2));
    expect(beforeNine.title, 'Blue Civic: Oil change may be due');

    final afterNine = _plan(pace: stale, now: DateTime(2026, 12, 2, 10))!;
    expect(afterNine.date, DateTime(2026, 12, 3));
  });

  group('a rule that also counts months', () {
    test('gets the estimate when it comes before the dated series', () {
      final estimate = _plan(dateSeriesStart: DateTime(2027, 9, 1));
      expect(estimate?.date, DateTime(2027, 6, 20));
    });

    test('keeps only its dated series when that comes first', () {
      expect(_plan(dateSeriesStart: DateTime(2027, 3, 1)), isNull);
      expect(
        _plan(dateSeriesStart: DateTime(2027, 6, 20)),
        isNull,
        reason: 'the same day is not earlier',
      );
    });
  });
}
