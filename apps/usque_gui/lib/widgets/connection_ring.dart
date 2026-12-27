import 'dart:math' as math;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/connection_presentation.dart';
import '../models/app_models.dart';
import '../ui/connection_motif.dart';
import '../ui/voidline_motion.dart';
import '../ui/voidline_theme.dart';
import 'tv_input_scope.dart';

/// The Material 3 Expressive connection control.
///
/// A soft tonal dial with a sweeping progress arc around a large power button.
/// Motion reports work, not health: the arc sweeps while the engine is
/// mid-transition, closes once when the tunnel comes up, and rests otherwise.
class ConnectionRing extends StatefulWidget {
  const ConnectionRing({
    required this.phase,
    required this.busy,
    required this.actionLabel,
    required this.onPressed,
    this.size = 232,
    this.semanticLabel,
    this.compactControl = false,
    this.presentation,
    this.accentColor,
    super.key,
  });

  final ConnectionPhase phase;
  final bool busy;
  final String actionLabel;
  final VoidCallback? onPressed;
  final double size;
  final String? semanticLabel;
  final bool compactControl;
  final ConnectionPresentation? presentation;
  final Color? accentColor;

  @override
  State<ConnectionRing> createState() => _ConnectionRingState();
}

class _ConnectionRingState extends State<ConnectionRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: VoidlineMotion.scan,
    value: 1,
  );

  RingMode? _applied;
  bool _reduced = false;

  ConnectionPresentation get _presentation =>
      widget.presentation ?? ConnectionPresentation.of(widget.phase);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool reduced = VoidlineMotion.reduced(context);
    if (_applied == null || reduced != _reduced) {
      _syncMotion();
    }
  }

  @override
  void didUpdateWidget(covariant ConnectionRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.phase != widget.phase ||
        oldWidget.presentation?.mode != widget.presentation?.mode) {
      _syncMotion();
    }
  }

  void _syncMotion() {
    final RingMode mode = _presentation.mode;
    final RingMode? previous = _applied;
    final bool reduced = VoidlineMotion.reduced(context);
    _applied = mode;
    _reduced = reduced;
    if (reduced) {
      _controller.stop();
      _controller.value = 1;
      return;
    }
    if (mode == previous) {
      if (mode == RingMode.scan && !reduced && !_controller.isAnimating) {
        _controller.duration = VoidlineMotion.scan;
        _controller.repeat();
      }
      return;
    }
    if (mode == RingMode.scan && !reduced) {
      _controller.duration = VoidlineMotion.scan;
      _controller.repeat();
      return;
    }
    _controller.stop();
    if (mode == RingMode.steady &&
        previous != null &&
        previous != RingMode.steady &&
        !reduced) {
      _controller.duration = VoidlineMotion.lock;
      _controller.forward(from: 0);
    } else {
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Color _accent(BuildContext context) {
    return widget.accentColor ??
        _presentation.indicatorColor(
          VoidlineTokens.of(context),
          Theme.of(context).colorScheme,
        );
  }

  @override
  Widget build(BuildContext context) {
    final VoidlineTokens tokens = VoidlineTokens.of(context);
    final Color accent = _accent(context);

    return Semantics(
      container: true,
      label: widget.semanticLabel,
      child: SizedBox.square(
        dimension: widget.size,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            RepaintBoundary(
              child: AnimatedRotation(
                turns: _presentation.engaged ? 1 / 8 : 0,
                curve: Curves.easeOutBack,
                duration: VoidlineMotion.of(context, VoidlineMotion.lock),
                child: TweenAnimationBuilder<Color?>(
                  duration: VoidlineMotion.of(context, VoidlineMotion.gentle),
                  tween: ColorTween(
                    end: _presentation.mode == RingMode.idle
                        ? tokens.brand
                        : accent,
                  ),
                  builder: (context, color, _) => CustomPaint(
                    size: Size.square(widget.size),
                    painter: _DialSurface(
                      color: color ?? accent,
                      surface: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerLowest,
                    ),
                  ),
                ),
              ),
            ),
            RepaintBoundary(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) => CustomPaint(
                  size: Size.square(widget.size),
                  painter: _RingPainter(
                    t: _controller.value,
                    mode: _presentation.mode,
                    accent: accent,
                    track: tokens.ringTrack,
                  ),
                ),
              ),
            ),
            _PowerButton(
              diameter: widget.size * .69,
              contentScale: widget.compactControl
                  ? 1
                  : (widget.size / 210).clamp(.95, 1.25),
              label: widget.actionLabel,
              busy: widget.busy,
              engaged:
                  _presentation.engaged ||
                  ConnectionPresentation.of(widget.phase).engaged,
              onPressed: widget.onPressed,
            ),
          ],
        ),
      ),
    );
  }
}

class _PowerButton extends StatefulWidget {
  const _PowerButton({
    required this.diameter,
    required this.contentScale,
    required this.label,
    required this.busy,
    required this.engaged,
    required this.onPressed,
  });

  final double diameter;
  final double contentScale;
  final String label;
  final bool busy;
  final bool engaged;
  final VoidCallback? onPressed;

  @override
  State<_PowerButton> createState() => _PowerButtonState();
}

class _PowerButtonState extends State<_PowerButton> {
  bool _pressed = false;
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool enabled = widget.onPressed != null;
    final tv = TvInputScope.enabled(context);
    final background = widget.engaged
        ? scheme.primaryContainer
        : scheme.primary;
    final foreground = widget.engaged
        ? scheme.onPrimaryContainer
        : scheme.onPrimary;
    final radius =
        widget.diameter *
        (_pressed
            ? .24
            : widget.engaged
            ? .32
            : .5);

    // D-pad and keyboard focus gets a detached halo: an outline flush with a
    // primary fill would vanish, so a gap of page colour separates them. The
    // halo is enough on TV, where moving focus should keep the dial still.
    final bool focused = enabled && _focused;
    final double focusScale = math.max(1, widget.contentScale);

    return AnimatedScale(
      scale: _pressed
          ? 0.92
          : focused && !tv
          ? 1.04
          : _hovered
          ? 1.015
          : 1,
      duration: VoidlineMotion.of(
        context,
        _pressed ? VoidlineMotion.fast : VoidlineMotion.gentle,
      ),
      curve: _pressed ? Curves.easeOutCubic : Curves.easeOutBack,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          Positioned.fill(
            left: -5 * focusScale,
            top: -5 * focusScale,
            right: -5 * focusScale,
            bottom: -5 * focusScale,
            child: IgnorePointer(
              child: AnimatedOpacity(
                key: const ValueKey<String>('power-focus-ring'),
                opacity: focused ? 1 : 0,
                duration: VoidlineMotion.of(context, VoidlineMotion.fast),
                curve: VoidlineMotion.standard,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      radius + 5 * focusScale,
                    ),
                    border: Border.all(
                      color: scheme.primary,
                      width: 3 * focusScale,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Material(
            key: const ValueKey('power-surface'),
            elevation: enabled && !_pressed ? 3 : 0,
            shadowColor: background.withValues(alpha: .5),
            color: enabled
                ? background
                : scheme.surfaceContainerHigh.withValues(alpha: 0.72),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radius),
            ),
            animationDuration: VoidlineMotion.of(context, VoidlineMotion.fast),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              autofocus: enabled && tv,
              onTap: widget.onPressed,
              onHighlightChanged: (value) => setState(() => _pressed = value),
              onHover: (value) => setState(() => _hovered = value),
              onFocusChange: (value) => setState(() => _focused = value),
              overlayColor: WidgetStatePropertyAll<Color>(
                foreground.withValues(alpha: _hovered ? 0.08 : 0.12),
              ),
              child: SizedBox.square(
                dimension: widget.diameter,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.diameter * 0.10,
                    vertical: widget.diameter * 0.2,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (widget.busy)
                          SizedBox(
                            width: 24 * widget.contentScale,
                            height: 24 * widget.contentScale,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.6 * widget.contentScale,
                              color: enabled ? foreground : theme.disabledColor,
                            ),
                          )
                        else
                          AnimatedSwitcher(
                            duration: VoidlineMotion.of(
                              context,
                              VoidlineMotion.gentle,
                            ),
                            switchInCurve: Curves.easeOutBack,
                            transitionBuilder: (child, animation) =>
                                ScaleTransition(scale: animation, child: child),
                            child: Icon(
                              widget.engaged
                                  ? LucideIcons.powerOff
                                  : LucideIcons.power,
                              key: ValueKey(widget.engaged),
                              size: 38 * widget.contentScale,
                              color: enabled ? foreground : theme.disabledColor,
                            ),
                          ),
                        SizedBox(height: 6 * widget.contentScale),
                        Text(
                          widget.label,
                          maxLines: 1,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontSize:
                                (theme.textTheme.labelLarge?.fontSize ?? 14) *
                                widget.contentScale,
                            color: enabled ? foreground : theme.disabledColor,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The silhouette stays on its own layer while the progress arc scans.
class _DialSurface extends CustomPainter {
  const _DialSurface({required this.color, required this.surface});
  final Color color;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    canvas.drawPath(
      connectionMotif(center, radius),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color.withValues(alpha: .38),
            color.withValues(alpha: .10),
            color.withValues(alpha: .26),
          ],
        ).createShader(Offset.zero & size),
    );
    canvas.drawCircle(
      center,
      radius * .845,
      Paint()..color = surface.withValues(alpha: .72),
    );
  }

  @override
  bool shouldRepaint(_DialSurface oldDelegate) =>
      color != oldDelegate.color || surface != oldDelegate.surface;
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.t,
    required this.mode,
    required this.accent,
    required this.track,
  });

  final double t;
  final RingMode mode;
  final Color accent;
  final Color track;

  static const double _tail = 0.26;
  static const double _faultGap = 0.26;
  static const double _stroke = 5;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final radius = size.shortestSide * .4225;
    final double closed = mode == RingMode.steady
        ? Curves.easeOutCubic.transform(t.clamp(0, 1).toDouble())
        : 1;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..color = track.withValues(alpha: .64),
    );

    final rect = Rect.fromCircle(center: center, radius: radius);
    final lit = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round;
    switch (mode) {
      case RingMode.idle:
        // Four rounded arcs follow the power key without implying progress.
        for (var i = 0; i < 4; i++) {
          canvas.drawArc(
            rect,
            math.pi / 2 * i + .075,
            math.pi / 2 - .15,
            false,
            lit..color = accent.withValues(alpha: .38),
          );
        }
        return;
      case RingMode.scan:
        final double head = -math.pi / 2 + t * 2 * math.pi;
        canvas.drawCircle(
          center,
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = _stroke
            ..strokeCap = StrokeCap.round
            ..shader = SweepGradient(
              colors: <Color>[
                accent.withValues(alpha: 0),
                accent.withValues(alpha: 0.14),
                accent,
              ],
              stops: <double>[0, 1 - _tail, 1],
              transform: GradientRotation(head),
            ).createShader(rect),
        );
        final Offset tip =
            center + Offset(math.cos(head), math.sin(head)) * radius;
        canvas
          ..drawCircle(tip, 9, Paint()..color = accent.withValues(alpha: 0.14))
          ..drawCircle(tip, 3.6, Paint()..color = accent);
      case RingMode.steady:
        final solid = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..color = accent;
        if (closed >= 0.999) {
          // Hold one uniform, closed ring with no gradient, seam or end cap.
          canvas.drawCircle(center, radius, solid);
        } else if (closed > 0) {
          canvas.drawArc(
            rect,
            -math.pi / 2,
            2 * math.pi * closed,
            false,
            solid..strokeCap = StrokeCap.butt,
          );
        }
      case RingMode.fault:
        canvas.drawArc(
          rect,
          -math.pi / 2 + _faultGap,
          2 * math.pi - 2 * _faultGap,
          false,
          lit..color = accent,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) {
    return oldDelegate.t != t ||
        oldDelegate.mode != mode ||
        oldDelegate.accent != accent ||
        oldDelegate.track != track;
  }
}
