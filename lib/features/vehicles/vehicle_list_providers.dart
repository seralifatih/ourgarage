import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/database.dart';
import '../../data/models/service_type.dart';
import '../../data/repositories/stream_providers.dart';
import '../reminders/reminder_engine.dart';
import '../reminders/reminder_engine_adapter.dart';

/// A vehicle's most urgent reminder: its status and what it is called.
class UrgentReminder {
  const UrgentReminder({
    required this.status,
    required this.name,
    required this.nameInSentence,
  });

  /// Builds the names from a stored rule type and optional custom label.
  ///
  /// Built-in names are common nouns, so mid-sentence they start lower case
  /// ("320 mi to oil change"). A custom name is the user's own words and is
  /// left exactly as typed.
  factory UrgentReminder.forRule({
    required ReminderStatus status,
    required String type,
    String? customLabel,
  }) {
    final serviceType = ServiceType.fromName(type);
    if (serviceType == ServiceType.custom) {
      final typed = customLabel?.trim() ?? '';
      final name = typed.isEmpty ? serviceType.label : typed;
      return UrgentReminder(status: status, name: name, nameInSentence: name);
    }
    final label = serviceType.label;
    return UrgentReminder(
      status: status,
      name: label,
      nameInSentence: label[0].toLowerCase() + label.substring(1),
    );
  }

  final ReminderStatus status;

  /// The name as it reads at the start of a sentence: "Oil change".
  final String name;

  /// The name as it reads mid-sentence: "oil change".
  final String nameInSentence;
}

/// A vehicle paired with its most urgent active reminder.
class VehicleListEntry {
  const VehicleListEntry({required this.vehicle, this.urgent});

  final Vehicle vehicle;

  /// Null when the vehicle has no active reminder rules — the card then reads
  /// "All up to date".
  final UrgentReminder? urgent;
}

/// The home screen's data: every vehicle, each with its most urgent reminder.
///
/// Rules are fetched once for all vehicles and grouped in memory rather than
/// opening a stream per card, so adding vehicles doesn't multiply subscriptions.
/// The result is a plain [AsyncValue] combination: it stays loading until both
/// sources have produced a value, and surfaces whichever errors first.
final vehicleListProvider =
    Provider.autoDispose<AsyncValue<List<VehicleListEntry>>>((ref) {
      final vehicles = ref.watch(vehiclesStreamProvider);
      final rules = ref.watch(activeReminderRulesStreamProvider);

      return vehicles.when(
        loading: () => const AsyncValue.loading(),
        error: AsyncValue.error,
        data: (vehicleList) => rules.when(
          loading: () => const AsyncValue.loading(),
          error: AsyncValue.error,
          data: (ruleList) {
            final now = DateTime.now();
            // The engine has no notion of active or deleted, so rules are filtered
            // here before they reach it.
            final byVehicle = <String, List<ReminderRule>>{};
            for (final rule in ruleList) {
              if (!rule.isActive || rule.deletedAt != null) continue;
              byVehicle.putIfAbsent(rule.vehicleId, () => []).add(rule);
            }

            return AsyncValue.data([
              for (final vehicle in vehicleList)
                VehicleListEntry(
                  vehicle: vehicle,
                  urgent: mostUrgentReminder(
                    byVehicle[vehicle.id] ?? const [],
                    vehicle,
                    now,
                  ),
                ),
            ]);
          },
        ),
      );
    });

/// The most urgent of [rules] for [vehicle], or null when there are none.
///
/// [rules] are already filtered to active, undeleted ones.
@visibleForTesting
UrgentReminder? mostUrgentReminder(
  List<ReminderRule> rules,
  Vehicle vehicle,
  DateTime now,
) {
  final context = vehicle.toEngineContext();
  UrgentReminder? best;

  for (final rule in rules) {
    final status = ReminderEngine.compute(
      rule: rule.toEngineInput(),
      vehicle: context,
      now: now,
    );
    if (best == null || ReminderEngine.isMoreUrgent(status, best.status)) {
      best = UrgentReminder.forRule(
        status: status,
        type: rule.type,
        customLabel: rule.customTypeLabel,
      );
    }
  }

  return best;
}
