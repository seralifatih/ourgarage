/// Estimates when a car will reach a reading, from the readings it has had.
///
/// Pure Dart. The app only learns the odometer when someone enters it, so a
/// distance reminder can't know on its own when it comes due. With enough
/// history, the pace a car has been driven at gives a date worth a reminder
/// to check, which is all it is used for: the notification says it is an
/// estimate and asks for a fresh reading.
library;

/// One odometer reading.
class OdometerSample {
  const OdometerSample({required this.odometer, required this.at});

  final int odometer;
  final DateTime at;
}

/// A car's recent pace, anchored at its latest reading.
class MileageEstimate {
  const MileageEstimate({required this.perDay, required this.latest});

  /// Distance per day, in the vehicle's own unit. Always positive.
  final double perDay;

  /// The reading the projection runs forward from.
  final OdometerSample latest;

  /// When the car reaches [odometer] at this pace. A reading it has already
  /// passed was reached by [latest] at the latest.
  DateTime dateAt(int odometer) {
    final ahead = odometer - latest.odometer;
    if (ahead <= 0) return latest.at;
    final seconds = (ahead / perDay * Duration.secondsPerDay).round();
    return latest.at.add(Duration(seconds: seconds));
  }

  /// The reading expected at [moment], never below [latest].
  int odometerAt(DateTime moment) {
    final seconds = moment.difference(latest.at).inSeconds;
    if (seconds <= 0) return latest.odometer;
    return latest.odometer +
        (perDay * seconds / Duration.secondsPerDay).round();
  }
}

abstract final class MileageEstimator {
  /// Only readings this recent count: driving habits change.
  static const int windowDays = 365;

  static const int minReadings = 2;

  /// Readings closer together than this say too little about a pace: two
  /// taken the same week could be a road trip.
  static const int minSpanDays = 14;

  /// Estimates further out than this are too uncertain to act on.
  static const int maxHorizonMonths = 18;

  /// More than this between two readings, per day, is a typo, not driving.
  /// Generous for either unit: a long day at motorway speed is about 1,000.
  static const int maxPerDay = 1500;

  /// The pace from [samples] as of [now], or null when they can't support
  /// one: too few, too close together, or showing no distance driven.
  ///
  /// A reading lower than one before it is a corrected typo: everything
  /// before the correction is dropped, since the typo may be among it.
  static MileageEstimate? estimate(
    Iterable<OdometerSample> samples, {
    required DateTime now,
  }) {
    final since = now.subtract(const Duration(days: windowDays));
    // A reading stamped well ahead of now comes from a clock that is wrong;
    // as the latest it would skew everything after it.
    final until = now.add(const Duration(days: 1));
    final recent =
        samples
            .where((s) => !s.at.isBefore(since) && !s.at.isAfter(until))
            .toList()
          ..sort((a, b) {
            final byTime = a.at.compareTo(b.at);
            return byTime != 0 ? byTime : a.odometer.compareTo(b.odometer);
          });

    // Start over at every break in the history: a reading lower than the one
    // before (a corrected typo), or a jump no car drives (a typo too low
    // before it, or too high and not yet corrected). History is never
    // edited, so a bad reading has to be stepped over rather than trusted
    // for a year. Gaps shorter than a day count as a day, so two readings
    // taken hours apart on a long drive don't look impossible.
    var start = 0;
    for (var i = 1; i < recent.length; i++) {
      final driven = recent[i].odometer - recent[i - 1].odometer;
      final days =
          recent[i].at.difference(recent[i - 1].at).inSeconds /
          Duration.secondsPerDay;
      final perDay = driven / (days < 1 ? 1 : days);
      if (driven < 0 || perDay > maxPerDay) start = i;
    }
    final usable = recent.sublist(start);
    if (usable.length < minReadings) return null;

    final first = usable.first;
    final latest = usable.last;
    final span = latest.at.difference(first.at);
    if (span < const Duration(days: minSpanDays)) return null;

    final driven = latest.odometer - first.odometer;
    if (driven <= 0) return null;

    return MileageEstimate(
      perDay: driven / (span.inSeconds / Duration.secondsPerDay),
      latest: latest,
    );
  }

  /// Whether [date] is close enough to [now] to plan a reminder for.
  /// By day: anything on the last day counts.
  static bool withinHorizon(DateTime date, DateTime now) {
    final dayAfter = DateTime(
      now.year,
      now.month + maxHorizonMonths,
      now.day + 1,
    );
    return date.isBefore(dayAfter);
  }
}
