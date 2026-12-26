import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_strings.dart';
import '../../models/app_models.dart';
import '../../state/app_controller.dart';
import '../../ui/components.dart';
import '../../ui/voidline_theme.dart';
import '../controller_selector.dart';
import '../usque_logo.dart';
import 'home_details.dart';
import 'home_endpoint_subscription.dart';
import 'home_scenario.dart';

/// Phone page heading: the brand and the active account, which opens
/// Accounts.
class HomePhoneHeader extends StatelessWidget {
  const HomePhoneHeader({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final brandMaxWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth * 0.55
            : 180.0;
        return Row(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: brandMaxWidth),
              child: Semantics(
                label: 'Voidline',
                header: true,
                excludeSemantics: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const UsqueLogo(size: 40),
                    const SizedBox(width: VoidlineSpace.s),
                    Flexible(
                      child: Text(
                        'Voidline',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineSmall,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: VoidlineSpace.m),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: ControllerSelector<(String, String)>(
                  controller: controller,
                  active: (app) => app.section == AppSection.home,
                  selector: (app) => (
                    app.strings.accountName(app.activeProfile),
                    app.strings.catalogId,
                  ),
                  builder: (context, view) =>
                      _AccountChip(controller: controller, name: view.$1),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _AccountChip extends StatelessWidget {
  const _AccountChip({required this.controller, required this.name});

  final AppController controller;
  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = '${controller.strings.get('active_profile')}: $name';
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        onTap: controller.openAccounts,
        excludeSemantics: true,
        child: Material(
          key: const ValueKey('home-account-chip'),
          color: theme.colorScheme.sheet,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: controller.openAccounts,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 14, 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      LucideIcons.circleUserRound,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: VoidlineSpace.xs - 2),
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

typedef _StatusView = ({
  bool scenes,
  String killKey,
  bool alwaysOn,
  bool lockdown,
  bool connected,
  String? transport,
  String? family,
  FrontendSettings outputs,
  bool systemProxy,
});

/// Protection, the session protocol or the outputs a connection will use,
/// and the folded connection details, in one card under the traffic.
class HomeStatusCard extends StatelessWidget {
  const HomeStatusCard({
    required this.controller,
    required this.strings,
    super.key,
  });

  final AppController controller;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) => ControllerSelector<_StatusView>(
    controller: controller,
    active: (app) => app.section == AppSection.home,
    selector: (app) => (
      scenes: app.scenarios.supported,
      killKey: killSwitchStatusKey(
        profile: app.activeProfile,
        snapshot: app.snapshot,
      ),
      alwaysOn: app.snapshot.alwaysOn,
      lockdown: app.snapshot.platformLockdown,
      connected: app.snapshot.isConnected,
      transport: app.snapshot.transport,
      family: app.snapshot.addressFamily,
      outputs: app.activeProfile.frontends,
      systemProxy: app.activeProfile.proxy.systemProxy,
    ),
    builder: _build,
  );

  Widget _build(BuildContext context, _StatusView view) {
    final theme = Theme.of(context);
    final (killIcon, killTone) = killSwitchPresentation(view.killKey);
    final protocol = [
      view.transport,
      view.family,
    ].whereType<String>().where((value) => value.isNotEmpty).join(' · ');
    Widget value(String text, {Color? color}) => Text(
      text,
      textAlign: TextAlign.end,
      style: theme.textTheme.titleSmall?.copyWith(color: color),
    );
    final rows = <Widget>[
      ReadoutRow(
        key: const ValueKey('home-kill-switch'),
        label: strings.get('home_kill_switch'),
        leading: Icon(
          killIcon,
          size: 18,
          color: statusToneColor(context, killTone),
        ),
        value: value(
          strings.get(view.killKey),
          color: killTone == StatusTone.neutral
              ? null
              : statusToneColor(context, killTone),
        ),
      ),
      if (view.alwaysOn)
        ReadoutRow(
          label: strings.get('always_on'),
          icon: LucideIcons.shield,
          value: value(strings.get('on')),
        ),
      if (view.lockdown)
        ReadoutRow(
          label: strings.get('lockdown'),
          icon: LucideIcons.shieldBan,
          value: value(strings.get('on')),
        ),
      if (view.connected)
        ReadoutRow(
          key: const ValueKey('home-protocol'),
          label: strings.get('protocol'),
          icon: LucideIcons.activity,
          value: Text(
            protocol.isEmpty ? strings.get('not_available') : protocol,
            textAlign: TextAlign.end,
            style: VoidlineTheme.readout(context, size: 14),
          ),
        )
      else
        // Idle and failed sessions both list what the next connection
        // will enable.
        Column(
          key: const ValueKey('home-next-outputs'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              strings.get('home_outputs_retry'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: VoidlineSpace.xs),
            if (!view.outputs.any && !view.systemProxy)
              Text(strings.get('channel_only_warning'))
            else
              Wrap(
                spacing: VoidlineSpace.xs,
                runSpacing: VoidlineSpace.xs,
                children: [
                  if (view.outputs.tunnel)
                    _OutputTag(strings.tunnelOutputLabel(theme.platform)),
                  if (view.outputs.socks5) const _OutputTag('SOCKS5'),
                  if (view.outputs.http) const _OutputTag('HTTP'),
                  if (view.systemProxy)
                    _OutputTag(strings.get('home_system_proxy')),
                ],
              ),
          ],
        ),
    ];
    return Panel(
      key: const ValueKey('home-status'),
      padding: EdgeInsetsDirectional.fromSTEB(20, view.scenes ? 8 : 18, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ScenarioHomeLink(controller: controller, compact: true),
          EndpointSubscriptionHomeLink(controller: controller, compact: true),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: VoidlineSpace.m),
            rows[i],
          ],
          const SizedBox(height: VoidlineSpace.s),
          Divider(height: 1, color: VoidlineTokens.of(context).hairline),
          HomeDetails(controller: controller, strings: strings),
        ],
      ),
    );
  }
}

/// A configured output named in a quiet tag.
class _OutputTag extends StatelessWidget {
  const _OutputTag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(VoidlineRadii.chip - 2),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurface,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
