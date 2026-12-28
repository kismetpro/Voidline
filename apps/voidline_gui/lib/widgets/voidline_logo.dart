import 'package:material_ui/material_ui.dart';

/// The Voidline mark: a bold "V" whose rising arm becomes a lightning bolt.
///
/// The artwork lives in a 64 × 64 design box and is shared by the Flutter
/// painter, the checked-in SVG ([svgAsset]) and Android's vector adaptive icon.
abstract final class VoidlineLogoMark {
  /// Canonical vector source for the badge.
  static const String svgAsset = 'assets/branding/voidline-logo.svg';

  /// Transparent glyph-only vector source.
  static const String glyphAsset = 'assets/branding/voidline-mark.svg';

  /// Shell for the lightning "V" in the 64 × 64 design box.
  static const String pathData =
      'M7 5h14L34 37l5-17h-8l8-15h17L43 35h9L30 59h-6L7 5z';

  /// Builds the vector outline in design-box coordinates.
  static Path buildPath() => Path()
    ..moveTo(7, 5)
    ..lineTo(21, 5)
    ..lineTo(34, 37)
    ..lineTo(39, 20)
    ..lineTo(31, 20)
    ..lineTo(39, 5)
    ..lineTo(56, 5)
    ..lineTo(43, 35)
    ..lineTo(52, 35)
    ..lineTo(30, 59)
    ..lineTo(24, 59)
    ..close();
}

/// Shared brand artwork, drawn as a vector so it stays crisp at every size and
/// follows the active Material 3 (blue or Monet) colour scheme.
///
/// The containing heading normally supplies semantics; pass [semanticLabel]
/// only for standalone placements.
class VoidlineLogo extends StatelessWidget {
  const VoidlineLogo({required this.size, this.semanticLabel, super.key});

  /// Raster exports of [VoidlineLogoMark.svgAsset] kept for native packaging,
  /// README previews and golden fixtures. The widget itself draws vector paths.
  static const String lightAsset = 'assets/branding/voidline-ui-icon.png';
  static const String darkAsset = 'assets/branding/voidline-ui-icon-dark.png';

  static String assetFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkAsset : lightAsset;

  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color badge = scheme.primary;
    final Color badgeEnd = Color.lerp(scheme.primary, scheme.tertiary, 0.3)!;
    final Widget mark = SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _VoidlineLogoPainter(
          badgeStart: badge,
          badgeEnd: badgeEnd,
          glyph: scheme.onPrimary,
        ),
        isComplex: false,
        willChange: false,
      ),
    );
    if (semanticLabel == null) {
      return ExcludeSemantics(child: mark);
    }
    return Semantics(
      label: semanticLabel,
      image: true,
      child: ExcludeSemantics(child: mark),
    );
  }
}

class _VoidlineLogoPainter extends CustomPainter {
  const _VoidlineLogoPainter({
    required this.badgeStart,
    required this.badgeEnd,
    required this.glyph,
  });

  final Color badgeStart;
  final Color badgeEnd;
  final Color glyph;

  @override
  void paint(Canvas canvas, Size size) {
    final double scale = size.shortestSide / 64;
    if (scale <= 0) return;
    canvas.save();
    canvas.scale(scale, scale);

    final Rect disc = const Rect.fromLTWH(0, 0, 64, 64);
    final Paint badgePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[badgeStart, badgeEnd],
      ).createShader(disc);
    canvas.drawCircle(const Offset(32, 32), 32, badgePaint);

    final Paint glyphPaint = Paint()
      ..color = glyph
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawPath(VoidlineLogoMark.buildPath(), glyphPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _VoidlineLogoPainter oldDelegate) =>
      oldDelegate.badgeStart != badgeStart ||
      oldDelegate.badgeEnd != badgeEnd ||
      oldDelegate.glyph != glyph;
}
