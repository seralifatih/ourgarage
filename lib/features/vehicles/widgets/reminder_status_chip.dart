import 'package:flutter/material.dart';

import '../../../core/theme.dart';
import '../../reminders/reminder_engine.dart';
import '../../reminders/reminder_status_label.dart';

/// The status colour token for [urgency].
///
/// Due-now (inside a week) shares the overdue tone: it is the point where the
/// driver needs to act, which is what red means in this app.
StatusTone statusToneFor(ReminderUrgency urgency) {
  return switch (urgency) {
    ReminderUrgency.overdue || ReminderUrgency.dueNow => StatusTone.overdue,
    ReminderUrgency.dueSoon => StatusTone.dueSoon,
    ReminderUrgency.upToDate => StatusTone.ok,
  };
}

/// Compact badge summarising a vehicle's most urgent reminder.
///
/// Colour carries the same meaning as the text, never on its own — the label
/// always states the status in words for anyone who can't distinguish the hues.
class ReminderStatusChip extends StatelessWidget {
  const ReminderStatusChip({
    required this.status,
    required this.distanceUnit,
    super.key,
  });

  final ReminderStatus status;

  /// The vehicle's odometer unit, used when the chip counts down in distance.
  final String distanceUnit;

  @override
  Widget build(BuildContext context) {
    final palette = StatusColors.of(context, statusToneFor(status.urgency));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: palette.foreground,
        ),
      ),
    );
  }

  /// The chip's text, e.g. "Due now", "Due in 12 days", "Due in 300 km".
  ///
  /// Shares [ReminderStatusLabel] with the detail screen's reminder rows, so
  /// the same rule reads the same way wherever it appears.
  @visibleForTesting
  String get label {
    if (status.urgency == ReminderUrgency.upToDate) return 'Up to date';
    return ReminderStatusLabel.format(status, distanceUnit: distanceUnit);
  }
}
