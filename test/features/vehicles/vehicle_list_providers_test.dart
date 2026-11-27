import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/core/theme.dart';
import 'package:ourgarage/data/local/database.dart';
import 'package:ourgarage/features/reminders/reminder_engine.dart';
import 'package:ourgarage/features/reminders/reminder_status_tone.dart';
import 'package:ourgarage/features/vehicles/vehicle_list_providers.dart';

final _now = DateTime(2026, 6, 1);

Vehicle _vehicle({int odometer = 10000}) => Vehicle(
  id: 'v1',
  nickname: 'Blue Civic',
  odometer: odometer,
  odometerUnit: 'mi',
  odometerUpdatedAt: _now,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

ReminderRule _rule(
  String id, {
  String type = 'oilChange',
  String? customLabel,
  int? intervalMonths,
  int? intervalDistance,
  DateTime? lastDoneAt,
  int? lastDoneOdometer,
}) => ReminderRule(
  id: id,
  vehicleId: 'v1',
  type: type,
  customTypeLabel: customLabel,
  intervalMonths: intervalMonths,
  intervalDistance: intervalDistance,
  lastDoneAt: lastDoneAt,
  lastDoneOdometer: lastDoneOdometer,
  isActive: true,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

void main() {
  group('mostUrgentReminder', () {
    test('is null for a vehicle with no rules', () {
      expect(mostUrgentReminder(const [], _vehicle(), _now), isNull);
    });

    test('picks the worse bucket and carries its name', () {
      final urgent = mostUrgentReminder(
        [
          // Due in ~4 months: up to date.
          _rule(
            'inspection',
            type: 'inspection',
            intervalMonths: 12,
            lastDoneAt: DateTime(2025, 10, 1),
          ),
          // 320 mi left: due soon.
          _rule('oil', intervalDistance: 5000, lastDoneOdometer: 5320),
        ],
        _vehicle(),
        _now,
      )!;

      expect(urgent.status.urgency, ReminderUrgency.dueSoon);
      expect(urgent.status.distanceRemaining, 320);
      expect(urgent.name, 'Oil change');
      expect(urgent.nameInSentence, 'oil change');
    });

    test('within a bucket, the one closer to due wins', () {
      final urgent = mostUrgentReminder(
        [
          _rule(
            'far',
            type: 'brakes',
            intervalDistance: 5000,
            lastDoneOdometer: 5450,
          ),
          _rule(
            'near',
            type: 'batteryCheck',
            intervalDistance: 5000,
            lastDoneOdometer: 5300,
          ),
        ],
        _vehicle(),
        _now,
      )!;

      expect(urgent.name, 'Battery');
      expect(urgent.nameInSentence, 'battery');
    });
  });

  group('statusToneFor', () {
    test('maps each urgency to its token', () {
      expect(statusToneFor(ReminderUrgency.overdue), StatusTone.overdue);
      expect(statusToneFor(ReminderUrgency.dueNow), StatusTone.overdue);
      expect(statusToneFor(ReminderUrgency.dueSoon), StatusTone.dueSoon);
      expect(statusToneFor(ReminderUrgency.upToDate), StatusTone.ok);
    });
  });
}
