import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

/// CampusVault's crisp, high-contrast design system.
///
/// Cool-neutral canvas, pure layered card surfaces with subtle depth, one
/// confident royal-indigo brand accent paired with purposeful category hues,
/// strict 3-step radii (8 / 12 / 20), and unified DM Sans typography.
class AppTheme {
  // Brand accent
  static const Color seed = Color(0xFF3348B8);
  static const Color primaryLight = Color(0xFF3348B8);
  static const Color primaryDark = Color(0xFF7B92FF);
  static const Color accentTealLight = Color(0xFF0B7A66);
  static const Color accentTealDark = Color(0xFF42C9AF);

  // Strict radius tokens
  static const double radiusSmall = 8;
  static const double radiusMedium = 12;
  static const double radiusLarge = 20;

  // Tabular numerals for percentages, money, dates, and counters.
  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];

  // Clear, well-calibrated semantic tokens.
  static Color success(bool isDark) =>
      isDark ? const Color(0xFF42C9AF) : const Color(0xFF0B7A66);
  static Color warning(bool isDark) =>
      isDark ? const Color(0xFFF3B350) : const Color(0xFFB36200);
  static Color danger(bool isDark) =>
      isDark ? const Color(0xFFEE7B8E) : const Color(0xFFB42D43);
  static Color info(bool isDark) =>
      isDark ? const Color(0xFF7BA4F7) : const Color(0xFF2855B8);

  // Harmonious palette for charts and breakdowns.
  static List<Color> chartPalette(bool isDark) => isDark
      ? const [
          Color(0xFF7B92FF),
          Color(0xFF42C9AF),
          Color(0xFFF3975C),
          Color(0xFFEE7B8E),
          Color(0xFFF3B350),
          Color(0xFFA79CFF),
        ]
      : const [
          Color(0xFF3348B8),
          Color(0xFF0B7A66),
          Color(0xFFBF5416),
          Color(0xFFB42D43),
          Color(0xFFB36200),
          Color(0xFF6352B8),
        ];

  /// Subtle grounded card shadow for tactile separation on light surfaces.
  static List<BoxShadow> cardShadow(bool isDark) => isDark
      ? const []
      : [
          BoxShadow(
            color: const Color(0xFF12151C).withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ];

  static ThemeData light() => _base(Brightness.light);
  static ThemeData dark() => _base(Brightness.dark);

  static ThemeData _base(Brightness brightness) {
    final isDark = brightness == Brightness.dark;

    // Crisp cool-neutral surfaces (lively clarity without muddy beige).
    final background = isDark
        ? const Color(0xFF0E1015)
        : const Color(0xFFF3F5F9);
    final surface = isDark ? const Color(0xFF171A22) : const Color(0xFFFFFFFF);
    final surfaceLow = isDark
        ? const Color(0xFF1F232D)
        : const Color(0xFFE9EDF4);
    final surfaceHigh = isDark
        ? const Color(0xFF272C38)
        : const Color(0xFFDDE3EE);
    final onSurface = isDark
        ? const Color(0xFFF1F3F7)
        : const Color(0xFF12151C);
    final onSurfaceVariant = isDark
        ? const Color(0xFF98A2B3)
        : const Color(0xFF525B6B);
    final outline = isDark
        ? Colors.white.withValues(alpha: 0.09)
        : const Color(0xFF12151C).withValues(alpha: 0.09);
    final outlineStrong = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : const Color(0xFF12151C).withValues(alpha: 0.16);

    final primary = isDark ? primaryDark : primaryLight;
    final onPrimary = isDark ? const Color(0xFF0E1015) : Colors.white;
    final tertiary = isDark ? accentTealDark : accentTealLight;
    final error = danger(isDark);

    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    ).copyWith(
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: primary.withValues(alpha: isDark ? 0.20 : 0.10),
      onPrimaryContainer: isDark ? const Color(0xFFC5D0FF) : primaryLight,
      secondary: onSurfaceVariant,
      onSecondary: surface,
      secondaryContainer: surfaceLow,
      onSecondaryContainer: onSurface,
      tertiary: tertiary,
      error: error,
      onError: isDark ? const Color(0xFF290910) : Colors.white,
      surface: surface,
      onSurface: onSurface,
      onSurfaceVariant: onSurfaceVariant,
      surfaceContainerLowest: background,
      surfaceContainerLow: surfaceLow,
      surfaceContainer: surfaceLow,
      surfaceContainerHigh: surfaceHigh,
      surfaceContainerHighest: surfaceHigh,
      outline: outlineStrong,
      outlineVariant: outline,
    );

    final rawBase = isDark
        ? Typography.whiteMountainView
        : Typography.blackMountainView;
    final dmSansBase = GoogleFonts.dmSansTextTheme(rawBase);

    TextStyle tune(
      TextStyle? base, {
      FontWeight? fontWeight,
      double? letterSpacing,
      double? height,
      Color? color,
    }) {
      return (base ?? const TextStyle()).copyWith(
        fontWeight: fontWeight,
        letterSpacing: letterSpacing,
        height: height,
        color: color,
      );
    }

    final textTheme = dmSansBase.copyWith(
      displayLarge: tune(
        dmSansBase.displayLarge,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.8,
        color: onSurface,
      ),
      displayMedium: tune(
        dmSansBase.displayMedium,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
        color: onSurface,
      ),
      displaySmall: tune(
        dmSansBase.displaySmall,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        color: onSurface,
      ),
      headlineLarge: tune(
        dmSansBase.headlineLarge,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        color: onSurface,
      ),
      headlineMedium: tune(
        dmSansBase.headlineMedium,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.4,
        color: onSurface,
      ),
      headlineSmall: tune(
        dmSansBase.headlineSmall,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
        color: onSurface,
      ),
      titleLarge: tune(
        dmSansBase.titleLarge,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        color: onSurface,
      ),
      titleMedium: tune(
        dmSansBase.titleMedium,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        color: onSurface,
      ),
      titleSmall: tune(
        dmSansBase.titleSmall,
        fontWeight: FontWeight.w600,
        letterSpacing: 0,
        color: onSurface,
      ),
      bodyLarge: tune(
        dmSansBase.bodyLarge,
        fontWeight: FontWeight.w400,
        letterSpacing: 0,
        color: onSurface,
      ),
      bodyMedium: tune(
        dmSansBase.bodyMedium,
        fontWeight: FontWeight.w400,
        letterSpacing: 0,
        color: onSurface,
      ),
      bodySmall: tune(
        dmSansBase.bodySmall,
        fontWeight: FontWeight.w400,
        letterSpacing: 0,
        color: onSurfaceVariant,
      ),
      labelLarge: tune(
        dmSansBase.labelLarge,
        fontWeight: FontWeight.w600,
        letterSpacing: 0,
        color: onSurface,
      ),
      labelMedium: tune(
        dmSansBase.labelMedium,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.1,
        color: onSurfaceVariant,
      ),
      labelSmall: tune(
        dmSansBase.labelSmall,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.2,
        color: onSurfaceVariant,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      canvasColor: surface,
      scaffoldBackgroundColor: background,
      textTheme: textTheme,
      fontFamily: GoogleFonts.dmSans().fontFamily,
      splashFactory: InkRipple.splashFactory,
      highlightColor: primary.withValues(alpha: 0.05),

      appBarTheme: AppBarTheme(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        foregroundColor: onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge?.copyWith(fontSize: 19),
        titleSpacing: 16,
        shape: Border(bottom: BorderSide(color: outline, width: 1)),
        systemOverlayStyle: isDark
            ? SystemUiOverlayStyle.light.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
              )
            : SystemUiOverlayStyle.dark.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
              ),
      ),

      cardTheme: CardThemeData(
        elevation: 0,
        color: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          side: BorderSide(color: outline, width: 1),
        ),
        margin: EdgeInsets.zero,
        shadowColor: Colors.transparent,
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        hintStyle: textTheme.bodyMedium?.copyWith(
          color: onSurfaceVariant.withValues(alpha: 0.72),
          fontSize: 14.5,
        ),
        labelStyle: textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w500,
          color: onSurfaceVariant,
        ),
        floatingLabelStyle: textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: primary,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSmall),
          borderSide: BorderSide(color: outline, width: 1),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSmall),
          borderSide: BorderSide(color: outline, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSmall),
          borderSide: BorderSide(color: primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSmall),
          borderSide: BorderSide(color: error, width: 1),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSmall),
          borderSide: BorderSide(color: error, width: 1.5),
        ),
      ),

      listTileTheme: ListTileThemeData(
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(radiusSmall)),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        iconColor: onSurfaceVariant,
        titleTextStyle: textTheme.bodyLarge?.copyWith(
          fontWeight: FontWeight.w500,
          fontSize: 15,
          color: onSurface,
        ),
        subtitleTextStyle: textTheme.bodySmall?.copyWith(
          color: onSurfaceVariant,
          fontSize: 13,
        ),
      ),

      dividerTheme: DividerThemeData(
        color: outline,
        thickness: 1,
        space: 1,
      ),

      chipTheme: ChipThemeData(
        side: BorderSide(color: outline),
        backgroundColor: surface,
        selectedColor: primary.withValues(alpha: isDark ? 0.22 : 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusSmall),
        ),
        labelStyle: textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w500,
          fontSize: 13,
          color: onSurface,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: onPrimary,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusSmall),
          ),
          textStyle: textTheme.labelLarge?.copyWith(fontSize: 14.5),
          elevation: 0,
        ),
      ),

      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          shadowColor: Colors.transparent,
          backgroundColor: surface,
          foregroundColor: onSurface,
          side: BorderSide(color: outline),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusSmall),
          ),
          textStyle: textTheme.labelLarge?.copyWith(fontSize: 14.5),
        ),
      ),

      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: onSurface,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          side: BorderSide(color: outlineStrong, width: 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusSmall),
          ),
          textStyle: textTheme.labelLarge?.copyWith(fontSize: 14.5),
        ),
      ),

      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primary,
          textStyle: textTheme.labelLarge?.copyWith(fontSize: 14),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusSmall),
          ),
        ),
      ),

      floatingActionButtonTheme: FloatingActionButtonThemeData(
        elevation: 1,
        focusElevation: 1,
        hoverElevation: 2,
        highlightElevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
        ),
        backgroundColor: primary,
        foregroundColor: onPrimary,
        extendedTextStyle: textTheme.labelLarge?.copyWith(
          color: onPrimary,
          fontSize: 14.5,
        ),
      ),

      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark
            ? const Color(0xFF252A36)
            : const Color(0xFF171A22),
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: const Color(0xFFF3F5F9),
          fontWeight: FontWeight.w500,
          fontSize: 13.5,
        ),
        actionTextColor: primaryDark,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
        ),
        elevation: 0,
      ),

      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLarge),
          side: BorderSide(color: outline),
        ),
        titleTextStyle: textTheme.titleLarge?.copyWith(
          fontSize: 18,
          color: onSurface,
        ),
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          fontSize: 14,
          color: onSurfaceVariant,
          height: 1.5,
        ),
      ),

      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: true,
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: surface,
        elevation: 0,
        modalElevation: 0,
        dragHandleColor: onSurfaceVariant.withValues(alpha: 0.35),
        dragHandleSize: const Size(36, 4),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(radiusLarge)),
        ),
      ),

      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        elevation: 0,
        shadowColor: Colors.transparent,
        indicatorColor: primary.withValues(alpha: 0.14),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusSmall),
        ),
        surfaceTintColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return textTheme.labelSmall?.copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? onSurface : onSurfaceVariant,
            fontSize: 11,
          );
        }),
      ),

      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return onPrimary;
          return onSurfaceVariant.withValues(alpha: 0.75);
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return primary;
          return surfaceHigh;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.transparent;
          return outlineStrong;
        }),
      ),

      tabBarTheme: TabBarThemeData(
        labelStyle: textTheme.labelLarge?.copyWith(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelStyle: textTheme.labelLarge?.copyWith(
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
        labelColor: onSurface,
        unselectedLabelColor: onSurfaceVariant,
        indicatorColor: primary,
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: Colors.transparent,
        dividerHeight: 0,
      ),

      iconTheme: IconThemeData(
        color: onSurfaceVariant,
        size: 21,
      ),

      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: primary,
        linearTrackColor: surfaceHigh,
        circularTrackColor: surfaceHigh,
        linearMinHeight: 5,
        strokeWidth: 2.5,
      ),

      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        elevation: 2,
        shadowColor: Colors.black.withValues(alpha: 0.14),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          side: BorderSide(color: outline),
        ),
      ),

      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(5),
        ),
        side: BorderSide(color: outlineStrong, width: 1.5),
      ),
    );
  }
}
