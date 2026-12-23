import 'package:prism_ui/prism_ui.dart' as prism;

/// App navigation glyphs drawn on Prism UI's stroke engine.
abstract final class VoidlineGlyphs {
  static const prism.Glyph home = prism.Glyph([
    prism.GlyphPath(
      'M3.5 10.8 12 3.8l8.5 7V20a1 1 0 0 1-1 1h-5v-6.7h-5V21h-5a1 1 0 0 1-1-1Z',
    ),
    prism.GlyphPolyline([
      prism.GlyphVertex(9, 20.4),
      prism.GlyphVertex(9, 13.7),
      prism.GlyphVertex(15, 13.7),
      prism.GlyphVertex(15, 20.4),
    ], role: prism.GlyphRole.detail),
  ]);

  static const prism.Glyph profiles = prism.Glyph([
    prism.GlyphBox(8.2, 3.2, 20.8, 15.2, 3.2),
    prism.GlyphBox(3.2, 8.6, 15.8, 20.6, 3.2),
    prism.GlyphPolyline([
      prism.GlyphVertex(11.5, 5.2),
      prism.GlyphVertex(18.8, 5.2),
      prism.GlyphVertex(18.8, 12.4),
    ], role: prism.GlyphRole.detail),
  ]);

  static const prism.Glyph proxy = prism.Glyph([
    prism.GlyphCircle(12, 12, 8.6),
    prism.GlyphPolyline([
      prism.GlyphVertex(3.6, 12),
      prism.GlyphVertex(20.4, 12),
    ], role: prism.GlyphRole.detail),
    prism.GlyphPath(
      'M12 3.4c-3 2.4-3 14.8 0 17.2 3-2.4 3-14.8 0-17.2Z',
      role: prism.GlyphRole.detail,
    ),
  ]);

  static const prism.Glyph settings = prism.Glyph([
    prism.GlyphPolyline([
      prism.GlyphVertex(4, 6),
      prism.GlyphVertex(20, 6),
    ], role: prism.GlyphRole.line),
    prism.GlyphPolyline([
      prism.GlyphVertex(4, 12),
      prism.GlyphVertex(20, 12),
    ], role: prism.GlyphRole.line),
    prism.GlyphPolyline([
      prism.GlyphVertex(4, 18),
      prism.GlyphVertex(20, 18),
    ], role: prism.GlyphRole.line),
    prism.GlyphCircle(9, 6, 2.6, solid: true),
    prism.GlyphCircle(15.5, 12, 2.6, solid: true),
    prism.GlyphCircle(8.5, 18, 2.6, solid: true),
  ]);
}
