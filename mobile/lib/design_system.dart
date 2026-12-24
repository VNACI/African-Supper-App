import 'package:flutter/material.dart';

import 'echo_brand.g.dart';

abstract final class EchoSpace {
  static const xs = 4.0, sm = 8.0, md = 12.0, lg = 16.0, xl = 24.0, xxl = 32.0;
  static const radius = 14.0, panelRadius = 20.0, sheetRadius = 26.0;
  static const conversationHeight = 72.0;
  static const touch = 48.0, icon = 22.0, contentWidth = 760.0;
}

abstract final class EchoMotion {
  static const quick = Duration(milliseconds: 160);
  static const standard = Duration(milliseconds: 220);
  static const startup = Duration(milliseconds: 840);

  static bool reduced(BuildContext context) {
    final media = MediaQuery.maybeOf(context);
    return media?.disableAnimations == true ||
        media?.accessibleNavigation == true;
  }

  static Duration duration(BuildContext context,
          [Duration normal = standard]) =>
      reduced(context) ? Duration.zero : normal;
}

class EchoFeedback extends ThemeExtension<EchoFeedback> {
  const EchoFeedback({required this.success, required this.warning});
  final Color success, warning;
  static EchoFeedback of(BuildContext context) =>
      Theme.of(context).extension<EchoFeedback>()!;

  @override
  EchoFeedback copyWith({Color? success, Color? warning}) => EchoFeedback(
      success: success ?? this.success, warning: warning ?? this.warning);

  @override
  EchoFeedback lerp(covariant EchoFeedback? other, double t) => other == null
      ? this
      : EchoFeedback(
          success: Color.lerp(success, other.success, t)!,
          warning: Color.lerp(warning, other.warning, t)!,
        );
}

abstract final class AppTheme {
  static const _ivory = Color(EchoPalette.surface);
  static final light = _build(Brightness.light);
  static final dark = _build(Brightness.dark);

  static Color warmCanvas(BuildContext context) =>
      Theme.of(context).scaffoldBackgroundColor;

  static Color warmPanel(BuildContext context) =>
      Theme.of(context).colorScheme.surface;

  static Color navigationAccent(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark
          ? const Color(0xffffaf87)
          : const Color(EchoPalette.primaryDark);

  static Color onNavigationAccent(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark
          ? const Color(0xff381505)
          : Colors.white;

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final canvas =
        dark ? const Color(0xff141b17) : const Color(EchoPalette.background);
    final scheme = ColorScheme.fromSeed(
      brightness: brightness,
      seedColor: const Color(EchoPalette.primary),
      primary:
          dark ? const Color(0xffffb596) : const Color(EchoPalette.primary),
      onPrimary:
          dark ? const Color(0xff381505) : const Color(EchoPalette.textPrimary),
      primaryContainer:
          dark ? const Color(0xff653320) : const Color(0xfffbe3d8),
      onPrimaryContainer:
          dark ? const Color(0xffffdacc) : const Color(0xff60240b),
      secondary:
          dark ? const Color(0xff8cdbb9) : const Color(EchoPalette.secondary),
      onSecondary: dark ? const Color(0xff092b1d) : Colors.white,
      secondaryContainer:
          dark ? const Color(0xff224638) : const Color(0xffdfefe6),
      onSecondaryContainer:
          dark ? const Color(0xffc7f3db) : const Color(0xff124632),
      tertiary: dark ? const Color(0xfff5ca81) : const Color(EchoPalette.gold),
      onTertiary:
          dark ? const Color(0xff3b2a00) : const Color(EchoPalette.textPrimary),
      tertiaryContainer:
          dark ? const Color(0xff514017) : const Color(0xfff8edce),
      onTertiaryContainer:
          dark ? const Color(0xffffe7b0) : const Color(0xff4a3500),
      surface: dark ? const Color(0xff1b211e) : _ivory,
      surfaceContainerLow:
          dark ? const Color(0xff202823) : const Color(0xfff8f4ee),
      surfaceContainerHighest:
          dark ? const Color(0xff344239) : const Color(0xffeee8df),
      onSurface:
          dark ? const Color(0xfff1f3ed) : const Color(EchoPalette.textPrimary),
      onSurfaceVariant: dark
          ? const Color(0xffbecac0)
          : const Color(EchoPalette.textSecondary),
      outline: dark ? const Color(0xff89998e) : const Color(0xff796e64),
      outlineVariant: dark ? const Color(0xff3c4b41) : const Color(0xffe3dcd3),
      error: dark ? const Color(0xffffb4ab) : const Color(EchoPalette.danger),
      onError: dark ? const Color(0xff530c08) : Colors.white,
    );
    final nav = navigationAccent(scheme);
    final navInk = onNavigationAccent(scheme);
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    final text = base.textTheme;
    final typography = text.copyWith(
      headlineLarge: text.headlineLarge?.copyWith(
          fontWeight: FontWeight.w800, height: 1.12, letterSpacing: -.8),
      headlineMedium: text.headlineMedium?.copyWith(
          fontWeight: FontWeight.w700, height: 1.16, letterSpacing: -.6),
      headlineSmall: text.headlineSmall?.copyWith(
          fontWeight: FontWeight.w800, height: 1.2, letterSpacing: -.4),
      titleLarge: text.titleLarge?.copyWith(
          fontWeight: FontWeight.w700, height: 1.23, letterSpacing: -.3),
      titleMedium:
          text.titleMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.28),
      bodyLarge: text.bodyLarge?.copyWith(height: 1.46),
      bodyMedium: text.bodyMedium?.copyWith(height: 1.42),
      bodySmall:
          text.bodySmall?.copyWith(height: 1.4, color: scheme.onSurfaceVariant),
      labelLarge: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      labelMedium: text.labelMedium?.copyWith(fontWeight: FontWeight.w600),
    );
    final fieldShape = BorderRadius.circular(EchoSpace.radius);
    const controlShape = StadiumBorder();
    const min = Size(0, EchoSpace.touch);
    return base.copyWith(
      extensions: [
        EchoFeedback(
          success: scheme.secondary,
          warning: dark ? const Color(0xfff5ca81) : const Color(0xff815208),
        ),
      ],
      scaffoldBackgroundColor: canvas,
      textTheme: typography,
      iconTheme:
          IconThemeData(size: EchoSpace.icon, color: scheme.onSurfaceVariant),
      appBarTheme: AppBarTheme(
        toolbarHeight: 54,
        backgroundColor: canvas,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: typography.titleLarge?.copyWith(
          color: scheme.primary,
          fontSize: 22,
          fontWeight: FontWeight.w800,
          letterSpacing: -.45,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(EchoSpace.panelRadius),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        minimumSize: min,
        shape: controlShape,
      )),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
        foregroundColor: scheme.primary,
        minimumSize: min,
        shape: controlShape,
      )),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
        minimumSize: min,
        shape: controlShape,
      )),
      iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(
        minimumSize: const Size.square(EchoSpace.touch),
      )),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        modalBackgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
              top: Radius.circular(EchoSpace.sheetRadius)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surface,
        selectedColor: scheme.secondaryContainer,
        checkmarkColor: scheme.onSecondaryContainer,
        labelStyle: typography.labelLarge?.copyWith(color: scheme.onSurface),
        side: BorderSide(color: scheme.outline),
        shape: const StadiumBorder(),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: scheme.primary,
          selectedForegroundColor: scheme.onPrimary,
          foregroundColor: scheme.onSurface,
          backgroundColor: scheme.surface,
          textStyle: typography.labelLarge,
          side: BorderSide(color: scheme.outline),
          shape: controlShape,
        ),
      ),
      badgeTheme: BadgeThemeData(
        backgroundColor: scheme.tertiary,
        textColor: scheme.onTertiary,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.secondaryContainer,
      ),
      listTileTheme: const ListTileThemeData(
        horizontalTitleGap: EchoSpace.md,
        minVerticalPadding: EchoSpace.xs,
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(EchoSpace.sheetRadius)),
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(EchoSpace.radius),
        ),
      ),
      snackBarTheme:
          const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: nav,
        indicatorShape: const RoundedRectangleBorder(
          borderRadius: BorderRadiusDirectional.only(
            topStart: Radius.circular(18),
            topEnd: Radius.circular(18),
            bottomStart: Radius.circular(12),
            bottomEnd: Radius.circular(18),
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => typography.labelMedium?.copyWith(
                  fontSize: 11,
                  color: states.contains(WidgetState.selected)
                      ? nav
                      : scheme.onSurfaceVariant,
                  fontWeight: states.contains(WidgetState.selected)
                      ? FontWeight.w800
                      : FontWeight.w600,
                )),
        iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
              color: states.contains(WidgetState.selected)
                  ? navInk
                  : scheme.onSurfaceVariant,
            )),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surface,
        indicatorColor: nav,
        selectedIconTheme: IconThemeData(color: navInk),
        selectedLabelTextStyle: typography.labelMedium?.copyWith(color: nav),
        unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(EchoSpace.panelRadius),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surface,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: EchoSpace.lg, vertical: 15),
        enabledBorder: OutlineInputBorder(
            borderRadius: fieldShape,
            borderSide: BorderSide(color: scheme.outline)),
        focusedBorder: OutlineInputBorder(
            borderRadius: fieldShape,
            borderSide: BorderSide(color: scheme.primary, width: 2)),
        border: OutlineInputBorder(borderRadius: fieldShape),
      ),
    );
  }
}
