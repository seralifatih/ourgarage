import 'package:flutter/material.dart';

import 'odometer_format.dart';

/// A reading lower than the vehicle's current one, waiting for confirmation.
class OdometerCorrection {
  const OdometerCorrection({
    required this.value,
    required this.current,
    required this.unit,
    this.nickname,
  });

  /// The lower reading the user entered.
  final int value;

  /// The reading stored now.
  final int current;

  final String unit;

  /// Names the vehicle when several are being corrected at once.
  final String? nickname;
}

/// Asks before saving readings lower than the current ones.
///
/// Odometers don't run backwards, so a lower value is either a typo now or
/// the correction of an earlier one. Without this path an over-entered
/// reading (1285000 for 128500) could never be undone. Saving it also clamps
/// reminders that counted from the typo (`VehicleDao.updateOdometer`), which
/// the copy says. Returns true only on an explicit yes.
Future<bool> confirmOdometerCorrection(
  BuildContext context,
  List<OdometerCorrection> corrections,
) async {
  assert(corrections.isNotEmpty);
  final single = corrections.length == 1;

  String reading(int value, String unit) => '${formatOdometer(value)} $unit';

  final String lead;
  if (single) {
    final c = corrections.single;
    final name = c.nickname == null ? '' : '${c.nickname}: ';
    lead =
        '$name${reading(c.value, c.unit)} is lower than the current reading, '
        '${reading(c.current, c.unit)}.';
  } else {
    lead = [
      'These are lower than the current readings:',
      '',
      for (final c in corrections)
        '${c.nickname ?? 'Vehicle'}: ${reading(c.value, c.unit)} '
            '(now ${reading(c.current, c.unit)})',
    ].join('\n');
  }

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(single ? 'Correct a typo?' : 'Correct these readings?'),
      content: Text(
        '$lead\n\n'
        'Odometers only go up, so only do this to fix '
        '${single ? 'a reading that was' : 'readings that were'} entered '
        'wrong. Distance reminders that counted from a higher reading will '
        'count from '
        '${single ? reading(corrections.single.value, corrections.single.unit) : 'the corrected one'} '
        "instead. Service history isn't changed.",
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(single ? 'Correct reading' : 'Correct readings'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
