import 'package:flutter/material.dart';

/// Application theme — modern, clean design.
class AppTheme {
  AppTheme._();

  // Brand colors
  static const Color primaryColor = Color(0xFF1565C0);
  static const Color primaryLight = Color(0xFF42A5F5);
  static const Color primaryDark = Color(0xFF0D47A1);
  static const Color accentColor = Color(0xFF00BFA5);
  static const Color errorColor = Color(0xFFE53935);
  static const Color warningColor = Color(0xFFFFA726);
  static const Color successColor = Color(0xFF43A047);

  // Status colors
  static const Color pendingColor = Color(0xFFFFA726);
  static const Color acceptedColor = Color(0xFF42A5F5);
  static const Color onTheWayColor = Color(0xFF7E57C2);
  static const Color pickedUpColor = Color(0xFF26A69A);
  static const Color completedColor = Color(0xFF43A047);

  static Color statusColor(String status) {
    switch (status) {
      case 'PENDING':
        return pendingColor;
      case 'ACCEPTED':
        return acceptedColor;
      case 'ON_THE_WAY':
        return onTheWayColor;
      case 'PICKED_UP':
        return pickedUpColor;
      case 'COMPLETED':
        return completedColor;
      default:
        return Colors.grey;
    }
  }

  static ThemeData get lightTheme {
    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: primaryColor,
        brightness: Brightness.light,
      ),
      appBarTheme: const AppBarTheme(
        centerTitle: true,
        elevation: 0,
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
      ),
      cardTheme: CardThemeData(
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
      ),
    );
  }
}
