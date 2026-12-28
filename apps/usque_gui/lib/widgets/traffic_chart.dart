import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/voidline_theme.dart';

/// Each time slot has a pair of rounded columns on a shared rate scale. Missing
/// samples keep their time slot, and zero has no ink (not even a baseline).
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
    required this.labelStyle,
    required this.textDirection,
    required this.hoverX,
  });

  final List<int?> download;
  final List<int?> upload;
  final Color downloadColor;
  final Color uploadColor;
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
    final labelX = selected == null
        ? (textDirection == TextDirection.rtl ? size.width - label.width : 0.0)
        : ((selected + .5) * slot - label.width / 2).clamp(
            0.0,
            size.width - label.width,
          );
    label.paint(canvas, Offset(labelX, 0));
    final top = label.height + 4;
    label.dispose();
    final bottom = size.height - 4;
    if (top >= bottom || peak == 0) return;

    final width = math.min(slot * .36, 10.0);
    final radius = Radius.circular(width / 2);
    void series(List<int?> values, Color color, double side) {
      final paint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color, color.withValues(alpha: .55)],
        ).createShader(Rect.fromLTRB(0, top, size.width, bottom));
      final focus = Paint()..color = color;
      for (var i = 0; i < count; i++) {
        final value = sample(values, i);
        if (value == null || value <= 0) continue;
        final height = (bottom - top) * (value / scale);
        final x = (i + .5) * slot + side * width * .6;
        final rect = Rect.fromLTWH(
          x - width / 2,
          bottom - height,
          width,
          height,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, radius),
          i == selected ? focus : paint,
        );
      }
    }

    series(download, downloadColor, -1);
    series(upload, uploadColor, 1);
  }

  @override
  bool shouldRepaint(covariant _TrafficChartPainter old) =>
      !listEquals(old.download, download) ||
      !listEquals(old.upload, upload) ||
      old.downloadColor != downloadColor ||
      old.uploadColor != uploadColor ||
      old.hoverX != hoverX ||
      old.labelStyle != labelStyle ||
      old.textDirection != textDirection;
}
