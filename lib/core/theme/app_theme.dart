import 'package:flutter/material.dart';

class AppTheme {
  static ThemeData get lightTheme => _theme(Brightness.light);

  static ThemeData get darkTheme => _theme(Brightness.dark);

  /// Snackbar backgrounds for outcomes. Dark enough for the white text set in
  /// [SnackBarThemeData] below, in both themes.
  static const Color successContainer = Color(0xFF2E7D32);
  static const Color warningContainer = Color(0xFFB45309);
  static const Color errorContainer = Color(0xFFC62828);

  /// Green for small "it worked" icons, readable on the current surface.
  static Color success(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF81C784)
      : successContainer;

  static ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: Colors.blue,
      brightness: brightness,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      dividerColor: scheme.outlineVariant,
      // One snackbar look in both themes, so the coloured variants above
      // keep their contrast.
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: Color(0xFF323232),
        contentTextStyle: TextStyle(color: Colors.white),
        actionTextColor: Color(0xFF90CAF9),
      ),
    );
  }
}
