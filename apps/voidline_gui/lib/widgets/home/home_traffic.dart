import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/app_models.dart';
import '../../models/network_quality_models.dart';
import '../../state/app_controller.dart';
import '../../ui/components.dart';
import '../../ui/voidline_motion.dart';
import '../../ui/voidline_theme.dart';
import '../controller_selector.dart';
import '../live_duration.dart';
import '../traffic_chart.dart';

/// Both home layouts describe the same observed history, not just its capacity.
String homeTrafficNoteKey(
  AppController controller, {
  required bool hasSamples,
}) {
  final quality = controller.quality;
  return !controller.snapshot.isConnected
      ? 'home_traffic_idle'
      : !quality.enabled
      ? 'home_traffic_unavailable'
      : quality.paused
      ? 'nq_paused'
      // A known outage or an expired reading is not an empty start-up window.
      : !hasSamples &&
            (quality.streamUnavailable ||
                (quality.latest != null && quality.stale))
      ? 'home_traffic_stale'
      : !hasSamples
      ? 'home_traffic_waiting'
      : quality.stale
      ? 'home_traffic_stale'
      : 'home_traffic_window';
}

/// Live rates over one shared chart.
///
/// Uses the existing timestamped read model; this view neither samples on
/// rebuild nor starts a timer, probe, persistence operation or upload. The
/// chart keeps its footprint in every state, so connecting never moves the
/// page.
class HomeTrafficCard extends StatelessWidget {
  const HomeTrafficCard({
    required this.controller,
    this.compact = false,
    this.chartHeight = 96,
    super.key,
  });

  final AppController controller;

  /// Phone layout: smaller type and its own value keys.
  final bool compact;

  /// Minimum chart height; on desktop the card can stretch it further.
  final double chartHeight;

  @override
  Widget build(BuildContext context) => ControllerSelector<bool>(
    controller: controller,
    observeWhenHidden: true,
    selector: (app) => app.uiVisible && app.section == AppSection.home,
    builder: (context, active) => ListenableBuilder(
      listenable: Listenable.merge(
        active ? [controller, controller.quality] : [],
      ),
      builder: (context, _) => _build(context),
    ),
  );

  Widget _build(BuildContext context) {
    final strings = controller.strings;
    final theme = Theme.of(context);
    final tokens = VoidlineTokens.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final snapshot = controller.snapshot;
    final quality = controller.quality;
    final connected = snapshot.isConnected;
    final down = connected
        ? quality.traceFor(NetworkQualityTrace.download)
        : const <int?>[];
    final up = connected
        ? quality.traceFor(NetworkQualityTrace.upload)
        : const <int?>[];
    final hasSamples =
        down.any((value) => value != null) || up.any((value) => value != null);
    final note = strings.get(
      homeTrafficNoteKey(controller, hasSamples: hasSamples),
    );
    final present = [...down, ...up].whereType<int>().toList(growable: false);
    final summary = present.isEmpty
        ? '${strings.get('home_traffic')} · $note'
        : '${strings.get('home_traffic')} · $note · '
              '${strings.get('nq_range')}: '
              '${formatRate(present.reduce((a, b) => a < b ? a : b))}–'
              '${formatRate(present.reduce((a, b) => a > b ? a : b))}';
    final keyPrefix = compact ? 'home' : 'home-desktop';
    final exitIp = connected
        ? [
            snapshot.exit.ipv4?.trim() ?? '',
            snapshot.exit.ipv6?.trim() ?? '',
          ].firstWhere((value) => value.isNotEmpty, orElse: () => '')
        : '';
    final protocol = !connected
        ? ''
        : [
                snapshot.dataPlane == DataPlaneMode.l4Proxy
                    ? 'L4 / H3'
                    : snapshot.transport,
                snapshot.addressFamily,
              ]
              .whereType<String>()
              .where((value) => value.trim().isNotEmpty)
              .join(' · ');
    final totalBytes = snapshot.downloadedBytes + snapshot.uploadedBytes;

    Widget rateValue(bool download) {
      final valueKey = ValueKey(
        '$keyPrefix-${download ? 'download' : 'upload'}-rate',
      );
      final rate = !connected
          ? null
          : download
          ? snapshot.downloadBytesPerSecond
          : snapshot.uploadBytesPerSecond;
      final style = VoidlineTheme.readout(
        context,
        size: compact ? 20 : 22,
        color: rate == null ? muted : null,
      );
      if (rate == null) {
        return Text('—', key: valueKey, style: style);
      }
      return TweenAnimationBuilder<double>(
        tween: Tween<double>(end: rate.toDouble()),
        duration: VoidlineMotion.of(context, VoidlineMotion.gentle),
        curve: VoidlineMotion.standard,
        builder: (context, value, _) =>
            Text(formatRate(value.round()), key: valueKey, style: style),
      );
    }

    final valueStyle = VoidlineTheme.readout(
      context,
      size: compact ? 16 : 18,
      color: connected ? null : muted,
    );
    final infoStyle = VoidlineTheme.readout(
      context,
      size: compact ? 14 : 15,
      color: connected ? null : muted,
    );

    final downloadTile = _InfoTile(
      key: ValueKey('$keyPrefix-download-readout'),
      icon: LucideIcons.arrowDown,
      iconColor: tokens.inbound,
      label: strings.get('download'),
      highlight: true,
      value: rateValue(true),
    );
    final uploadTile = _InfoTile(
      key: ValueKey('$keyPrefix-upload-readout'),
      icon: LucideIcons.arrowUp,
      iconColor: tokens.outbound,
      label: strings.get('upload'),
      highlight: true,
      value: rateValue(false),
    );
    final totalTile = _InfoTile(
      key: ValueKey('$keyPrefix-total-traffic-tile'),
      icon: LucideIcons.arrowDownUp,
      label: strings.get('home_total_traffic'),
      value: FittedBox(
        alignment: AlignmentDirectional.centerStart,
        fit: BoxFit.scaleDown,
        child: Text(
          connected ? formatBytes(totalBytes) : '—',
          key: ValueKey('$keyPrefix-total-traffic'),
          style: valueStyle,
        ),
      ),
    );
    final protocolTile = _InfoTile(
      key: ValueKey('$keyPrefix-protocol-tile'),
      icon: LucideIcons.network,
      label: strings.get('protocol'),
      value: FittedBox(
        alignment: AlignmentDirectional.centerStart,
        fit: BoxFit.scaleDown,
        child: Text(
          protocol.isEmpty ? '—' : protocol,
          key: ValueKey('$keyPrefix-protocol'),
          style: infoStyle,
        ),
      ),
    );
    final exitIpTile = _InfoTile(
      key: ValueKey('$keyPrefix-exit-ip-tile'),
      icon: LucideIcons.globe,
      label: strings.get('home_exit_ip'),
      value: exitIp.isEmpty
          ? Text('—', key: ValueKey('$keyPrefix-exit-ip'), style: infoStyle)
          : MonoValue(
              key: ValueKey('$keyPrefix-exit-ip'),
              value: exitIp,
              size: compact ? 13 : 14,
              textAlign: TextAlign.start,
            ),
    );
    final since = connected ? snapshot.connectedAt : null;
    final durationTile = _InfoTile(
      key: ValueKey('$keyPrefix-duration-tile'),
      icon: LucideIcons.clock,
      label: strings.get('duration'),
      value: connected && since != null
          ? Semantics(
              label: strings.get('duration'),
              child: LiveDuration(
                key: ValueKey('$keyPrefix-duration'),
                since: since,
                style: infoStyle,
              ),
            )
          : Text('—', key: ValueKey('$keyPrefix-duration'), style: infoStyle),
    );

    final caption = Text(
      note,
      key: const ValueKey('home-traffic-note'),
      textAlign: hasSamples ? TextAlign.start : TextAlign.center,
      style: theme.textTheme.bodySmall?.copyWith(color: muted),
    );
    final chart = TrafficChart(
      key: const ValueKey('home-traffic-chart'),
      download: down,
      upload: up,
      downloadColor: tokens.inbound,
      uploadColor: tokens.outbound,
      height: chartHeight,
      semanticLabel: summary,
    );
    // Without a reading the note explains the empty chart from inside it.
    final plot = hasSamples
        ? chart
        : Stack(
            fit: StackFit.passthrough,
            children: [
              chart,
              Positioned.fill(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: VoidlineSpace.m,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ExcludeSemantics(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: theme.colorScheme.secondaryContainer,
                              shape: BoxShape.circle,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(9),
                              child: Icon(
                                LucideIcons.activity,
                                size: 18,
                                color: theme.colorScheme.onSecondaryContainer,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: VoidlineSpace.xs),
                        Flexible(child: caption),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 21;
    return Panel(
      key: const ValueKey('home-traffic'),
      radius: compact ? 30 : VoidlineRadii.card,
      color: theme.colorScheme.surfaceContainerLow,
      padding: const EdgeInsets.all(VoidlineSpace.m),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wideRow = !compact && !largeText && constraints.maxWidth >= 620;
          Widget grid;
          if (compact) {
            // Two equal columns with flexed tiles keep every cell the same
            // size. Reading row by row, protocol and exit IP share the bottom
            // row.
            Widget column(List<Widget> tiles) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (var index = 0; index < tiles.length; index++) ...[
                  if (index > 0) const SizedBox(height: VoidlineSpace.xs),
                  Expanded(child: tiles[index]),
                ],
              ],
            );
            grid = IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(
                    child: column(<Widget>[
                      downloadTile,
                      totalTile,
                      protocolTile,
                    ]),
                  ),
                  const SizedBox(width: VoidlineSpace.xs),
                  Expanded(
                    child: column(<Widget>[
                      uploadTile,
                      durationTile,
                      exitIpTile,
                    ]),
                  ),
                ],
              ),
            );
          } else if (wideRow) {
            final spacious = constraints.maxWidth >= 960;
            grid = IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(flex: spacious ? 5 : 1, child: downloadTile),
                  const SizedBox(width: VoidlineSpace.xs),
                  Expanded(flex: spacious ? 5 : 1, child: uploadTile),
                  const SizedBox(width: VoidlineSpace.xs),
                  Expanded(flex: spacious ? 4 : 1, child: totalTile),
                  const SizedBox(width: VoidlineSpace.xs),
                  Expanded(flex: spacious ? 4 : 1, child: protocolTile),
                  const SizedBox(width: VoidlineSpace.xs),
                  Expanded(flex: spacious ? 5 : 1, child: exitIpTile),
                ],
              ),
            );
          } else {
            grid = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(child: downloadTile),
                    const SizedBox(width: VoidlineSpace.xs),
                    Expanded(child: uploadTile),
                  ],
                ),
                const SizedBox(height: VoidlineSpace.xs),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(child: totalTile),
                    const SizedBox(width: VoidlineSpace.xs),
                    Expanded(child: protocolTile),
                  ],
                ),
                const SizedBox(height: VoidlineSpace.xs),
                exitIpTile,
              ],
            );
          }
          return FillColumn(
            children: <Widget>[
              grid,
              const SizedBox(height: VoidlineSpace.s),
              if (hasSamples)
                Padding(
                  padding: const EdgeInsets.only(bottom: VoidlineSpace.xs),
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: caption,
                  ),
                ),
              plot,
            ],
          );
        },
      ),
    );
  }
}

/// One tonal cell in the Home information centre.
class _InfoTile extends StatelessWidget {
  const _InfoTile({
    required this.icon,
    required this.label,
    required this.value,
    this.iconColor,
    this.highlight = false,
    super.key,
  });

  final IconData icon;
  final String label;
  final Widget value;
  final Color? iconColor;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: highlight
            ? iconColor?.withValues(alpha: .14)
            : theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(highlight ? 20 : 14),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                ExcludeSemantics(
                  child: Icon(
                    icon,
                    size: 16,
                    color: highlight ? iconColor : muted,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(color: muted),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (highlight)
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: value,
              )
            else
              value,
          ],
        ),
      ),
    );
  }
}
