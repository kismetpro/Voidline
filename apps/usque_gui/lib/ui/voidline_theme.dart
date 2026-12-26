import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_expressive/material_expressive.dart';
import 'package:material_ui/material_ui.dart';

import 'voidline_motion.dart';

/// Typeface roles for the Material 3 Expressive frontend.
class VoidlineFonts {
  const VoidlineFonts._();

  static const String display = 'SpaceGrotesk';
  static const String body = 'Manrope';
  static const String mono = 'IBMPlexMono';

  static const List<String> fallback = <String>[
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'Microsoft JhengHei UI',
    'Microsoft JhengHei',
    'Yu Gothic UI',
    'Malgun Gothic',
    'Segoe UI',
    'Tahoma',
    'Noto Sans CJK SC',
    'Noto Sans SC',
    'Noto Sans CJK TC',
    'Noto Sans TC',
    'Noto Sans JP',
    'Noto Sans KR',
    'Noto Naskh Arabic',
    'Noto Sans Arabic',
    'Leelawadee UI',
    'Noto Sans Thai',
    'Thonburi',
    'Source Han Sans SC',
    'PingFang SC',
    'PingFang TC',
    'PingFang HK',
    'Hiragino Sans',
    'Apple SD Gothic Neo',
    'Geeza Pro',
  ];

  static const List<String> monoFallback = <String>[
    'Cascadia Mono',
    'Consolas',
    'Roboto Mono',
    'monospace',
  ];
}

/// Material 3 Expressive corner radii in logical pixels.
class VoidlineRadii {
  const VoidlineRadii._();

  static const double hero = 32;
  static const double card = 24;
  static const double joined = 6;
  static const double control = 16;
  static const double chip = 12;
  static const double pill = 999;
  static const double checkbox = 4;
}

/// Spacing steps on a 4-pixel grid.
class VoidlineSpace {
  const VoidlineSpace._();

  static const double xxs = 4;
  static const double xs = 8;
  static const double s = 12;
  static const double m = 16;
  static const double l = 24;
  static const double xl = 32;
  static const double xxl = 40;
}

/// Brand and semantic colours shared by the Flutter UI and native chrome.
class VoidlineColors {
  const VoidlineColors._();

  /// Seed colour for both Material and expressive tonal palettes.
  ///
  /// The blue seed follows Material's vibrant tonal scheme: it produces the
  /// primary `#0056D2` in light mode and `#B2C5FF` in dark mode.
  static const Color seed = Color(0xFF0B57D0);

  /// Light-mode brand primary.
  static const Color blue = Color(0xFF0056D2);

  /// Dark-mode brand primary.
  static const Color blueLight = Color(0xFFB2C5FF);

  static const Color ink = Color(0xFF181B25);
  static const Color canvas = Color(0xFFFAF8FF);
  static const Color canvasDark = Color(0xFF10131C);

  static const Color success = Color(0xFF1B6E45);
  static const Color successLight = Color(0xFF7ED9A8);
  static const Color caution = Color(0xFF8A5A00);
  static const Color cautionLight = Color(0xFFF2B24C);
  static const Color danger = Color(0xFFBA1A1A);
  static const Color dangerLight = Color(0xFFFFB4AB);

  static const Color inbound = Color(0xFF00687A);
  static const Color inboundLight = Color(0xFF82D3E6);

  // Rose keeps upload traffic far from the blue brand hue, so data never reads
  // as an action affordance.
  static const Color outbound = Color(0xFFB3266E);
  static const Color outboundLight = Color(0xFFFFB1CE);

  /// Legacy alias; new code should use [caution].
  static const Color warning = caution;
}

/// Semantic colours that Material's [ColorScheme] has no slot for.
@immutable
class VoidlineTokens extends ThemeExtension<VoidlineTokens> {
  const VoidlineTokens({
    required this.canvas,
    required this.hairline,
    required this.hairlineStrong,
    required this.brand,
    required this.brandSoft,
    required this.success,
    required this.caution,
    required this.danger,
    required this.inbound,
    required this.outbound,
    required this.ringTrack,
    required this.tint,
  });

  final Color canvas;
  final Color hairline;
  final Color hairlineStrong;
  final Color brand;
  final Color brandSoft;
  final Color success;
  final Color caution;
  final Color danger;
  final Color inbound;
  final Color outbound;
  final Color ringTrack;
  final double tint;

  /// Derives the semantic palette from any resolved [ColorScheme].
  ///
  /// Dynamic (Monet) themes pass their own scheme here so accent surfaces and
  /// hairlines follow the wallpaper while semantic colours keep WCAG contrast.
  factory VoidlineTokens.fromColorScheme(ColorScheme scheme) {
    final bool dark = scheme.brightness == Brightness.dark;
    return VoidlineTokens(
      canvas: scheme.surface,
      hairline: scheme.outlineVariant,
      hairlineStrong: scheme.outline,
      brand: scheme.primary,
      brandSoft: scheme.primaryContainer,
      success: dark ? VoidlineColors.successLight : VoidlineColors.success,
      caution: dark ? VoidlineColors.cautionLight : VoidlineColors.caution,
      danger: scheme.error,
      inbound: dark ? VoidlineColors.inboundLight : VoidlineColors.inbound,
      outbound: dark ? VoidlineColors.outboundLight : VoidlineColors.outbound,
      ringTrack: scheme.outlineVariant,
      tint: dark ? 0.18 : 0.14,
    );
  }

  static VoidlineTokens of(BuildContext context) {
    final VoidlineTokens? tokens = Theme.of(
      context,
    ).extension<VoidlineTokens>();
    assert(
      tokens != null,
      'VoidlineTokens missing from Theme; use VoidlineTheme.light/dark',
    );
    return tokens ??
        (Theme.of(context).brightness == Brightness.dark ? _dark : _light);
  }

  @override
  VoidlineTokens copyWith({
    Color? canvas,
    Color? hairline,
    Color? hairlineStrong,
    Color? brand,
    Color? brandSoft,
    Color? success,
    Color? caution,
    Color? danger,
    Color? inbound,
    Color? outbound,
    Color? ringTrack,
    double? tint,
  }) {
    return VoidlineTokens(
      canvas: canvas ?? this.canvas,
      hairline: hairline ?? this.hairline,
      hairlineStrong: hairlineStrong ?? this.hairlineStrong,
      brand: brand ?? this.brand,
      brandSoft: brandSoft ?? this.brandSoft,
      success: success ?? this.success,
      caution: caution ?? this.caution,
      danger: danger ?? this.danger,
      inbound: inbound ?? this.inbound,
      outbound: outbound ?? this.outbound,
      ringTrack: ringTrack ?? this.ringTrack,
      tint: tint ?? this.tint,
    );
  }

  @override
  VoidlineTokens lerp(covariant VoidlineTokens? other, double t) {
    if (other == null) return this;
    return VoidlineTokens(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      hairlineStrong: Color.lerp(hairlineStrong, other.hairlineStrong, t)!,
      brand: Color.lerp(brand, other.brand, t)!,
      brandSoft: Color.lerp(brandSoft, other.brandSoft, t)!,
      success: Color.lerp(success, other.success, t)!,
      caution: Color.lerp(caution, other.caution, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      inbound: Color.lerp(inbound, other.inbound, t)!,
      outbound: Color.lerp(outbound, other.outbound, t)!,
      ringTrack: Color.lerp(ringTrack, other.ringTrack, t)!,
      tint: t < 0.5 ? tint : other.tint,
    );
  }

  /// Literal mirror of the semantic palette for the native Windows chrome.
  static const VoidlineTokens _light = VoidlineTokens(
    canvas: Color(0xFFFAF8FF),
    hairline: Color(0xFFC3C6D6),
    hairlineStrong: Color(0xFF737785),
    brand: Color(0xFF0056D2),
    brandSoft: Color(0xFFDAE2FF),
    success: Color(0xFF1B6E45),
    caution: Color(0xFF8A5A00),
    danger: Color(0xFFBA1A1A),
    inbound: Color(0xFF00687A),
    outbound: Color(0xFFB3266E),
    ringTrack: Color(0xFFC3C6D6),
    tint: 0.14,
  );

  static const VoidlineTokens _dark = VoidlineTokens(
    canvas: Color(0xFF10131C),
    hairline: Color(0xFF434654),
    hairlineStrong: Color(0xFF8D909F),
    brand: Color(0xFFB2C5FF),
    brandSoft: Color(0xFF0040A1),
    success: Color(0xFF7ED9A8),
    caution: Color(0xFFF2B24C),
    danger: Color(0xFFFFB4AB),
    inbound: Color(0xFF82D3E6),
    outbound: Color(0xFFFFB1CE),
    ringTrack: Color(0xFF434654),
    tint: 0.18,
  );
}

/// Elevation is tonal. In light mode a pale canvas surrounds white sheets.
/// Dark themes lift the sheets one level above the canvas instead.
extension VoidlineSurfaces on ColorScheme {
  Color get sheet =>
      brightness == Brightness.dark ? surfaceContainer : surfaceContainerLowest;

  Color get inset => brightness == Brightness.dark
      ? surfaceContainerHigh
      : surfaceContainerLow;

  LinearGradient get heroGradient => LinearGradient(
    begin: AlignmentDirectional.topStart,
    end: AlignmentDirectional.bottomEnd,
    colors: [
      Color.lerp(
        sheet,
        primaryContainer,
        brightness == Brightness.dark ? .56 : .90,
      )!,
      Color.lerp(
        sheet,
        secondaryContainer,
        brightness == Brightness.dark ? .35 : .51,
      )!,
    ],
  );
}

/// The Voidline Material 3 Expressive theme.
class VoidlineTheme {
  const VoidlineTheme._();

  static final Map<(Brightness, TargetPlatform, ColorScheme), ThemeData>
  _themes = {};
  static final Map<ColorScheme, M3EThemeData> _expressiveM3E = {};
  static final Map<ColorScheme, ExpressiveThemeData> _expressive = {};

  /// Brand fallback expressive theme, used when Monet colour is unavailable or
  /// switched off.
  static final ExpressiveThemeData expressive = ExpressiveThemeData.fromSeed(
    seedColor: VoidlineColors.seed,
    shapeType: ExpressiveShapeType.rounded,
    vibrancy: 0.22,
    lightColorScheme: _lightScheme,
    darkColorScheme: _darkScheme,
  );

  /// Built-in blue light theme, optionally built from a dynamic [scheme].
  static ThemeData light({ColorScheme? scheme}) =>
      _cached(Brightness.light, scheme);

  /// Built-in blue dark theme, optionally built from a dynamic [scheme].
  static ThemeData dark({ColorScheme? scheme}) =>
      _cached(Brightness.dark, scheme);

  static ThemeData _cached(Brightness brightness, ColorScheme? scheme) {
    final ColorScheme fallback = brightness == Brightness.dark
        ? _darkScheme
        : _lightScheme;
    final ColorScheme resolved =
        scheme == null || scheme.brightness != brightness ? fallback : scheme;
    final key = (brightness, defaultTargetPlatform, resolved);
    return _themes.putIfAbsent(key, () => _build(resolved));
  }

  /// Expressive tokens for the resolved theme, following dynamic colours when
  /// Monet is active.
  static ExpressiveThemeData expressiveFor(ColorScheme scheme) {
    final ColorScheme fallback = scheme.brightness == Brightness.dark
        ? _darkScheme
        : _lightScheme;
    if (scheme == fallback) return expressive;
    return _expressive.putIfAbsent(
      scheme,
      () => ExpressiveThemeData.fromSeed(
        seedColor: scheme.primary,
        shapeType: ExpressiveShapeType.rounded,
        vibrancy: 0.22,
        lightColorScheme: scheme,
        darkColorScheme: scheme,
      ),
    );
  }

  static M3EThemeData expressiveThemeOf(ColorScheme scheme) =>
      _expressiveM3E.putIfAbsent(scheme, () => _buildM3E(scheme));

  static const ColorScheme _lightScheme = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF0056D2),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFDAE2FF),
    onPrimaryContainer: Color(0xFF0040A1),
    secondary: Color(0xFF5B5B7E),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFE1DFFF),
    onSecondaryContainer: Color(0xFF434465),
    tertiary: Color(0xFF655688),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFE9DDFF),
    onTertiaryContainer: Color(0xFF4D3F6F),
    error: Color(0xFFBA1A1A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF93000A),
    surface: Color(0xFFFAF8FF),
    onSurface: Color(0xFF181B25),
    onSurfaceVariant: Color(0xFF434654),
    surfaceDim: Color(0xFFD8D9E7),
    surfaceBright: Color(0xFFFAF8FF),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFF2F3FF),
    surfaceContainer: Color(0xFFECEDFB),
    surfaceContainerHigh: Color(0xFFE6E7F5),
    surfaceContainerHighest: Color(0xFFE0E2EF),
    outline: Color(0xFF737785),
    outlineVariant: Color(0xFFC3C6D6),
    shadow: Color(0xFF000000),
    scrim: Color(0xFF000000),
    inverseSurface: Color(0xFF2D303A),
    onInverseSurface: Color(0xFFEFF0FE),
    inversePrimary: Color(0xFFB2C5FF),
    surfaceTint: Color(0x00000000),
  );

  static const ColorScheme _darkScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFB2C5FF),
    onPrimary: Color(0xFF002B72),
    primaryContainer: Color(0xFF0040A1),
    onPrimaryContainer: Color(0xFFDAE2FF),
    secondary: Color(0xFFC4C3EB),
    onSecondary: Color(0xFF2D2D4D),
    secondaryContainer: Color(0xFF434465),
    onSecondaryContainer: Color(0xFFE1DFFF),
    tertiary: Color(0xFFD0BEF6),
    onTertiary: Color(0xFF362856),
    tertiaryContainer: Color(0xFF4D3F6F),
    onTertiaryContainer: Color(0xFFE9DDFF),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorContainer: Color(0xFF93000A),
    onErrorContainer: Color(0xFFFFDAD6),
    surface: Color(0xFF10131C),
    onSurface: Color(0xFFE0E2EF),
    onSurfaceVariant: Color(0xFFC3C6D6),
    surfaceDim: Color(0xFF10131C),
    surfaceBright: Color(0xFF363943),
    surfaceContainerLowest: Color(0xFF0B0E17),
    surfaceContainerLow: Color(0xFF181B25),
    surfaceContainer: Color(0xFF1C1F29),
    surfaceContainerHigh: Color(0xFF272A34),
    surfaceContainerHighest: Color(0xFF32343F),
    outline: Color(0xFF8D909F),
    outlineVariant: Color(0xFF434654),
    shadow: Color(0xFF000000),
    scrim: Color(0xFF000000),
    inverseSurface: Color(0xFFE0E2EF),
    onInverseSurface: Color(0xFF2D303A),
    inversePrimary: Color(0xFF0056D2),
    surfaceTint: Color(0x00000000),
  );

  /// Digits share one advance width in every bundled face that supports it.
  static const List<FontFeature> tabularFigures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static TextStyle mono(
    BuildContext context, {
    double? size,
    FontWeight weight = FontWeight.w400,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: VoidlineFonts.mono,
      fontFamilyFallback: VoidlineFonts.monoFallback,
      fontSize: size ?? 13,
      fontWeight: weight,
      height: 1.35,
      letterSpacing: 0,
      color: color ?? Theme.of(context).colorScheme.onSurface,
    );
  }

  static TextStyle address(
    BuildContext context, {
    double? size,
    FontWeight weight = FontWeight.w400,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: VoidlineFonts.body,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: size ?? 13,
      fontWeight: weight,
      height: 1.35,
      letterSpacing: 0,
      fontFeatures: tabularFigures,
      color: color ?? Theme.of(context).colorScheme.onSurface,
    );
  }

  static TextStyle readout(
    BuildContext context, {
    double? size,
    FontWeight weight = FontWeight.w600,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: VoidlineFonts.display,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: size ?? 13.5,
      fontWeight: weight,
      height: 1.3,
      letterSpacing: 0,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
      color: color ?? Theme.of(context).colorScheme.onSurface,
    );
  }

  static const TextTheme _textTheme = TextTheme(
    displayLarge: TextStyle(
      fontFamily: VoidlineFonts.display,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 44,
      fontWeight: FontWeight.w700,
      letterSpacing: -1.8,
      height: 1.05,
    ),
    displayMedium: TextStyle(
      fontFamily: VoidlineFonts.display,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 36,
      fontWeight: FontWeight.w700,
      letterSpacing: -1.2,
      height: 1.08,
    ),
    displaySmall: TextStyle(
      fontFamily: VoidlineFonts.display,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 29,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.8,
      height: 1.12,
    ),
    headlineLarge: TextStyle(
      fontFamily: VoidlineFonts.display,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 26,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.6,
      height: 1.15,
    ),
    headlineMedium: TextStyle(
      fontFamily: VoidlineFonts.display,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 23,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
      height: 1.18,
    ),
    headlineSmall: TextStyle(
      fontFamily: VoidlineFonts.display,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 19,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.2,
      height: 1.22,
    ),
    titleLarge: TextStyle(
      fontFamily: VoidlineFonts.display,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 17,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.2,
      height: 1.25,
    ),
    titleMedium: TextStyle(
      fontFamily: VoidlineFonts.body,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 15,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.05,
      height: 1.3,
    ),
    titleSmall: TextStyle(
      fontFamily: VoidlineFonts.body,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 13,
      fontWeight: FontWeight.w700,
      letterSpacing: 0,
      height: 1.3,
    ),
    bodyLarge: TextStyle(
      fontFamily: VoidlineFonts.body,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 14.5,
      fontWeight: FontWeight.w400,
      height: 1.5,
    ),
    bodyMedium: TextStyle(
      fontFamily: VoidlineFonts.body,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 13,
      fontWeight: FontWeight.w400,
      height: 1.45,
    ),
    bodySmall: TextStyle(
      fontFamily: VoidlineFonts.body,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 12,
      fontWeight: FontWeight.w400,
      height: 1.4,
    ),
    labelLarge: TextStyle(
      fontFamily: VoidlineFonts.body,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 13.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.1,
      height: 1.2,
    ),
    labelMedium: TextStyle(
      fontFamily: VoidlineFonts.body,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.2,
      height: 1.2,
    ),
    labelSmall: TextStyle(
      fontFamily: VoidlineFonts.body,
      fontFamilyFallback: VoidlineFonts.fallback,
      fontSize: 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.8,
      height: 1.2,
    ),
  );

  static ThemeData _build(ColorScheme scheme) {
    final Brightness brightness = scheme.brightness;
    final VoidlineTokens tokens = VoidlineTokens.fromColorScheme(scheme);
    final TextTheme text = _textTheme.apply(
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );
    final ThemeData base = ExpressiveComponentThemes.apply(
      ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        brightness: brightness,
        textTheme: text,
        scaffoldBackgroundColor: tokens.canvas,
        canvasColor: tokens.canvas,
      ),
    );
    final field = OutlineInputBorder(
      borderRadius: BorderRadius.circular(VoidlineRadii.control),
      borderSide: BorderSide(
        color: scheme.outlineVariant.withValues(alpha: .68),
      ),
    );

    return base.copyWith(
      platform: defaultTargetPlatform,
      splashFactory: InkSparkle.splashFactory,
      scaffoldBackgroundColor: tokens.canvas,
      canvasColor: tokens.canvas,
      textTheme: text,
      primaryTextTheme: text,
      extensions: <ThemeExtension<dynamic>>[tokens],
      dividerColor: tokens.hairline,
      dividerTheme: DividerThemeData(
        color: tokens.hairline,
        thickness: 1,
        space: 1,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: VoidlinePageTransitionsBuilder(),
          TargetPlatform.iOS: VoidlinePageTransitionsBuilder(),
          TargetPlatform.linux: VoidlinePageTransitionsBuilder(),
          TargetPlatform.macOS: VoidlinePageTransitionsBuilder(),
          TargetPlatform.windows: VoidlinePageTransitionsBuilder(),
          TargetPlatform.fuchsia: VoidlinePageTransitionsBuilder(),
        },
      ),
      cardTheme: CardThemeData(
        color: scheme.sheet,
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(VoidlineRadii.card),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.inset,
        hintStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        labelStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        floatingLabelStyle: text.labelMedium?.copyWith(color: scheme.primary),
        helperStyle: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        errorStyle: text.bodySmall?.copyWith(color: scheme.error),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        border: field,
        enabledBorder: field,
        disabledBorder: field.copyWith(borderSide: BorderSide.none),
        focusedBorder: field.copyWith(
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
        errorBorder: field.copyWith(
          borderSide: BorderSide(color: scheme.error),
        ),
        focusedErrorBorder: field.copyWith(
          borderSide: BorderSide(color: scheme.error, width: 2),
        ),
        isDense: false,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 13),
          textStyle: text.labelLarge,
          shape: const StadiumBorder(),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
          textStyle: text.labelLarge,
          foregroundColor: scheme.onSurface,
          side: BorderSide(color: scheme.outlineVariant),
          shape: const StadiumBorder(),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          textStyle: text.labelLarge,
          shape: const StadiumBorder(),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(VoidlineRadii.chip),
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          textStyle: text.labelLarge,
          side: BorderSide(color: scheme.outlineVariant),
          backgroundColor: scheme.sheet,
          selectedBackgroundColor: scheme.primaryContainer,
          selectedForegroundColor: scheme.onPrimaryContainer,
          foregroundColor: scheme.onSurfaceVariant,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(VoidlineRadii.control),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(VoidlineRadii.chip),
        ),
        backgroundColor: scheme.inset,
        selectedColor: scheme.primaryContainer,
        secondarySelectedColor: scheme.primaryContainer,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .65)),
        labelStyle: text.labelMedium,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: tokens.canvas,
        indicatorColor: scheme.primary,
        indicatorShape: const StadiumBorder(),
        selectedIconTheme: IconThemeData(color: scheme.onPrimary, size: 23),
        unselectedIconTheme: IconThemeData(
          color: scheme.onSurfaceVariant,
          size: 23,
        ),
        selectedLabelTextStyle: text.labelLarge?.copyWith(
          color: scheme.primary,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelTextStyle: text.labelLarge?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
        useIndicator: true,
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 66,
        backgroundColor: scheme.sheet,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: scheme.primary,
        indicatorShape: const StadiumBorder(),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? text.labelMedium?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w800,
                )
              : text.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 23,
            color: states.contains(WidgetState.selected)
                ? scheme.onPrimary
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbIcon: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Icon(Icons.check_rounded, size: 16, color: scheme.primary)
              : null,
        ),
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? scheme.onSurface.withValues(alpha: .38)
              : states.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.outline,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? scheme.onSurface.withValues(alpha: .12)
              : states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.transparent
              : scheme.outline,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(VoidlineRadii.checkbox),
        ),
        side: BorderSide(color: scheme.outline, width: 2),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        minLeadingWidth: 36,
        horizontalTitleGap: 12,
        titleTextStyle: text.titleMedium,
        subtitleTextStyle: text.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(VoidlineRadii.control),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.sheet,
        surfaceTintColor: Colors.transparent,
        elevation: 3,
        titleTextStyle: text.headlineSmall,
        contentTextStyle: text.bodyMedium,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(VoidlineRadii.card + 4),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.sheet,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll<Color>(
            scheme.surfaceContainer,
          ),
          surfaceTintColor: const WidgetStatePropertyAll<Color>(
            Colors.transparent,
          ),
          shape: WidgetStatePropertyAll<OutlinedBorder>(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(VoidlineRadii.control),
            ),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(VoidlineRadii.control),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(VoidlineRadii.control),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 350),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        textStyle: text.bodySmall?.copyWith(color: scheme.onInverseSurface),
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(VoidlineRadii.chip),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.canvas,
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.headlineSmall,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
        circularTrackColor: scheme.surfaceContainerHighest,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: scheme.primary,
        selectionColor: scheme.primary.withValues(alpha: 0.24),
        selectionHandleColor: scheme.primary,
      ),
      visualDensity: VisualDensity.standard,
    );
  }

  static M3EThemeData _buildM3E(ColorScheme scheme) {
    return M3EThemeData(
      colorScheme: M3EColorScheme.fromColorScheme(scheme),
      typography: M3ETypography(
        baseline: M3ETypeScale.baseline().apply(
          typeface: const M3ETypefaceConfig(
            brand: VoidlineFonts.display,
            plain: VoidlineFonts.body,
          ),
          fontFamilyFallback: VoidlineFonts.fallback,
        ),
        emphasized: M3ETypeScale.emphasized().apply(
          typeface: const M3ETypefaceConfig(
            brand: VoidlineFonts.display,
            plain: VoidlineFonts.body,
          ),
          fontFamilyFallback: VoidlineFonts.fallback,
        ),
      ),
    );
  }
}

/// Installs the Material 3 Expressive token scope inside a [MaterialApp]
/// builder, deriving tokens from the resolved Material theme so dynamic Monet
/// colours reach every expressive component.
class VoidlineThemeScope extends StatelessWidget {
  const VoidlineThemeScope({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ExpressiveTheme(
      data: VoidlineTheme.expressiveFor(scheme),
      child: M3ETheme(
        data: VoidlineTheme.expressiveThemeOf(scheme),
        child: child,
      ),
    );
  }
}
