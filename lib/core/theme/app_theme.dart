import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

class AppTheme {
  static const Color seed = Color(0xFF2563EB); // Solid cobalt blue

  static ThemeData light() => _base(Brightness.light);
  static ThemeData dark() => _base(Brightness.dark);

  static ThemeData _base(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    );

    // Deep, rich backgrounds with a faint blue tint
    final background = isDark
        ? const Color(0xFF090D15)
        : const Color(0xFFF4F5FB);
    final surface = isDark ? const Color(0xFF111827) : Colors.white;
    final surfaceVariant = isDark
        ? const Color(0xFF1A2236)
        : const Color(0xFFF0F1F8);
    final outline = isDark
        ? Colors.white.withValues(alpha: 0.07)
        : const Color(0xFF0A0D1A).withValues(alpha: 0.07);

    final tunedScheme = scheme.copyWith(
      surface: surface,
      surfaceContainerLowest: background,
      surfaceContainerLow: surfaceVariant,
      outlineVariant: outline,
      primary: isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
      onPrimary: Colors.white,
    );

    final baseText = isDark
        ? Typography.whiteMountainView
        : Typography.blackMountainView;

    TextStyle getStyle(TextStyle? base, {FontWeight? fontWeight, double? letterSpacing}) {
      return (base ?? const TextStyle()).copyWith(fontWeight: fontWeight, letterSpacing: letterSpacing);
    }

    final textTheme = baseText.copyWith(
      displayLarge: getStyle(
        baseText.displayLarge,
        fontWeight: FontWeight.w700,
        letterSpacing: -1.5,
      ),
      displayMedium: getStyle(
        baseText.displayMedium,
        fontWeight: FontWeight.w700,
        letterSpacing: -1.0,
      ),
      displaySmall: getStyle(
        baseText.displaySmall,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
      ),
      headlineLarge: getStyle(
        baseText.headlineLarge,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      headlineMedium: getStyle(
        baseText.headlineMedium,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
      ),
      headlineSmall: getStyle(
        baseText.headlineSmall,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
      ),
      titleLarge: getStyle(
        baseText.titleLarge,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      titleMedium: getStyle(
        baseText.titleMedium,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
      ),
      titleSmall: getStyle(
        baseText.titleSmall,
        fontWeight: FontWeight.w600,
      ),
      bodyLarge: getStyle(
        baseText.bodyLarge,
        letterSpacing: -0.1,
      ),
      bodyMedium: getStyle(
        baseText.bodyMedium,
        letterSpacing: -0.1,
      ),
      bodySmall: getStyle(
        baseText.bodySmall,
      ),
      labelLarge: getStyle(
        baseText.labelLarge,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.1,
      ),
      labelMedium: getStyle(
        baseText.labelMedium,
        fontWeight: FontWeight.w600,
      ),
      labelSmall: getStyle(
        baseText.labelSmall,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.3,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: tunedScheme,
      scaffoldBackgroundColor: background,
      textTheme: textTheme,
      splashFactory: InkSparkle.splashFactory,
      highlightColor: tunedScheme.primary.withValues(alpha: 0.06),

      appBarTheme: AppBarTheme(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        foregroundColor: tunedScheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
        titleSpacing: 20,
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
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: outline),
        ),
        margin: EdgeInsets.zero,
        shadowColor: isDark
            ? Colors.black.withValues(alpha: 0.6)
            : Colors.black.withValues(alpha: 0.08),
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : surface,
        hintStyle: getStyle(
          null,
          letterSpacing: 0,
        ).copyWith(
          color: tunedScheme.onSurfaceVariant.withValues(alpha: 0.6),
          fontSize: 15,
        ),
        labelStyle: getStyle(
          null,
          fontWeight: FontWeight.w500,
        ).copyWith(
          color: tunedScheme.onSurfaceVariant,
        ),
        floatingLabelStyle: getStyle(
          null,
          fontWeight: FontWeight.w600,
        ).copyWith(
          color: tunedScheme.primary,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 15,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: outline, width: 1.0),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: outline, width: 1.0),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: tunedScheme.primary, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: tunedScheme.error, width: 1.0),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: tunedScheme.error, width: 1.8),
        ),
      ),

      listTileTheme: ListTileThemeData(
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        titleTextStyle: textTheme.bodyLarge?.copyWith(
          fontWeight: FontWeight.w500,
          color: tunedScheme.onSurface,
        ),
        subtitleTextStyle: textTheme.bodySmall?.copyWith(
          color: tunedScheme.onSurfaceVariant,
        ),
      ),

      dividerTheme: DividerThemeData(
        color: outline,
        thickness: 1,
        space: 1,
      ),

      chipTheme: ChipThemeData(
        side: BorderSide(color: outline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        labelStyle: getStyle(
          null,
          fontWeight: FontWeight.w500,
        ).copyWith(
          fontSize: 13,
          color: tunedScheme.onSurface,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: getStyle(
            null,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.1,
          ).copyWith(
            fontSize: 15,
          ),
          elevation: 0,
        ),
      ),

      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          shadowColor: Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: getStyle(
            null,
            fontWeight: FontWeight.w600,
          ).copyWith(
            fontSize: 15,
          ),
        ),
      ),

      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
          side: BorderSide(color: outline, width: 1.2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: getStyle(
            null,
            fontWeight: FontWeight.w600,
          ).copyWith(
            fontSize: 15,
          ),
        ),
      ),

      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          textStyle: getStyle(
            null,
            fontWeight: FontWeight.w600,
          ).copyWith(
            fontSize: 14,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),

      floatingActionButtonTheme: FloatingActionButtonThemeData(
        elevation: 4,
        highlightElevation: 8,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        backgroundColor: tunedScheme.primary,
        foregroundColor: tunedScheme.onPrimary,
        extendedTextStyle: getStyle(null, fontWeight: FontWeight.w600),
      ),

      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark
            ? const Color(0xFF1E2640)
            : const Color(0xFF1A1F2E),
        contentTextStyle: getStyle(
          null,
          fontWeight: FontWeight.w500,
        ).copyWith(
          color: Colors.white,
          fontSize: 14,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        elevation: 8,
      ),

      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: isDark ? 12 : 6,
        shadowColor: Colors.black.withValues(alpha: isDark ? 0.5 : 0.15),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        titleTextStyle: getStyle(
          null,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ).copyWith(
          fontSize: 20,
          color: tunedScheme.onSurface,
        ),
        contentTextStyle: getStyle(
          null,
        ).copyWith(
          fontSize: 14.5,
          color: tunedScheme.onSurfaceVariant,
          height: 1.5,
        ),
      ),

      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: true,
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: surface,
        elevation: isDark ? 16 : 8,
        modalElevation: isDark ? 24 : 12,
        dragHandleColor: tunedScheme.onSurfaceVariant.withValues(alpha: 0.3),
        dragHandleSize: const Size(36, 4),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        ),
      ),

      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        elevation: 0,
        shadowColor: Colors.transparent,
        indicatorColor: tunedScheme.primary.withValues(alpha: 0.12),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        surfaceTintColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return getStyle(
            null,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            letterSpacing: 0,
          ).copyWith(
            fontSize: 11,
          );
        }),
      ),

      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return tunedScheme.onSurfaceVariant.withValues(alpha: 0.6);
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return tunedScheme.primary;
          }
          return tunedScheme.onSurfaceVariant.withValues(alpha: 0.15);
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),

      tabBarTheme: TabBarThemeData(
        labelStyle: getStyle(
          null,
          fontWeight: FontWeight.w700,
        ).copyWith(
          fontSize: 13.5,
        ),
        unselectedLabelStyle: getStyle(
          null,
          fontWeight: FontWeight.w500,
        ).copyWith(
          fontSize: 13.5,
        ),
        labelColor: tunedScheme.primary,
        unselectedLabelColor: tunedScheme.onSurfaceVariant,
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: Colors.transparent,
      ),

      iconTheme: IconThemeData(
        color: tunedScheme.onSurfaceVariant,
        size: 22,
      ),

      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: tunedScheme.primary,
        linearTrackColor: tunedScheme.primary.withValues(alpha: 0.12),
        circularTrackColor: tunedScheme.primary.withValues(alpha: 0.12),
        strokeWidth: 3,
      ),
    );
  }
}
