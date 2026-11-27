import '../../core/theme.dart';
import 'reminder_engine.dart';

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
