import 'package:dynamic_color/dynamic_color.dart';
import 'package:material_ui/material_ui.dart';

/// Builds a subtree from the current Monet/dynamic light and dark schemes.
typedef VoidlineDynamicColorBuilder = Widget Function(
  ColorScheme? lightDynamic,
  ColorScheme? darkDynamic,
);

/// Resolves Material You (Monet) colours from the platform.
///
/// Android supplies its wallpaper [CorePalette]; Windows, macOS and GTK desktops
/// supply a system accent colour which seeds a vibrant tonal scheme. Both light
/// and dark results are harmonised and stripped of elevation tint so they match
/// Voidline's flat tonal surfaces. Every failure, including a missing plugin in
/// widget tests, resolves to `null` and leaves the built-in blue theme intact.
class VoidlineDynamicColorHost extends StatefulWidget {
  const VoidlineDynamicColorHost({
    required this.builder,
    this.enabled = true,
    super.key,
  });

  final VoidlineDynamicColorBuilder builder;
  final bool enabled;

  @override
  State<VoidlineDynamicColorHost> createState() =>
      _VoidlineDynamicColorHostState();
}

class _VoidlineDynamicColorHostState extends State<VoidlineDynamicColorHost>
    with WidgetsBindingObserver {
  ColorScheme? _light;
  ColorScheme? _dark;
  bool _requested = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.enabled) _refresh();
  }

  @override
  void didUpdateWidget(covariant VoidlineDynamicColorHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !oldWidget.enabled && !_requested) _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Wallpaper or accent changes should apply without restarting the app.
    if (state == AppLifecycleState.resumed && widget.enabled) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refresh() async {
    _requested = true;
    final int generation = ++_generation;
    ColorScheme? light;
    ColorScheme? dark;
    try {
      final palette = await DynamicColorPlugin.getCorePalette();
      if (palette != null) {
        light = _normalize(palette.toColorScheme());
        dark = _normalize(palette.toColorScheme(brightness: Brightness.dark));
      }
    } on Object {
      // Unsupported platform or missing plugin: try the accent fallback.
    }
    if (light == null) {
      try {
        final Color? accent = await DynamicColorPlugin.getAccentColor();
        if (accent != null) {
          light = _normalize(
            ColorScheme.fromSeed(
              seedColor: accent,
              dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
            ),
          );
          dark = _normalize(
            ColorScheme.fromSeed(
              seedColor: accent,
              brightness: Brightness.dark,
              dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
            ),
          );
        }
      } on Object {
        // No system accent available: keep the built-in Voidline blue.
      }
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _light = light;
      _dark = dark;
    });
  }

  static ColorScheme _normalize(ColorScheme scheme) =>
      scheme.copyWith(surfaceTint: const Color(0x00000000)).harmonized();

  @override
  Widget build(BuildContext context) => widget.builder(
    widget.enabled ? _light : null,
    widget.enabled ? _dark : null,
  );
}
