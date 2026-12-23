import 'package:material_expressive/motion.dart';
import 'package:material_ui/material_ui.dart';

/// Motion tokens for the Material 3 Expressive frontend.
///
/// Springs drive spatial changes (selection, expansion, hero cards) while
/// short easing curves handle colour and opacity cross-fades. The ambient scan
/// repeats only while the engine is mid-transition.
class VoidlineMotion {
  const VoidlineMotion._();

  static const Duration fast = Duration(milliseconds: 110);
  static const Duration base = Duration(milliseconds: 220);
  static const Duration gentle = Duration(milliseconds: 360);
  static const Duration lock = Duration(milliseconds: 720);
  static const Duration scan = Duration(milliseconds: 1600);

  /// Material 3 expressive motion schemes from material_expressive.
  static const ExpressiveMotionScheme springStandard =
      ExpressiveMotionScheme.standard;
  static const ExpressiveMotionScheme springExpressive =
      ExpressiveMotionScheme.expressive;

  static const Curve standard = Cubic(0.2, 0.0, 0.0, 1.0);
  static const Curve emphasized = Cubic(0.2, 0.0, 0.0, 1.0);
  static const Curve exit = Cubic(0.4, 0.0, 1.0, 1.0);

  /// True when the platform asks for reduced motion.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeOf(context)?.disableAnimations ?? false;

  /// Collapses [value] to zero when the platform asks for reduced motion.
  static Duration of(BuildContext context, Duration value) =>
      reduced(context) ? Duration.zero : value;
}

/// Material 3 fade-through between children: the incoming child fades and
/// scales gently in while the outgoing one fades away.
class FadeThroughSwitcher extends StatelessWidget {
  const FadeThroughSwitcher({
    required this.child,
    this.duration = VoidlineMotion.gentle,
    this.offset = 0.012,
    this.alignment = Alignment.topCenter,
    super.key,
  });

  final Widget child;
  final Duration duration;
  final double offset;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    if (VoidlineMotion.reduced(context)) return child;
    return AnimatedSwitcher(
      duration: VoidlineMotion.of(context, duration),
      reverseDuration: VoidlineMotion.of(context, VoidlineMotion.base),
      switchInCurve: VoidlineMotion.emphasized,
      switchOutCurve: VoidlineMotion.exit,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: alignment,
        children: <Widget>[...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: VoidlineMotion.emphasized,
          reverseCurve: VoidlineMotion.exit,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.985, end: 1).animate(curved),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

/// A small entrance transition used when a section first appears.
class VoidlineEntrance extends StatefulWidget {
  const VoidlineEntrance({
    required this.child,
    this.delay = Duration.zero,
    this.duration = const Duration(milliseconds: 420),
    super.key,
  });

  final Widget child;
  final Duration delay;
  final Duration duration;

  @override
  State<VoidlineEntrance> createState() => _VoidlineEntranceState();
}

class _VoidlineEntranceState extends State<VoidlineEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: VoidlineMotion.emphasized,
  );

  @override
  void initState() {
    super.initState();
    if (widget.delay == Duration.zero) {
      _controller.forward();
    } else {
      Future<void>.delayed(widget.delay, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (VoidlineMotion.reduced(context)) return widget.child;
    return AnimatedBuilder(
      animation: _curve,
      builder: (context, child) => Opacity(
        opacity: _curve.value,
        child: Transform.translate(
          offset: Offset(0, 12 * (1 - _curve.value)),
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}

/// Shared page transition: a soft fade with a small directional lift.
///
/// Uses fade and fractional translation (no persistent scale transform) so
/// dense control pages keep stable hit targets and paint bounds.
class VoidlinePageTransitionsBuilder extends PageTransitionsBuilder {
  const VoidlinePageTransitionsBuilder();

  static final Animatable<double> _fade = CurveTween(
    curve: VoidlineMotion.emphasized,
  );
  static final Animatable<Offset> _lift = Tween<Offset>(
    begin: const Offset(0, 0.018),
    end: Offset.zero,
  ).chain(CurveTween(curve: VoidlineMotion.emphasized));

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (VoidlineMotion.reduced(context)) return child;
    return FadeTransition(
      opacity: animation.drive(_fade),
      child: SlideTransition(position: animation.drive(_lift), child: child),
    );
  }
}
