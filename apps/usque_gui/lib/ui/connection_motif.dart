import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Rounded, twelve-lobed silhouette shared by setup and the connection dial.
/// Tangents at the crests and valleys keep joins smooth at any scale.
Path connectionMotif(Offset center, double radius) {
  const step = math.pi / 12;
  Offset point(double a, double r) => center + Offset.fromDirection(a, r);
  final path = Path();
  for (var i = 0; i < 24; i++) {
    final a = step * i;
    final b = step * (i + 1);
    final start = point(a, radius * (i.isEven ? 1 : .93));
    final end = point(b, radius * (i.isEven ? .93 : 1));
    final c1 = start + Offset.fromDirection(a + math.pi / 2, radius * .11);
    final c2 = end - Offset.fromDirection(b + math.pi / 2, radius * .11);
    if (i == 0) path.moveTo(start.dx, start.dy);
    path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);
  }
  return path..close();
}
