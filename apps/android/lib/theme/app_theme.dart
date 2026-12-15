import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// B&W base + warm orange accent. Token names kept for call sites.
abstract final class AppTheme {
  static const ink = Color(0xFF0A0A0A);
  static const inkLift = Color(0xFF1A1A1A);
  static const moss = Color(0xFF8A8A8A);
  static const mossBright = Color(0xFFE0E0E0);

  /// Primary CTA / selected highlight — warm orange.
  static const lime = Color(0xFFFF8A3D);
  static const paper = Color(0xFFF2F2F2);
  static const paperMuted = Color(0xFF8A8A8A);

  /// Destructive / error — softer coral-orange.
  static const ember = Color(0xFFFF6B4A);

  static ThemeData dark() {
    final base =
        ColorScheme.fromSeed(
          seedColor: lime,
          brightness: Brightness.dark,
          surface: ink,
          primary: lime,
          secondary: mossBright,
          tertiary: moss,
        ).copyWith(
          surface: ink,
          surfaceContainerHighest: inkLift,
          onSurface: paper,
          onSurfaceVariant: paperMuted,
          primary: lime,
          onPrimary: ink,
          secondary: mossBright,
          onSecondary: ink,
          error: ember,
          onError: ink,
        );

    final display = GoogleFonts.syneTextTheme().apply(
      bodyColor: paper,
      displayColor: paper,
    );
    final body = GoogleFonts.figtreeTextTheme().apply(
      bodyColor: paper,
      displayColor: paper,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: base,
      scaffoldBackgroundColor: ink,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      textTheme: body.copyWith(
        displayLarge: display.displayLarge?.copyWith(
          fontWeight: FontWeight.w800,
          letterSpacing: -1.5,
          height: 0.95,
        ),
        displayMedium: display.displayMedium?.copyWith(
          fontWeight: FontWeight.w800,
          letterSpacing: -1.2,
          height: 0.98,
        ),
        headlineLarge: display.headlineLarge?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.8,
        ),
        headlineMedium: display.headlineMedium?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.6,
        ),
        titleLarge: display.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: ink,
        foregroundColor: paper,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: display.titleLarge?.copyWith(
          color: paper,
          fontWeight: FontWeight.w700,
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: ink,
        indicatorColor: lime.withValues(alpha: 0.22),
        indicatorShape: const CircleBorder(),
        selectedIconTheme: const IconThemeData(color: lime),
        unselectedIconTheme: IconThemeData(color: paperMuted),
        selectedLabelTextStyle: body.labelMedium?.copyWith(color: lime),
        unselectedLabelTextStyle: body.labelMedium?.copyWith(color: paperMuted),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: inkLift,
        surfaceTintColor: Colors.transparent,
        indicatorColor: lime.withValues(alpha: 0.22),
        indicatorShape: const CircleBorder(),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return body.labelSmall?.copyWith(
            color: selected ? lime : paperMuted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          );
        }),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
      ),
      listTileTheme: const ListTileThemeData(
        mouseCursor: WidgetStateMouseCursor.clickable,
      ),
      popupMenuTheme: const PopupMenuThemeData(
        mouseCursor: WidgetStateMouseCursor.clickable,
      ),
      switchTheme: const SwitchThemeData(
        mouseCursor: WidgetStateMouseCursor.clickable,
      ),
      sliderTheme: const SliderThemeData(
        mouseCursor: WidgetStateMouseCursor.clickable,
      ),
      scrollbarTheme: const ScrollbarThemeData(
        thickness: WidgetStatePropertyAll(0),
        thumbVisibility: WidgetStatePropertyAll(false),
        trackVisibility: WidgetStatePropertyAll(false),
        interactive: false,
      ),
    );
  }
}

/// No visible scrollbars and no gutter that shifts content.
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  static const gutter = 0.0;

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}
