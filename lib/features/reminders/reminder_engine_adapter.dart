import '../../data/local/database.dart';
import 'reminder_engine.dart';

/// Bridges drift rows into [ReminderEngine]'s plain inputs.
///
/// The engine deliberately knows nothing about the database; this is the one
/// place that translates, so the mapping can't drift between call sites.
extension ReminderRuleEngineInput on ReminderRule {
  /// This rule as engine input.
  ///
  /// The distance interval counts from [lastDoneOdometer] once the rule has
  /// been done, and from the reading stored when it was created until then.
  ReminderRuleInput toEngineInput() {
    return ReminderRuleInput(
      createdAt: createdAt,
      intervalMonths: intervalMonths,
      intervalDistance: intervalDistance,
      lastDoneAt: lastDoneAt,
      distanceBaseline: lastDoneOdometer ?? distanceBaseline,
    );
  }
}

/// Bridges a vehicle row into the engine's context.
extension VehicleEngineContext on Vehicle {
  VehicleReminderContext toEngineContext() {
    return VehicleReminderContext(
      odometer: odometer,
      odometerUpdatedAt: odometerUpdatedAt,
    );
  }
}
