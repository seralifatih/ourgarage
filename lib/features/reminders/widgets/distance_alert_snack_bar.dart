import 'package:flutter/material.dart';

import '../distance_alert_planner.dart';

/// Tells whoever just entered a reading which distance reminders it brought
/// close to due or past it. Shows nothing for an empty list.
///
/// One line, like every snack bar in the app: the alert itself when there is
/// one, a count when there are several (the garage list says which).
void showDistanceAlertSnackBar(
  ScaffoldMessengerState messenger,
  List<DistanceAlert> alerts,
) {
  if (alerts.isEmpty) return;
  final text = alerts.length == 1
      ? alerts.single.message
      : '${alerts.length} reminders need attention';
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
