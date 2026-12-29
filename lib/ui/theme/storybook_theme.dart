import 'package:flutter/material.dart';

/// Tactile Storybook Editorial palette tokens aligned with `yourtinysyllabus.app`.
class StorybookColors {
  StorybookColors._();

  // Paper & Surface Palette
  static const Color paperCream = Color(0xFFFBF8F1);
  static const Color paperLinen = Color(0xFFF2ECE0);
  static const Color paperCard = Color(0xFFFFFDF8);
  static const Color paperButterTint = Color(0xFFFBF1D4);
  static const Color paperSageTint = Color(0xFFE6F0EB);
  static const Color paperCoralTint = Color(0xFFFCECE6);

  // Ink Palette
  static const Color inkPrimary = Color(0xFF1F2421);
  static const Color inkSecondary = Color(0xFF57534E);
  static const Color inkMuted = Color(0xFF66615A);

  // Brand & Semantic Accents
  static const Color accentCoral = Color(0xFFE05D3E);
  static const Color accentCoralBtn = Color(0xFFC64628);
  static const Color accentCoralDark = Color(0xFFA8381D);
  static const Color accentSage = Color(0xFF266D54);
  static const Color accentSageDark = Color(0xFF1C5440);
  static const Color accentButtercup = Color(0xFFF4C348);
  static const Color accentButterInk = Color(0xFF4A3500);
  static const Color danger = Color(0xFFB91C1C);

  // Borders
  static const Color hairline = Color(0x1A1F2421);
  static const Color hairlineStrong = Color(0x2E1F2421);
}

/// Shared Material 3 theme builder for Parent Zone, Parent Gate, Studio, and
/// Onboarding — matching the warm Tactile Storybook Editorial look of
/// `yourtinysyllabus.app`.
class StorybookTheme {
  StorybookTheme._();

  static ThemeData buildTheme({bool compact = false}) {
    const colorScheme = ColorScheme.light(
      primary: StorybookColors.accentCoralBtn,
      onPrimary: StorybookColors.paperCard,
      primaryContainer: StorybookColors.paperCoralTint,
      onPrimaryContainer: StorybookColors.accentCoralDark,
      secondary: StorybookColors.accentSage,
      onSecondary: StorybookColors.paperCard,
      secondaryContainer: StorybookColors.paperSageTint,
      onSecondaryContainer: StorybookColors.accentSageDark,
      tertiary: StorybookColors.accentButtercup,
      onTertiary: StorybookColors.accentButterInk,
      surface: StorybookColors.paperCream,
      surfaceContainerLowest: StorybookColors.paperCard,
      surfaceContainerLow: StorybookColors.paperCard,
      surfaceContainer: StorybookColors.paperLinen,
      surfaceContainerHigh: StorybookColors.paperLinen,
      surfaceContainerHighest: StorybookColors.paperLinen,
      onSurface: StorybookColors.inkPrimary,
      onSurfaceVariant: StorybookColors.inkSecondary,
      outline: StorybookColors.hairlineStrong,
      outlineVariant: StorybookColors.hairline,
      error: StorybookColors.danger,
      onError: StorybookColors.paperCard,
    );

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: StorybookColors.paperCream,
      visualDensity: compact ? VisualDensity.compact : VisualDensity.standard,
    );

    return base.copyWith(
      appBarTheme: const AppBarTheme(
        backgroundColor: StorybookColors.paperCream,
        foregroundColor: StorybookColors.inkPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        shape: Border(
          bottom: BorderSide(color: StorybookColors.hairline),
        ),
      ),
      cardTheme: CardThemeData(
        color: StorybookColors.paperCard,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: StorybookColors.hairline),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: StorybookColors.paperLinen,
        surfaceTintColor: Colors.transparent,
        indicatorColor: StorybookColors.paperCoralTint,
        elevation: 0,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected
                ? StorybookColors.accentCoralBtn
                : StorybookColors.inkSecondary,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected
                ? StorybookColors.accentCoralBtn
                : StorybookColors.inkSecondary,
          );
        }),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: StorybookColors.paperCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: StorybookColors.hairline),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: StorybookColors.paperCard,
        surfaceTintColor: Colors.transparent,
      ),
      dividerTheme: const DividerThemeData(
        color: StorybookColors.hairline,
        thickness: 1,
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: StorybookColors.paperLinen,
        selectedColor: StorybookColors.paperCoralTint,
        side: const BorderSide(color: StorybookColors.hairline),
        labelStyle: const TextStyle(color: StorybookColors.inkPrimary),
        secondaryLabelStyle:
            const TextStyle(color: StorybookColors.accentCoralDark),
        checkmarkColor: StorybookColors.accentCoralDark,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return StorybookColors.paperCoralTint;
            }
            return StorybookColors.paperCard;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return StorybookColors.accentCoralDark;
            }
            return StorybookColors.inkPrimary;
          }),
          side: WidgetStateProperty.all(
            const BorderSide(color: StorybookColors.hairlineStrong),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: StorybookColors.accentCoralBtn,
          foregroundColor: StorybookColors.paperCard,
          disabledBackgroundColor: StorybookColors.paperLinen,
          disabledForegroundColor: StorybookColors.inkMuted,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: StorybookColors.inkPrimary,
          side: const BorderSide(color: StorybookColors.hairlineStrong),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: StorybookColors.accentCoralBtn,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return StorybookColors.paperCard;
          }
          return StorybookColors.inkMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return StorybookColors.accentSage;
          }
          return StorybookColors.paperLinen;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return StorybookColors.accentSage;
          }
          return StorybookColors.hairlineStrong;
        }),
      ),
      sliderTheme: base.sliderTheme.copyWith(
        activeTrackColor: StorybookColors.accentCoralBtn,
        inactiveTrackColor: StorybookColors.paperLinen,
        thumbColor: StorybookColors.accentCoralBtn,
        overlayColor: StorybookColors.accentCoral.withValues(alpha: 0.14),
        valueIndicatorColor: StorybookColors.accentCoralDark,
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: StorybookColors.inkPrimary,
        contentTextStyle: TextStyle(color: StorybookColors.paperCream),
      ),
    );
  }
}
