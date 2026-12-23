import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import '../ui/prism.dart' as prism;

import 'usque_motion.dart';

/// Typeface roles.
///
/// Space Grotesk carries display copy and readouts, Manrope carries the
/// interface, IBM Plex Mono carries machine values such as addresses, ports,
/// and keys. CJK, Hangul, and Arabic-script glyphs fall through to platform
/// families.
class UsqueFonts {
  const UsqueFonts._();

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

/// Corner radii. Prism UI's superellipse corners replace the old plate radii.
class UsqueRadii {
  const UsqueRadii._();

  static const double card = 20;
  static const double control = 16;
  static const double chip = 8;
  static const double pill = 1000;
}

/// Spacing steps on a 4-pixel grid. Layouts pick a step rather than a value,
/// so neighbouring sections keep one rhythm.
class UsqueSpace {
  const UsqueSpace._();

  static const double xxs = 4;
  static const double xs = 8;
  static const double s = 12;
  static const double m = 16;
  static const double l = 24;
  static const double xl = 32;
  static const double xxl = 40;
}

class UsqueColors {
  const UsqueColors._();

  /// Legacy alias for the light brand accent; themed decoration uses tokens.
  static const Color orange = ember;

  /// Seed colour for both Material and Prism schemes. Reaches 4.5:1 on white.
  static const Color ember = Color(0xFFC2500C);

  /// Legacy alias for the dark brand accent.
  static const Color emberLight = Color(0xFFFFA45C);

  static const Color ink = Color(0xFF1C1B18);
  static const Color canvas = Color(0xFFF5F4F1);
  static const Color canvasDark = Color(0xFF0E0E10);

  static const Color success = Color(0xFF128257);
  static const Color successLight = Color(0xFF4ADE9C);
  static const Color caution = Color(0xFFA15C00);
  static const Color cautionLight = Color(0xFFF2B24C);
  static const Color danger = Color(0xFFB3261E);
  static const Color dangerLight = Color(0xFFFFB4AB);

  static const Color inbound = Color(0xFF17708C);
  static const Color inboundLight = Color(0xFF7FCEE8);

  /// Upload traffic. A violet hue keeps data apart from the orange interactive
  /// accent; contrast on each canvas matches [inbound].
  static const Color outbound = Color(0xFF7A4CC9);
  static const Color outboundLight = Color(0xFFC4A5FF);

  /// Legacy alias; new code should use [caution].
  static const Color warning = caution;
}

/// Semantic colours derived from Prism UI's seeded scheme.
@immutable
class UsqueTokens extends ThemeExtension<UsqueTokens> {
  const UsqueTokens({
    required this.canvas,
    required this.surface,
    required this.field,
    required this.pressed,
    required this.ink,
    required this.muted,
    required this.hairline,
    required this.hairlineStrong,
    required this.brand,
    required this.brandSoft,
    required this.onBrand,
    required this.success,
    required this.caution,
    required this.danger,
    required this.onDanger,
    required this.inbound,
    required this.outbound,
    required this.ringTrack,
    required this.tint,
  });

  final Color canvas;
  final Color surface;
  final Color field;
  final Color pressed;
  final Color ink;
  final Color muted;
  final Color hairline;
  final Color hairlineStrong;
  final Color brand;
  final Color brandSoft;
  final Color onBrand;
  final Color success;
  final Color caution;
  final Color danger;
  final Color onDanger;
  final Color inbound;
  final Color outbound;
  final Color ringTrack;
  final double tint;

  static UsqueTokens of(BuildContext context) {
    final UsqueTokens? tokens = Theme.of(context).extension<UsqueTokens>();
    assert(
      tokens != null,
      'UsqueTokens missing from Theme; use UsqueTheme.light/dark',
    );
    return tokens ?? _light;
  }

  static UsqueTokens forBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? _dark : _light;

  @override
  UsqueTokens copyWith({
    Color? canvas,
    Color? surface,
    Color? field,
    Color? pressed,
    Color? ink,
    Color? muted,
    Color? hairline,
    Color? hairlineStrong,
    Color? brand,
    Color? brandSoft,
    Color? onBrand,
    Color? success,
    Color? caution,
    Color? danger,
    Color? onDanger,
    Color? inbound,
    Color? outbound,
    Color? ringTrack,
    double? tint,
  }) {
    return UsqueTokens(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      field: field ?? this.field,
      pressed: pressed ?? this.pressed,
      ink: ink ?? this.ink,
      muted: muted ?? this.muted,
      hairline: hairline ?? this.hairline,
      hairlineStrong: hairlineStrong ?? this.hairlineStrong,
      brand: brand ?? this.brand,
      brandSoft: brandSoft ?? this.brandSoft,
      onBrand: onBrand ?? this.onBrand,
      success: success ?? this.success,
      caution: caution ?? this.caution,
      danger: danger ?? this.danger,
      onDanger: onDanger ?? this.onDanger,
      inbound: inbound ?? this.inbound,
      outbound: outbound ?? this.outbound,
      ringTrack: ringTrack ?? this.ringTrack,
      tint: tint ?? this.tint,
    );
  }

  @override
  UsqueTokens lerp(covariant UsqueTokens? other, double t) {
    if (other == null) return this;
    return UsqueTokens(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      field: Color.lerp(field, other.field, t)!,
      pressed: Color.lerp(pressed, other.pressed, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      hairlineStrong: Color.lerp(hairlineStrong, other.hairlineStrong, t)!,
      brand: Color.lerp(brand, other.brand, t)!,
      brandSoft: Color.lerp(brandSoft, other.brandSoft, t)!,
      onBrand: Color.lerp(onBrand, other.onBrand, t)!,
      success: Color.lerp(success, other.success, t)!,
      caution: Color.lerp(caution, other.caution, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      onDanger: Color.lerp(onDanger, other.onDanger, t)!,
      inbound: Color.lerp(inbound, other.inbound, t)!,
      outbound: Color.lerp(outbound, other.outbound, t)!,
      ringTrack: Color.lerp(ringTrack, other.ringTrack, t)!,
      tint: t < 0.5 ? tint : other.tint,
    );
  }

  /// Semantic palette shared with the Windows setup and uninstall windows.
  /// These are the Prism seeded-scheme values for the brand seed; the test in
  /// tool/test_windows_setup_tokens.py keeps the native tokens in sync.
  static const UsqueTokens _light = UsqueTokens(
    canvas: Color(0xFFF6ECE8),
    surface: Color(0xFFFFF8F6),
    field: Color(0xFFFCF1EE),
    pressed: Color(0xFFF0E6E3),
    ink: Color(0xFF251914),
    muted: Color(0xFF584239),
    hairline: Color(0xFFD0C4C0),
    hairlineStrong: Color(0xFF8B7267),
    brand: Color(0xFFC2500C),
    brandSoft: Color(0xFFF0D9CE),
    onBrand: Color(0xFFFFFFFF),
    success: UsqueColors.success,
    caution: UsqueColors.caution,
    danger: UsqueColors.danger,
    onDanger: Color(0xFFFFFFFF),
    inbound: UsqueColors.inbound,
    outbound: UsqueColors.outbound,
    ringTrack: Color(0xFFD0C4C0),
    tint: 0.12,
  );

  static const UsqueTokens _dark = UsqueTokens(
    canvas: Color(0xFF171211),
    surface: Color(0xFF171211),
    field: Color(0xFF1F1B19),
    pressed: Color(0xFF37312F),
    ink: Color(0xFFFFF4F1),
    muted: Color(0xFFDFC0B4),
    hairline: Color(0xFF4D4542),
    hairlineStrong: Color(0xFFA68B80),
    brand: Color(0xFFCC5715),
    brandSoft: Color(0xFF442D21),
    onBrand: Color(0xFFFFFFFF),
    success: UsqueColors.successLight,
    caution: UsqueColors.cautionLight,
    danger: UsqueColors.dangerLight,
    onDanger: Color(0xFF690005),
    inbound: UsqueColors.inboundLight,
    outbound: UsqueColors.outboundLight,
    ringTrack: Color(0xFF4D4542),
    tint: 0.16,
  );
}

/// The Voidline Material theme, seeded from one colour through Prism UI.
class UsqueTheme {
  const UsqueTheme._();

  static final Map<Brightness, prism.ColorScheme> _prismSchemes = {};
  static final Map<(Brightness, TargetPlatform), ThemeData> _materialThemes =
      {};

  static prism.ColorScheme prismScheme(Brightness brightness) =>
      _prismSchemes.putIfAbsent(
        brightness,
        () => prism.seededColorScheme(
          seedColor: UsqueColors.ember,
          brightness: brightness,
          style: prism.ColorStyle.vivid,
        ),
      );

  static prism.ThemeData prismTheme(Brightness brightness) => prism.ThemeData(
    colorScheme: prismScheme(brightness),
    fontFamily: UsqueFonts.body,
    fontFamilyFallback: UsqueFonts.fallback,
  );

  static ThemeData light() {
    final key = (Brightness.light, defaultTargetPlatform);
    return _materialThemes.putIfAbsent(key, () => _build(Brightness.light));
  }

  static ThemeData dark() {
    final key = (Brightness.dark, defaultTargetPlatform);
    return _materialThemes.putIfAbsent(key, () => _build(Brightness.dark));
  }

  static const List<FontFeature> tabularFigures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  /// Opaque machine text: keys, hashes, identifiers, package names,
  /// configuration and logs. Addresses and counts use [address].
  static TextStyle mono(
    BuildContext context, {
    double? size,
    FontWeight weight = FontWeight.w400,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: UsqueFonts.mono,
      fontFamilyFallback: UsqueFonts.monoFallback,
      fontSize: size ?? 13,
      fontWeight: weight,
      height: 1.35,
      letterSpacing: 0,
      color: color ?? Theme.of(context).colorScheme.onSurface,
    );
  }

  /// Addresses, ports, versions and counts. The body face with tabular figures
  /// keeps digits aligned without a typewriter texture beside the UI text.
  static TextStyle address(
    BuildContext context, {
    double? size,
    FontWeight weight = FontWeight.w400,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: UsqueFonts.body,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: size ?? 13,
      fontWeight: weight,
      height: 1.35,
      letterSpacing: 0,
      fontFeatures: tabularFigures,
      color: color ?? Theme.of(context).colorScheme.onSurface,
    );
  }

  /// Live readouts such as rates, protocols and durations. Tabular figures
  /// keep changing digits from shifting adjacent text.
  static TextStyle readout(
    BuildContext context, {
    double? size,
    FontWeight weight = FontWeight.w600,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: UsqueFonts.display,
      fontFamilyFallback: UsqueFonts.fallback,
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
      fontFamily: UsqueFonts.display,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 44,
      fontWeight: FontWeight.w600,
      letterSpacing: -1.6,
      height: 1.05,
    ),
    displayMedium: TextStyle(
      fontFamily: UsqueFonts.display,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 36,
      fontWeight: FontWeight.w600,
      letterSpacing: -1.2,
      height: 1.08,
    ),
    displaySmall: TextStyle(
      fontFamily: UsqueFonts.display,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 29,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.9,
      height: 1.1,
    ),
    headlineLarge: TextStyle(
      fontFamily: UsqueFonts.display,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 26,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.7,
      height: 1.14,
    ),
    headlineMedium: TextStyle(
      fontFamily: UsqueFonts.display,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 23,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.5,
      height: 1.18,
    ),
    headlineSmall: TextStyle(
      fontFamily: UsqueFonts.display,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 19,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.3,
      height: 1.2,
    ),
    titleLarge: TextStyle(
      fontFamily: UsqueFonts.display,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 17,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
      height: 1.25,
    ),
    titleMedium: TextStyle(
      fontFamily: UsqueFonts.body,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 14.5,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.05,
      height: 1.3,
    ),
    titleSmall: TextStyle(
      fontFamily: UsqueFonts.body,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 13,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      height: 1.3,
    ),
    bodyLarge: TextStyle(
      fontFamily: UsqueFonts.body,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 14.5,
      fontWeight: FontWeight.w400,
      height: 1.5,
    ),
    bodyMedium: TextStyle(
      fontFamily: UsqueFonts.body,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 13,
      fontWeight: FontWeight.w400,
      height: 1.45,
    ),
    bodySmall: TextStyle(
      fontFamily: UsqueFonts.body,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 12,
      fontWeight: FontWeight.w400,
      height: 1.4,
    ),
    labelLarge: TextStyle(
      fontFamily: UsqueFonts.body,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.1,
      height: 1.2,
    ),
    labelMedium: TextStyle(
      fontFamily: UsqueFonts.body,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 12,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
      height: 1.2,
    ),
    labelSmall: TextStyle(
      fontFamily: UsqueFonts.body,
      fontFamilyFallback: UsqueFonts.fallback,
      fontSize: 10.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.9,
      height: 1.2,
    ),
  );

  static Color _onColor(Color color) =>
      prism.ThemeData.estimateBrightnessForColor(color) == Brightness.light
      ? const Color(0xFF1C1B18)
      : Colors.white;

  static ColorScheme _materialScheme(
    prism.ColorScheme source,
    UsqueTokens tokens,
  ) {
    return ColorScheme(
      brightness: source.brightness,
      primary: tokens.brand,
      onPrimary: tokens.onBrand,
      primaryContainer: source.primaryContainer,
      onPrimaryContainer: source.onPrimaryContainer,
      secondary: source.secondary,
      onSecondary: _onColor(source.secondary),
      secondaryContainer: source.secondaryContainer,
      onSecondaryContainer: source.onSecondaryContainer,
      tertiary: source.tertiary,
      onTertiary: _onColor(source.tertiary),
      tertiaryContainer: source.tertiaryContainer,
      onTertiaryContainer: source.onTertiaryContainer,
      error: source.error,
      onError: tokens.onDanger,
      errorContainer: source.errorContainer,
      onErrorContainer: source.onErrorContainer,
      surface: tokens.surface,
      onSurface: tokens.ink,
      onSurfaceVariant: tokens.muted,
      surfaceDim: source.surfaceContainerLowest,
      surfaceBright: source.surfaceBright,
      surfaceContainerLowest: source.surfaceContainerLowest,
      surfaceContainerLow: tokens.field,
      surfaceContainer: source.surfaceContainer,
      surfaceContainerHigh: tokens.pressed,
      surfaceContainerHighest: source.surfaceContainerHighest,
      outline: tokens.hairlineStrong,
      outlineVariant: tokens.hairline,
      shadow: source.shadow,
      scrim: source.scrim,
      inverseSurface: source.inverseSurface,
      onInverseSurface: source.onInverseSurface,
      inversePrimary: source.inversePrimary,
      surfaceTint: Colors.transparent,
    );
  }

  static ThemeData _build(Brightness brightness) {
    final sourceScheme = prismScheme(brightness);
    final tokens = UsqueTokens.forBrightness(brightness);
    final scheme = _materialScheme(sourceScheme, tokens);
    final text = _textTheme.apply(
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );
    final card = prism.SurfaceLevel.card.colorOf(sourceScheme);
    final field = prism.SurfaceLevel.inset.colorOf(sourceScheme);
    final outline = BorderSide(color: sourceScheme.outline);

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: brightness,
      scaffoldBackgroundColor: tokens.canvas,
      canvasColor: tokens.canvas,
      splashFactory: NoSplash.splashFactory,
      visualDensity: VisualDensity.standard,
      textTheme: text,
      primaryTextTheme: text,
      extensions: <ThemeExtension<dynamic>>[tokens],
      dividerColor: tokens.hairline,
      dividerTheme: DividerThemeData(
        color: tokens.hairline,
        thickness: 1,
        space: 1,
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: prism.AppShape.all(prism.AppCorner.lg),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: field,
        hintStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        labelStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        floatingLabelStyle: text.labelMedium?.copyWith(color: scheme.primary),
        helperStyle: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        errorStyle: text.bodySmall?.copyWith(color: scheme.error),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        border: _fieldBorder(outline.color),
        enabledBorder: _fieldBorder(outline.color),
        disabledBorder: _fieldBorder(outline.color.withValues(alpha: 0.45)),
        focusedBorder: _fieldBorder(scheme.primary, width: 1.8),
        errorBorder: _fieldBorder(scheme.error),
        focusedErrorBorder: _fieldBorder(scheme.error, width: 1.8),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: text.labelLarge,
          shape: prism.AppShape.all(prism.AppCorner.md),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: text.labelLarge,
          foregroundColor: scheme.onSurface,
          side: outline,
          shape: prism.AppShape.all(prism.AppCorner.md),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          textStyle: text.labelLarge,
          shape: prism.AppShape.all(prism.AppCorner.sm),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          shape: prism.AppShape.all(prism.AppCorner.sm),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          textStyle: text.labelLarge,
          side: outline,
          selectedBackgroundColor: scheme.primary.withValues(
            alpha: tokens.tint,
          ),
          selectedForegroundColor: scheme.primary,
          shape: prism.AppShape.all(prism.AppCorner.md),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: tokens.canvas,
        indicatorColor: scheme.primary.withValues(alpha: tokens.tint),
        indicatorShape: prism.AppShape.all(prism.AppCorner.md),
        selectedIconTheme: IconThemeData(color: scheme.primary, size: 21),
        unselectedIconTheme: IconThemeData(
          color: scheme.onSurfaceVariant,
          size: 21,
        ),
        selectedLabelTextStyle: text.labelLarge?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelTextStyle: text.labelLarge?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        useIndicator: true,
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 66,
        backgroundColor: card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: scheme.primary.withValues(alpha: tokens.tint),
        indicatorShape: prism.AppShape.full,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? text.labelMedium?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w700,
                )
              : text.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 21,
            color: states.contains(WidgetState.selected)
                ? scheme.primary
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? scheme.onPrimary : null,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? scheme.primary : null,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.transparent
              : scheme.outline,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: prism.AppShape.all(prism.AppCorner.xs),
        side: BorderSide(color: scheme.outline, width: 1.6),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        titleTextStyle: text.bodyLarge,
        subtitleTextStyle: text.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        shape: prism.AppShape.all(prism.AppCorner.sm),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: prism.SurfaceLevel.card.colorOf(sourceScheme),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleTextStyle: text.headlineSmall,
        contentTextStyle: text.bodyMedium,
        shape: prism.AppShape.all(prism.AppCorner.alert),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll<Color>(card),
          surfaceTintColor: const WidgetStatePropertyAll<Color>(
            Colors.transparent,
          ),
          shape: WidgetStatePropertyAll<OutlinedBorder>(
            prism.AppShape.all(prism.AppCorner.md),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: card,
        surfaceTintColor: Colors.transparent,
        shape: prism.AppShape.all(prism.AppCorner.md),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
        shape: prism.AppShape.all(prism.AppCorner.md),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 400),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        textStyle: text.bodySmall?.copyWith(color: scheme.onInverseSurface),
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: prism.AppRadius.sm,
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
        linearTrackColor: tokens.hairline,
        circularTrackColor: Colors.transparent,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll<double>(8),
        radius: const Radius.circular(8),
        thumbColor: WidgetStatePropertyAll<Color>(
          scheme.onSurfaceVariant.withValues(alpha: 0.28),
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: UsquePageTransitionsBuilder(),
          TargetPlatform.windows: UsquePageTransitionsBuilder(),
          TargetPlatform.linux: UsquePageTransitionsBuilder(),
          TargetPlatform.macOS: UsquePageTransitionsBuilder(),
          TargetPlatform.iOS: UsquePageTransitionsBuilder(),
          TargetPlatform.fuchsia: UsquePageTransitionsBuilder(),
        },
      ),
    );
  }

  static OutlineInputBorder _fieldBorder(Color color, {double width = 1}) {
    return OutlineInputBorder(
      borderRadius: prism.AppRadius.md,
      borderSide: BorderSide(color: color, width: width),
    );
  }
}
