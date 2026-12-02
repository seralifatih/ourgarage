import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/features/reminders/mileage_estimator.dart';

final _now = DateTime(2026, 12, 2, 12);

OdometerSample _at(int daysAgo, int odometer) => OdometerSample(
  odometer: odometer,
  at: _now.subtract(Duration(days: daysAgo)),
);

MileageEstimate? _estimate(List<OdometerSample> samples) =>
    MileageEstimator.estimate(samples, now: _now);

void main() {
  group('estimate', () {
    test('the pace between the first and latest reading', () {
      final estimate = _estimate([_at(100, 40000), _at(0, 43000)])!;

      expect(estimate.perDay, closeTo(30, 0.001));
      expect(estimate.latest.odometer, 43000);
    });

    test('needs two readings', () {
      expect(_estimate([]), isNull);
      expect(_estimate([_at(0, 43000)]), isNull);
    });

    test('needs them at least 14 days apart', () {
      expect(_estimate([_at(13, 42000), _at(0, 43000)]), isNull);
      expect(_estimate([_at(14, 42000), _at(0, 43000)]), isNotNull);
    });

    test('needs some distance driven', () {
      expect(_estimate([_at(60, 43000), _at(0, 43000)]), isNull);
    });

    test('ignores readings older than a year', () {
      // Without the old one, only a single reading is left.
      expect(_estimate([_at(366, 10000), _at(0, 43000)]), isNull);
      expect(_estimate([_at(365, 10000), _at(0, 43000)]), isNotNull);
    });

    test('a correction drops everything before it', () {
      // 400,000 was a typo for 40,000. Counting from it would make the car
      // look parked; counting across it, impossibly fast.
      final estimate = _estimate([
        _at(200, 30000),
        _at(100, 400000),
        _at(60, 40000),
        _at(0, 41800),
      ])!;

      expect(estimate.perDay, closeTo(30, 0.001));
    });

    test('a typo too low is stepped over, not trusted for a year', () {
      // 1,000 for 10,000: the jump after it is no drive any car makes.
      final estimate = _estimate([
        _at(31, 1000),
        _at(30, 10100),
        _at(0, 11000),
      ])!;

      expect(estimate.perDay, closeTo(30, 0.001));
    });

    test('a long day of driving is not mistaken for a typo', () {
      // 900 km between a morning and an evening reading.
      final estimate = _estimate([
        _at(30, 40000),
        OdometerSample(
          odometer: 40100,
          at: _now.subtract(const Duration(days: 10, hours: 12)),
        ),
        OdometerSample(
          odometer: 41000,
          at: _now.subtract(const Duration(days: 10)),
        ),
        _at(0, 41300),
      ])!;

      expect(estimate.latest.odometer, 41300);
      expect(estimate.perDay, closeTo(1300 / 30, 0.001));
    });

    test('a reading stamped in the future is ignored', () {
      // Another phone's clock is a week ahead.
      final estimate = _estimate([
        _at(100, 40000),
        _at(0, 43000),
        OdometerSample(odometer: 43100, at: _now.add(const Duration(days: 7))),
      ])!;

      expect(estimate.latest.odometer, 43000);
    });

    test('readings arrive in any order', () {
      final estimate = _estimate([_at(0, 43000), _at(100, 40000)])!;

      expect(estimate.perDay, closeTo(30, 0.001));
    });
  });

  group('projection', () {
    final estimate = MileageEstimate(
      perDay: 30,
      latest: OdometerSample(odometer: 43000, at: _now),
    );

    test('dateAt walks forward at the pace', () {
      expect(estimate.dateAt(43300), _now.add(const Duration(days: 10)));
    });

    test('a reading already passed was reached by the latest one', () {
      expect(estimate.dateAt(42000), _now);
    });

    test('odometerAt never goes below the latest reading', () {
      expect(estimate.odometerAt(_now.add(const Duration(days: 10))), 43300);
      expect(
        estimate.odometerAt(_now.subtract(const Duration(days: 5))),
        43000,
      );
    });
  });

  test('the horizon is 18 months', () {
    expect(
      MileageEstimator.withinHorizon(DateTime(2028, 6, 2, 12), _now),
      isTrue,
    );
    expect(MileageEstimator.withinHorizon(DateTime(2028, 6, 3), _now), isFalse);
  });
}
