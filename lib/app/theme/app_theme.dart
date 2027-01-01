import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Application theme (redesign, phase 1).
///
/// Colors follow the company logo palette and the Sealpak brand orange.
/// Rules used everywhere:
///  * [brandOrange] is the brand fill (AppBar, main buttons). Text on it is
///    always dark ([ink]) because white on #FF8203 is too low-contrast.
///  * [primaryColor] is the text-safe deep orange: use it for icons, links and
///    small colored text on white, or as a fill with white text.
///  * Status is never shown by color alone: pair it with an icon and a label.
///
/// All previous constant names are kept so existing screens keep compiling.
class AppTheme {
  AppTheme._();

  // ---- Brand ----
  /// Brand primary fill (AppBar, main buttons). Text on it stays dark [ink]
  /// because white on this amber-orange is too low-contrast.
  static const Color brandOrange = Color(0xFFF97316);

  /// Text-safe deep orange (>= 4.5:1 on white, also OK with white text on it).
  static const Color primaryColor = Color(0xFFB34700);
  static const Color primaryLight = Color(0xFFFFB37A);
  static const Color primaryDark = Color(0xFF7A2F00);
  static const Color primarySoft = Color(0xFFFFEBD6); // tinted backgrounds

  // ---- Logo palette ----
  static const Color logoRed = Color(0xFFED1D26);
  static const Color logoRedDark = Color(0xFF980F17);
  static const Color logoYellow = Color(0xFFFFF301);
  static const Color logoBlue = Color(0xFF2A81C5);
  static const Color logoTeal = Color(0xFF2B84A8);
  static const Color logoGreen = Color(0xFF2F9A2D);
  static const Color logoGreenDark = Color(0xFF2E792E);
  static const Color logoOlive = Color(0xFF958F02);
  static const Color logoLime = Color(0xFFC0E050);
  static const Color logoAmber = Color(0xFFFEA219);

  // ---- Neutrals ----
  static const Color ink = Color(0xFF241400); // text on orange / main text
  static const Color textMuted = Color(0xFF5F5648);
  static const Color background = Color(0xFFFAF7F2);
  static const Color outline = Color(0xFFE3DCD0);
  /// Soft yellow highlight (e.g. admin note box), built from the logo yellow.
  static const Color highlightSoft = Color(0xFFFFFBCC);

  // ---- Semantic ----
  static const Color accentColor = logoBlue;
  static const Color errorColor = logoRed;
  static const Color errorText = logoRedDark;
  static const Color warningColor = logoAmber;
  static const Color successColor = logoGreen;

  // Semantic tints for banners/cards (background + readable foreground).
  static const Color successSoft = Color(0xFFE8F5E4);
  static const Color successFg = logoGreenDark;
  static const Color warningSoft = Color(0xFFFFF1D6);
  static const Color warningFg = Color(0xFF8A5600);
  static const Color infoSoft = Color(0xFFE3F0FA);
  static const Color infoFg = Color(0xFF1B5E8C);
  static const Color dangerSoft = Color(0xFFFDE7E8);
  static const Color dangerFg = logoRedDark;

  // ---- Status colors (fills / icons) ----
  static const Color pendingColor = logoAmber;
  static const Color acceptedColor = logoBlue;
  static const Color onTheWayColor = brandOrange;
  static const Color pickedUpColor = logoTeal;
  static const Color completedColor = logoGreen;

  // ---- Status colors (text-safe, >= 4.5:1 on white) ----
  static const Color pendingText = Color(0xFF8A5600);
  static const Color acceptedText = Color(0xFF1B6AA6);
  static const Color onTheWayText = Color(0xFFB85600);
  static const Color pickedUpText = Color(0xFF1D6A88);
  static const Color completedText = logoGreenDark;

  static Color statusColor(String status) {
    switch (status) {
      case 'PENDING':
        return pendingText;
      case 'ACCEPTED':
        return acceptedText;
      case 'ON_THE_WAY':
        return onTheWayText;
      case 'PICKED_UP':
        return pickedUpText;
      case 'COMPLETED':
        return completedText;
      default:
        return Colors.grey;
    }
  }

  /// Icon that always accompanies a status so color is never the only cue.
  static IconData statusIcon(String status) {
    switch (status) {
      case 'PENDING':
        return Icons.hourglass_top_rounded;
      case 'ACCEPTED':
        return Icons.thumb_up_alt_outlined;
      case 'ON_THE_WAY':
        return Icons.local_shipping_outlined;
      case 'PICKED_UP':
        return Icons.inventory_2_outlined;
      case 'COMPLETED':
        return Icons.check_circle_outline;
      default:
        return Icons.help_outline;
    }
  }

  // ---- Type scale ----
  // Five sizes only. Use these instead of ad-hoc fontSize literals.
  static const double typeMeta = 12; // timestamps, helper text
  static const double typeBody = 14; // regular body, labels
  static const double typeBodyLg = 16; // card titles, buttons, inputs
  static const double typeTitle = 20; // page/app titles
  static const double typeDisplay = 24; // big numbers, hero titles

  // ---- Spacing / shape scale ----
  static const double space4 = 4;
  static const double space8 = 8;
  static const double space12 = 12;
  static const double space16 = 16;
  static const double space24 = 24;
  static const double radiusM = 12;
  static const double radiusL = 16;

  /// Minimum comfortable touch target (Material: 48dp).
  static const double minTouch = 48;
  static const double buttonHeight = 56;

  // ---- Micro interaction timings ----
  static const Duration motionFast = Duration(milliseconds: 120);
  static const Duration motionNormal = Duration(milliseconds: 220);

  static ThemeData get lightTheme {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: brandOrange,
          brightness: Brightness.light,
        ).copyWith(
          primary: brandOrange,
          onPrimary: ink,
          primaryContainer: primarySoft,
          onPrimaryContainer: const Color(0xFF4A2500),
          secondary: logoBlue,
          onSecondary: Colors.white,
          tertiary: logoGreen,
          error: logoRed,
          onError: Colors.white,
          errorContainer: const Color(0xFFFFE1E2),
          onErrorContainer: logoRedDark,
          surface: Colors.white,
          onSurface: ink,
          onSurfaceVariant: textMuted,
          outline: const Color(0xFF8C8272),
          outlineVariant: outline,
        );

    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusM),
    );
    const buttonText = TextStyle(fontSize: 16, fontWeight: FontWeight.w700);

    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(radiusM),
      borderSide: BorderSide(color: c, width: w),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      textTheme: const TextTheme(
        // Type scale: 24 / 20 / 16 / 14 / 12.
        headlineSmall: TextStyle(fontSize: typeDisplay, fontWeight: FontWeight.w800),
        titleLarge: TextStyle(fontSize: typeTitle, fontWeight: FontWeight.w700),
        titleMedium: TextStyle(fontSize: typeBodyLg, fontWeight: FontWeight.w700),
        titleSmall: TextStyle(fontSize: typeBodyLg, fontWeight: FontWeight.w700),
        bodyLarge: TextStyle(fontSize: typeBodyLg, height: 1.35),
        bodyMedium: TextStyle(fontSize: typeBody, height: 1.35),
        bodySmall: TextStyle(fontSize: typeMeta, height: 1.3),
        labelLarge: TextStyle(fontSize: typeBodyLg, fontWeight: FontWeight.w700),
        labelMedium: TextStyle(fontSize: typeBody, fontWeight: FontWeight.w600),
        labelSmall: TextStyle(fontSize: typeMeta, fontWeight: FontWeight.w600),
      ).apply(bodyColor: ink, displayColor: ink),
      appBarTheme: const AppBarTheme(
        centerTitle: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: brandOrange,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontSize: typeTitle,
          fontWeight: FontWeight.w800,
          color: ink,
        ),
        iconTheme: IconThemeData(color: ink, size: 26),
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: brandOrange,
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusL),
          side: const BorderSide(color: outline),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: brandOrange,
          foregroundColor: ink,
          disabledBackgroundColor: const Color(0xFFE9E3D9),
          disabledForegroundColor: const Color(0xFF8C8272),
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          minimumSize: const Size(64, buttonHeight),
          textStyle: buttonText,
          shape: buttonShape,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: brandOrange,
          foregroundColor: ink,
          minimumSize: const Size(64, buttonHeight),
          textStyle: buttonText,
          shape: buttonShape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primaryColor,
          minimumSize: const Size(64, buttonHeight),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: buttonText,
          shape: buttonShape,
          side: const BorderSide(color: primaryColor, width: 1.5),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primaryColor,
          minimumSize: const Size(64, minTouch),
          textStyle: buttonText,
          shape: buttonShape,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(minimumSize: const Size(minTouch, minTouch)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        border: border(const Color(0xFF8C8272)),
        enabledBorder: border(const Color(0xFF8C8272)),
        focusedBorder: border(primaryColor, 2),
        errorBorder: border(logoRed, 1.5),
        focusedErrorBorder: border(logoRed, 2),
        labelStyle: const TextStyle(fontSize: 16, color: textMuted),
        floatingLabelStyle: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: primaryColor,
        ),
        helperStyle: const TextStyle(fontSize: 14, color: textMuted),
        errorStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: logoRedDark,
        ),
        prefixIconColor: primaryColor,
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        indicatorColor: primarySoft,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            size: 26,
            color: s.contains(WidgetState.selected) ? primaryColor : textMuted,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => TextStyle(
            fontSize: typeMeta,
            fontWeight: s.contains(WidgetState.selected)
                ? FontWeight.w800
                : FontWeight.w600,
            color: s.contains(WidgetState.selected) ? primaryColor : textMuted,
          ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: brandOrange,
        foregroundColor: ink,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      chipTheme: ChipThemeData(
        labelStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: ink,
        ),
        secondaryLabelStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: ink,
        ),
        backgroundColor: Colors.white,
        selectedColor: primarySoft,
        checkmarkColor: primaryColor,
        iconTheme: const IconThemeData(color: primaryColor, size: 18),
        side: const BorderSide(color: Color(0xFF8C8272)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        contentTextStyle: const TextStyle(fontSize: typeBody, color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titleTextStyle: const TextStyle(
          fontSize: typeTitle,
          fontWeight: FontWeight.w800,
          color: ink,
        ),
        contentTextStyle: const TextStyle(
          fontSize: typeBodyLg,
          color: ink,
          height: 1.4,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      dividerTheme: const DividerThemeData(color: outline, space: 24),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: primaryColor,
      ),
      listTileTheme: const ListTileThemeData(
        minVerticalPadding: 8,
        iconColor: primaryColor,
      ),
      // Explicit type-scale mapping for commonly used small text widgets.
      splashColor: primaryColor.withValues(alpha: 0.10),
      highlightColor: primaryColor.withValues(alpha: 0.06),
    );
  }
}
