import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/constants.dart';
import '../../../core/theme.dart';
import '../../../data/local/database.dart';
import '../../reminders/reminder_engine.dart';
import '../../reminders/reminder_status_label.dart';
import '../../reminders/reminder_status_tone.dart';
import '../vehicle_list_providers.dart';
import 'odometer_format.dart';

/// The card's headline: the most urgent reminder in one line.
///
/// "320 mi to oil change", "12 days to inspection / MOT", "Oil change due
/// today", "Oil change overdue by 40 mi", "Oil change due Mar 2027". With
/// nothing to remind about: "All up to date".
///
/// Picks the measure the same way [ReminderStatusLabel] does, so the card and
/// the detail screen never disagree about which threshold comes first.
String vehicleCardHeadline(UrgentReminder? urgent, {required String unit}) {
  const allClear = 'All up to date';
  if (urgent == null) return allClear;

  final status = urgent.status;
  final days = status.daysRemaining;
  final distance = status.distanceRemaining;
  final name = urgent.name;
  final inSentence = urgent.nameInSentence;
  // A distance-only rule with no reading to count from has no schedule yet.
  if (days == null && distance == null) return allClear;

  if (status.urgency == ReminderUrgency.overdue) {
    final byDays = days != null && days < 0;
    final byDistance = distance != null && distance < 0;
    final leadWithDays =
        byDays &&
        (!byDistance ||
            ReminderStatusLabel.overdueLeadsWithDays(days, distance));
    if (leadWithDays) return '$name overdue by ${_days(-days)}';
    if (byDistance) return '$name overdue by ${_distance(-distance, unit)}';
    return '$name due now';
  }

  if (ReminderStatusLabel.timeIsNearer(days, distance) && days != null) {
    if (days == 0) return '$name due today';
    if (days >= ReminderStatus.dueSoonDays && status.dueDate != null) {
      return '$name due ${DateFormat('MMM yyyy').format(status.dueDate!)}';
    }
    return '${_days(days)} to $inSentence';
  }

  if (distance != null) {
    if (distance == 0) return '$name due now';
    return '${_distance(distance, unit)} to $inSentence';
  }

  return allClear;
}

String _days(int count) => count == 1 ? '1 day' : '$count days';

String _distance(int value, String unit) => '${formatOdometer(value)} $unit';

/// One vehicle in the garage list.
///
/// Leads with what needs doing — the most urgent reminder — in the largest
/// type on the card. The odometer is supporting detail and sits small beside
/// the name.
class VehicleCard extends StatelessWidget {
  const VehicleCard({
    required this.vehicle,
    required this.urgent,
    required this.onTap,
    required this.onUpdateOdometer,
    this.now,
    super.key,
  });

  final Vehicle vehicle;

  /// Most urgent reminder for this vehicle, or null when it has no active
  /// rules — the card then reads "All up to date".
  final UrgentReminder? urgent;

  final VoidCallback onTap;
  final VoidCallback onUpdateOdometer;

  /// Injectable clock, so the staleness hint is testable.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtitle = describeVehicle(vehicle);
    final isStale = _odometerIsStale(now ?? DateTime.now());

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(vehicle.nickname, style: AppTextStyles.listTitle),
                        if (subtitle != null)
                          Text(
                            subtitle,
                            style: AppTextStyles.listSubtitle.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Text(
                    '${formatOdometer(vehicle.odometer)} '
                    '${vehicle.odometerUnit}',
                    maxLines: 1,
                    softWrap: false,
                    style: AppTextStyles.listSubtitle.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              _ReminderHeadline(urgent: urgent, unit: vehicle.odometerUnit),
              if (isStale) ...[
                const SizedBox(height: AppSpacing.sm),
                _StaleOdometerHint(onTap: onUpdateOdometer),
              ],
            ],
          ),
        ),
      ),
    );
  }

  bool _odometerIsStale(DateTime asOf) {
    final updatedAt = vehicle.odometerUpdatedAt;
    // A vehicle whose odometer was never recorded isn't stale — there is
    // nothing to be out of date yet.
    if (updatedAt == null) return false;

    return asOf.difference(updatedAt).inDays >=
        AppConstants.odometerNudgeIntervalDays;
  }
}

/// The most urgent reminder, set large, with a status dot.
///
/// Only a reminder that needs attention takes a status colour on its text;
/// an up-to-date one stays neutral, with green on the dot alone.
class _ReminderHeadline extends StatelessWidget {
  const _ReminderHeadline({required this.urgent, required this.unit});

  final UrgentReminder? urgent;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final urgency = urgent?.status.urgency ?? ReminderUrgency.upToDate;
    final tone = statusToneFor(urgency);
    final colors = StatusColors.of(context, tone);
    final textColor = tone == StatusTone.ok
        ? theme.colorScheme.onSurface
        : colors.foreground;

    const style = AppTextStyles.headline;
    // One line's height, so the dot sits on the first line when the
    // headline wraps.
    final lineHeight =
        MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: lineHeight,
          child: Center(
            child: Container(
              width: AppSpacing.sm,
              height: AppSpacing.sm,
              decoration: BoxDecoration(
                color: colors.foreground,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            vehicleCardHeadline(urgent, unit: unit),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: style.copyWith(color: textColor),
          ),
        ),
      ],
    );
  }
}

class _StaleOdometerHint extends StatelessWidget {
  const _StaleOdometerHint({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        // Keeps the tap target comfortable without visually detaching the hint.
        padding: const EdgeInsets.symmetric(
          vertical: AppSpacing.xs,
          horizontal: AppSpacing.xs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.info_outline,
              size: 16,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: AppSpacing.sm),
            Flexible(
              child: Text(
                'Odometer may be out of date',
                style: AppTextStyles.listSubtitle.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
