import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/voidline_theme.dart';

/// Each time slot contributes to a pair of smooth traces on a shared rate
/// scale. Missing samples keep their time slot and split a trace into segments.
class TrafficChart extends StatefulWidget {
  const TrafficChart({
    required this.download,
    required this.upload,
    required this.downloadColor,
    required this.uploadColor,
    this.height = 96,
    this.semanticLabel,
    super.key,
  });

  final List<int?> download;
  final List<int?> upload;
  final Color downloadColor;
  final Color uploadColor;
  final double height;
  final String? semanticLabel;

  bool get isEmpty =>
      download.every((sample) => sample == null) &&
      upload.every((sample) => sample == null);

  @override
  State<TrafficChart> createState() => _TrafficChartState();
}

class _TrafficChartState extends State<TrafficChart> {
  double? _hoverX;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: widget.semanticLabel,
      image: true,
      child: MouseRegion(
        onHover: (event) => setState(() => _hoverX = event.localPosition.dx),
        onExit: (_) => setState(() => _hoverX = null),
        child: RepaintBoundary(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: widget.height),
            child: CustomPaint(
              size: Size(double.infinity, widget.height),
              painter: _TrafficChartPainter(
                download: widget.download,
                upload: widget.upload,
                downloadColor: widget.downloadColor,
                uploadColor: widget.uploadColor,
                gridColor: colors.outlineVariant,
                selectionBackground: colors.surfaceContainerLow,
                labelStyle: VoidlineTheme.readout(
                  context,
                  size: 11,
                  color: colors.onSurfaceVariant,
                ),
                textDirection: Directionality.of(context),
                hoverX: _hoverX,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Rounds [peak] up to 1, 2 or 5 times a power of ten.
@visibleForTesting
int trafficScaleCeiling(int peak) {
  if (peak <= 1) return 1;
  var magnitude = 1;
  while (magnitude * 10 <= peak) {
    magnitude *= 10;
  }
  for (final step in const [1, 2, 5, 10]) {
    if (step * magnitude >= peak) return step * magnitude;
  }
  return 10 * magnitude;
}

/// A scale label without the trailing ".0" of a round value.
@visibleForTesting
String trafficScaleLabel(int bytesPerSecond) {
  const units = ['B/s', 'KB/s', 'MB/s', 'GB/s'];
  var value = bytesPerSecond.toDouble();
  var unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  final text = value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
  return '$text ${units[unit]}';
}

class _TrafficChartPainter extends CustomPainter {
  _TrafficChartPainter({
    required this.download,
    required this.upload,
    required this.downloadColor,
    required this.uploadColor,
    required this.gridColor,
    required this.selectionBackground,
    required this.labelStyle,
    required this.textDirection,
    required this.hoverX,
  });

  final List<int?> download;
  final List<int?> upload;
  final Color downloadColor;
  final Color uploadColor;
  final Color gridColor;
  final Color selectionBackground;
  final TextStyle labelStyle;
  final TextDirection textDirection;
  final double? hoverX;

  @override
  void paint(Canvas canvas, Size size) {
    final count = math.max(download.length, upload.length);
    if (count == 0 || size.width <= 0 || size.height < 24) return;
    final readings = download.followedBy(upload).whereType<int>();
    if (readings.isEmpty) return;
    final peak = readings.fold<int>(0, math.max);
    final scale = trafficScaleCeiling(peak);
    final slot = size.width / count;
    final selected = hoverX == null
        ? null
        : (hoverX! / slot).floor().clamp(0, count - 1).toInt();
    // Histories end at the same instant, even if one started later.
    int? sample(List<int?> values, int index) {
      final i = index - (count - values.length);
      return i < 0 ? null : values[i];
    }

    String rate(int? value) => value == null ? '—' : trafficScaleLabel(value);
    final text = selected == null
        ? rate(peak == 0 ? 0 : scale)
        : '↓ ${rate(sample(download, selected))}    ↑ ${rate(sample(upload, selected))}';
    final label = TextPainter(
      text: TextSpan(text: text, style: labelStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: size.width);
    double xAt(int index) => count == 1
        ? size.width / 2
        : slot / 2 + index * (size.width - slot) / (count - 1);

    final labelX = selected == null
        ? (textDirection == TextDirection.rtl ? size.width - label.width : 0.0)
        : (xAt(selected) - label.width / 2).clamp(
            0.0,
            size.width - label.width,
          );
    label.paint(canvas, Offset(labelX, 0));
    final top = label.height + 10;
    label.dispose();
    final bottom = size.height - 8;
    if (top >= bottom) return;

    final plot = Rect.fromLTRB(0, top, size.width, bottom);
    final guide = Paint()
      ..color = gridColor.withValues(alpha: .32)
      ..strokeWidth = 1;
    for (final fraction in const [.25, .5, .75]) {
      final y = bottom - (bottom - top) * fraction;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), guide);
    }
    canvas.drawLine(
      Offset(0, bottom),
      Offset(size.width, bottom),
      guide..color = gridColor.withValues(alpha: .52),
    );

    if (selected != null) {
      final x = xAt(selected);
      canvas.drawLine(
        Offset(x, top),
        Offset(x, bottom),
        guide..color = gridColor.withValues(alpha: .68),
      );
    }

    List<Offset?> pointsFor(List<int?> values) {
      final points = List<Offset?>.filled(count, null);
      for (var i = 0; i < count; i++) {
        final value = sample(values, i);
        if (value == null) continue;
        final normalized = (value / scale).clamp(0.0, 1.0).toDouble();
        points[i] = Offset(
          xAt(i),
          bottom - normalized * (bottom - top),
        );
      }
      return points;
    }

    List<List<Offset>> segments(List<Offset?> points) {
      final result = <List<Offset>>[];
      var segment = <Offset>[];
      for (final point in points) {
        if (point == null) {
          if (segment.isNotEmpty) result.add(segment);
          segment = <Offset>[];
        } else {
          segment.add(point);
        }
      }
      if (segment.isNotEmpty) result.add(segment);
      return result;
    }

    Path smoothPath(List<Offset> points) {
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      if (points.length == 1) return path;
      for (var i = 0; i < points.length - 1; i++) {
        final start = points[i];
        final end = points[i + 1];
        final handle = (end.dx - start.dx) * .42;
        path.cubicTo(
          start.dx + handle,
          start.dy,
          end.dx - handle,
          end.dy,
          end.dx,
          end.dy,
        );
      }
      return path;
    }

    void series(List<int?> values, Color color) {
      final segmentsForSeries = segments(pointsFor(values));
      final areaPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .18), color.withValues(alpha: 0)],
        ).createShader(plot);
      final linePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.25
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = color;
      for (final points in segmentsForSeries) {
        if (points.length > 1) {
          final line = smoothPath(points);
          final area = Path.from(line)
            ..lineTo(points.last.dx, bottom)
            ..lineTo(points.first.dx, bottom)
            ..close();
          canvas.drawPath(area, areaPaint);
          canvas.drawPath(line, linePaint);
        } else {
          canvas.drawCircle(
            points.first,
            2.5,
            linePaint..style = PaintingStyle.fill,
          );
          linePaint.style = PaintingStyle.stroke;
        }
      }
      if (selected == null) return;
      final points = pointsFor(values);
      final focus = points[selected];
      if (focus == null) return;
      canvas.drawCircle(
        focus,
        5,
        Paint()..color = selectionBackground,
      );
      canvas.drawCircle(focus, 3.25, Paint()..color = color);
    }

    series(download, downloadColor);
    series(upload, uploadColor);
  }

  @override
  bool shouldRepaint(covariant _TrafficChartPainter old) =>
      !listEquals(old.download, download) ||
      !listEquals(old.upload, upload) ||
      old.downloadColor != downloadColor ||
      old.uploadColor != uploadColor ||
      old.gridColor != gridColor ||
      old.selectionBackground != selectionBackground ||
      old.hoverX != hoverX ||
      old.labelStyle != labelStyle ||
      old.textDirection != textDirection;
}
