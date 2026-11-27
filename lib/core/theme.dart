import 'package:flutter/material.dart';

/// The spacing scale. Every gap, padding and margin in new UI comes from here;
/// see docs/DESIGN.md.
class AppSpacing {
  AppSpacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

/// The three states a reminder can be in, as far as colour is concerned.
///
/// Status colour carries meaning only: it is never used for decoration, and it
/// always sits next to words that say the same thing.
enum StatusTone { ok, dueSoon, overdue }

/// A status colour pair: a tinted [background] for badges and a [foreground]
/// that reads on both that background and the plain surface.
class StatusColors {
  const StatusColors(this.background, this.foreground);

  final Color background;
  final Color foreground;

  /// The colours for [tone] in the current brightness.
  static StatusColors of(BuildContext context, StatusTone tone) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return forTone(tone, isDark: isDark);
  }

  static StatusColors forTone(StatusTone tone, {required bool isDark}) {
    switch (tone) {
      case StatusTone.overdue:
        return isDark
            ? const StatusColors(Color(0xFF5C1F1C), Color(0xFFFFB4AB))
            : const StatusColors(Color(0xFFFFDAD6), Color(0xFF8C1D18));
      case StatusTone.dueSoon:
        return isDark
            ? const StatusColors(Color(0xFF4A3609), Color(0xFFF5C86B))
            : const StatusColors(Color(0xFFFFEBC2), Color(0xFF6B4E00));
      case StatusTone.ok:
        return isDark
            ? const StatusColors(Color(0xFF17371F), Color(0xFF9FD5A8))
            : const StatusColors(Color(0xFFD7F2DB), Color(0xFF1B5E27));
    }
  }
}

class AppTextStyles {
  AppTextStyles._();

  static const TextStyle listTitle = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w600,
  );

  static const TextStyle listSubtitle = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w400,
  );

  static const TextStyle sectionHeader = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.5,
  );

  /// The one line a card leads with, e.g. "320 mi to oil change".
  static const TextStyle headline = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w600,
    height: 1.25,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle metricLarge = TextStyle(
    fontSize: 40,
    fontWeight: FontWeight.w700,
    fontFeatures: [FontFeature.tabularFigures()],
  );
}

class AppTheme {
  AppTheme._();

  static const Color _seedColor = Color(0xFF0F9C8E);

  static ThemeData light = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: ColorScheme.fromSeed(
      seedColor: _seedColor,
      brightness: Brightness.light,
    ),
  );

  static ThemeData dark = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: ColorScheme.fromSeed(
      seedColor: _seedColor,
      brightness: Brightness.dark,
    ),
  );
}
