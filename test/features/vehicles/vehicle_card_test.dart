import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ourgarage/data/local/database.dart';
import 'package:ourgarage/features/reminders/reminder_engine.dart';
import 'package:ourgarage/features/vehicles/vehicle_list_providers.dart';
import 'package:ourgarage/core/theme.dart';
import 'package:ourgarage/features/vehicles/widgets/vehicle_card.dart';

Vehicle _vehicle({
  String nickname = 'Blue Civic',
  String? make,
  String? model,
  int? year,
  int odometer = 12500,
  String unit = 'km',
  DateTime? odometerUpdatedAt,
}) {
  final now = DateTime(2026, 6, 1);
  return Vehicle(
    id: 'v1',
    nickname: nickname,
    make: make,
    model: model,
    year: year,
    odometer: odometer,
    odometerUnit: unit,
    odometerUpdatedAt: odometerUpdatedAt,
    createdAt: now,
    updatedAt: now,
  );
}

Future<void> _pumpCard(
  WidgetTester tester, {
  required Vehicle vehicle,
  UrgentReminder? urgent,
  DateTime? now,
  VoidCallback? onTap,
  VoidCallback? onUpdateOdometer,
}) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: VehicleCard(
          vehicle: vehicle,
          urgent: urgent,
          now: now ?? DateTime(2026, 6, 1),
          onTap: onTap ?? () {},
          onUpdateOdometer: onUpdateOdometer ?? () {},
        ),
      ),
    ),
  );
}

void main() {
  group('subtitle', () {
    testWidgets('shows make, model and year on one line', (tester) async {
      await _pumpCard(
        tester,
        vehicle: _vehicle(make: 'Honda', model: 'Civic', year: 2019),
      );

      expect(find.text('Honda Civic 2019'), findsOneWidget);
    });

    testWidgets('omits the line entirely when all three are null', (
      tester,
    ) async {
      await _pumpCard(tester, vehicle: _vehicle());

      expect(find.text('Blue Civic'), findsOneWidget);
      // Only the nickname and the odometer readout carry text.
      expect(find.textContaining('null'), findsNothing);
    });

    testWidgets('drops just the missing parts', (tester) async {
      await _pumpCard(tester, vehicle: _vehicle(make: 'Honda', year: 2019));

      expect(find.text('Honda 2019'), findsOneWidget);
    });
  });

  group('odometer readout', () {
    testWidgets('groups thousands and shows the unit on one small line', (
      tester,
    ) async {
      await _pumpCard(tester, vehicle: _vehicle(odometer: 128500, unit: 'mi'));

      expect(find.text('128,500 mi'), findsOneWidget);
    });

    testWidgets('leaves short readings ungrouped', (tester) async {
      await _pumpCard(tester, vehicle: _vehicle(odometer: 940));

      expect(find.text('940 km'), findsOneWidget);
    });
  });

  group('headline', () {
    UrgentReminder oil(ReminderStatus status) =>
        UrgentReminder.forRule(status: status, type: 'oilChange');

    testWidgets('reads "All up to date" with no active rules', (tester) async {
      await _pumpCard(tester, vehicle: _vehicle());

      expect(find.text('All up to date'), findsOneWidget);
    });

    testWidgets('leads with the distance to the most urgent reminder', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        vehicle: _vehicle(unit: 'mi'),
        urgent: oil(
          const ReminderStatus(
            odometerStale: false,
            urgency: ReminderUrgency.dueSoon,
            distanceRemaining: 320,
          ),
        ),
      );

      expect(find.text('320 mi to oil change'), findsOneWidget);
    });

    testWidgets('is the most prominent text on the card', (tester) async {
      await _pumpCard(
        tester,
        vehicle: _vehicle(make: 'Honda', model: 'Civic', odometer: 128500),
        urgent: oil(
          const ReminderStatus(
            odometerStale: false,
            urgency: ReminderUrgency.dueSoon,
            distanceRemaining: 320,
          ),
        ),
      );

      double size(String text) =>
          tester.widget<Text>(find.text(text)).style!.fontSize!;
      final headline = size('320 km to oil change');
      expect(headline, greaterThan(size('Blue Civic')));
      expect(headline, greaterThan(size('Honda Civic')));
      expect(headline, greaterThan(size('128,500 km')));
    });

    testWidgets('colours an overdue headline with the overdue token', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        vehicle: _vehicle(),
        urgent: oil(
          const ReminderStatus(
            odometerStale: false,
            urgency: ReminderUrgency.overdue,
            daysRemaining: -3,
          ),
        ),
      );

      final text = tester.widget<Text>(
        find.text('Oil change overdue by 3 days'),
      );
      expect(
        text.style!.color,
        StatusColors.forTone(StatusTone.overdue, isDark: false).foreground,
      );
    });

    testWidgets('keeps an up-to-date headline neutral', (tester) async {
      await _pumpCard(tester, vehicle: _vehicle());

      final context = tester.element(find.text('All up to date'));
      final text = tester.widget<Text>(find.text('All up to date'));
      expect(text.style!.color, Theme.of(context).colorScheme.onSurface);
    });
  });

  group('vehicleCardHeadline', () {
    String headline(
      ReminderStatus status, {
      String type = 'oilChange',
      String? custom,
      String unit = 'mi',
    }) {
      return vehicleCardHeadline(
        UrgentReminder.forRule(status: status, type: type, customLabel: custom),
        unit: unit,
      );
    }

    test('counts down in days when time binds first', () {
      expect(
        headline(
          const ReminderStatus(
            odometerStale: false,
            urgency: ReminderUrgency.dueSoon,
            daysRemaining: 12,
            distanceRemaining: 5000,
          ),
          type: 'inspection',
        ),
        '12 days to inspection / MOT',
      );
    });

    test('groups large distances', () {
      expect(
        headline(
          const ReminderStatus(
            odometerStale: false,
            urgency: ReminderUrgency.upToDate,
            distanceRemaining: 4800,
          ),
        ),
        '4,800 mi to oil change',
      );
    });

    test('names the month when the due date is far off', () {
      expect(
        headline(
          ReminderStatus(
            odometerStale: false,
            urgency: ReminderUrgency.upToDate,
            daysRemaining: 120,
            dueDate: DateTime(2027, 3, 1),
          ),
        ),
        'Oil change due Mar 2027',
      );
    });

    test('due today', () {
      expect(
        headline(
          const ReminderStatus(
            odometerStale: false,
            urgency: ReminderUrgency.dueNow,
            daysRemaining: 0,
          ),
        ),
        'Oil change due today',
      );
    });

    test('overdue by distance', () {
      expect(
        headline(
          const ReminderStatus(
            odometerStale: false,
            urgency: ReminderUrgency.overdue,
            distanceRemaining: -1340,
          ),
        ),
        'Oil change overdue by 1,340 mi',
      );
    });

    test('overdue by both leads with the further-past measure', () {
      expect(
        headline(
          const ReminderStatus(
            odometerStale: false,
            urgency: ReminderUrgency.overdue,
            daysRemaining: -2,
            distanceRemaining: -400,
          ),
        ),
        'Oil change overdue by 400 mi',
      );
    });

    test('an empty custom name falls back to "Custom"', () {
      expect(
        headline(
          const ReminderStatus(
            odometerStale: false,
            urgency: ReminderUrgency.overdue,
            daysRemaining: -1,
          ),
          type: 'custom',
          custom: '  ',
        ),
        'Custom overdue by 1 day',
      );
    });

    test('overdue by both leads with days when they are further past', () {
      expect(
        headline(
          const ReminderStatus(
            odometerStale: false,
            urgency: ReminderUrgency.overdue,
            daysRemaining: -20,
            distanceRemaining: -50,
          ),
        ),
        'Oil change overdue by 20 days',
      );
    });

    test('keeps a custom name exactly as typed', () {
      expect(
        headline(
          const ReminderStatus(
            odometerStale: false,
            urgency: ReminderUrgency.dueSoon,
            distanceRemaining: 300,
          ),
          type: 'custom',
          custom: 'BMW coolant',
        ),
        '300 mi to BMW coolant',
      );
    });

    test('a rule with no schedule yet reads as all up to date', () {
      expect(
        headline(
          const ReminderStatus(
            odometerStale: true,
            urgency: ReminderUrgency.upToDate,
          ),
        ),
        'All up to date',
      );
    });
  });

  group('stale odometer hint', () {
    testWidgets('appears once the reading is 30 days old', (tester) async {
      await _pumpCard(
        tester,
        vehicle: _vehicle(odometerUpdatedAt: DateTime(2026, 5, 1)),
        now: DateTime(2026, 6, 1),
      );

      expect(find.text('Odometer may be out of date'), findsOneWidget);
    });

    testWidgets('stays hidden for a recent reading', (tester) async {
      await _pumpCard(
        tester,
        vehicle: _vehicle(odometerUpdatedAt: DateTime(2026, 5, 20)),
        now: DateTime(2026, 6, 1),
      );

      expect(find.text('Odometer may be out of date'), findsNothing);
    });

    testWidgets('stays hidden when the odometer was never recorded', (
      tester,
    ) async {
      await _pumpCard(tester, vehicle: _vehicle());

      expect(find.text('Odometer may be out of date'), findsNothing);
    });

    testWidgets('tapping it opens the odometer flow, not the card', (
      tester,
    ) async {
      var cardTaps = 0;
      var odometerTaps = 0;

      await _pumpCard(
        tester,
        vehicle: _vehicle(odometerUpdatedAt: DateTime(2026, 1, 1)),
        now: DateTime(2026, 6, 1),
        onTap: () => cardTaps++,
        onUpdateOdometer: () => odometerTaps++,
      );

      await tester.tap(find.text('Odometer may be out of date'));
      await tester.pump();

      expect(odometerTaps, 1);
      expect(cardTaps, 0);
    });
  });

  testWidgets('tapping the card navigates', (tester) async {
    var taps = 0;
    await _pumpCard(tester, vehicle: _vehicle(), onTap: () => taps++);

    await tester.tap(find.text('Blue Civic'));
    await tester.pump();

    expect(taps, 1);
  });
}
