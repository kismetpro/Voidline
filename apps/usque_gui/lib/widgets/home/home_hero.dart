import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_strings.dart';
import '../../core/chain_home_status.dart';
import '../../core/connection_presentation.dart';
import '../../models/app_models.dart';
import '../../state/app_controller.dart';
import '../../ui/components.dart';
import '../../ui/voidline_motion.dart';
import '../../ui/voidline_theme.dart';
import '../connection_ring.dart';
import '../controller_selector.dart';
import '../live_duration.dart';
import '../profile_identity_dialog.dart';
import '../setup_handoff.dart';
import 'home_details.dart';
import 'home_endpoint_subscription.dart';
import 'home_exit_location.dart';
import 'home_scenario.dart';

typedef _HeroView = ({
  ConnectionPhase phase,
  bool busy,
  bool canAct,
  bool pendingConnectionStart,
  String? errorCode,
  bool canDisconnectProtectedError,
  bool needsDisconnectCleanup,
  String profileName,
  bool identityReady,
  bool chainEnabled,
  String chainStage,
  String gateStage,
  String? warpStage,
  String? failureSource,
  bool chainProfile,
  bool gateServer,
});

_HeroView _heroView(AppController controller) => (
  phase: controller.snapshot.phase,
  busy: controller.busy,
  canAct: controller.connectionActionEnabled,
  pendingConnectionStart: controller.hasPendingConnectionStart,
  errorCode: controller.snapshot.errorCode,
  canDisconnectProtectedError: controller.canDisconnectProtectedError,
  needsDisconnectCleanup: controller.needsDisconnectCleanup,
  profileName: controller.homeAccountName,
  identityReady: controller
      .identityState(controller.activeProfileId)
      .canConnect,
  chainEnabled: controller.activeProfile.chainEnabled,
  chainStage: controller.snapshot.chainExit.stage,
  gateStage: controller.snapshot.vpnGate.stage,
  warpStage:
      controller.snapshot.chainExit.warpStage ??
      controller.snapshot.vpnGate.warpStage,
  failureSource: controller.snapshot.chainExit.failureSource,
  chainProfile: controller.snapshot.chainExit.currentProfile != null,
  gateServer: controller.snapshot.vpnGate.server != null,
);

/// The connection control and the one overall status beside or under it.
///
/// Desktop puts the ring beside the session readouts when [ringSize] is
/// given and stacks them otherwise; [fill] lets a stretched card centre the
/// pair above the details row. Phones centre everything under the ring.
class HomeConnectionHero extends StatelessWidget {
  const HomeConnectionHero({
    required this.controller,
    required this.strings,
    this.compact = false,
    this.onOpenChainProxy,
    this.ringSize,
    this.fill = false,
    this.banner,
    this.footer,
    super.key,
  });

  final AppController controller;
  final AppStrings strings;
  final bool compact;

  /// Opens the chain editor from the exit picker.
  final VoidCallback? onOpenChainProxy;

  /// Desktop ring diameter beside the readouts; null stacks them.
  final double? ringSize;

  /// The hero has a bounded height to distribute (a stretched card).
  final bool fill;

  /// Phone error slot, kept next to the status it explains.
  final Widget? banner;

  /// Desktop details row along the bottom of the card.
  final Widget? footer;

  @override
  Widget build(BuildContext context) => ControllerSelector<_HeroView>(
    controller: controller,
    active: (controller) => controller.section == AppSection.home,
    selector: _heroView,
    builder: (context, view) => _buildHero(context, view),
  );

  Widget _buildHero(BuildContext context, _HeroView view) {
    final theme = Theme.of(context);
    final connection = ConnectionPresentation.of(view.phase);
    final chainStatus = ChainHomeStatus.of(
      phase: view.phase,
      chainEnabled: view.chainEnabled,
      chainStage: view.chainStage,
      gateStage: view.gateStage,
      warpStage: view.warpStage,
      failureSource: view.failureSource,
      hasCurrentProfile: view.chainProfile,
      hasGateServer: view.gateServer,
    );
    final presentation = chainStatus.drivesHome
        ? chainStatus.presentation(connection)
        : connection;
    final status = chainStatus.drivesHome
        ? chainStatus.label(strings)
        : strings.get(connection.labelKey);
    final pendingStart = view.pendingConnectionStart;
    final error = view.phase == ConnectionPhase.error && !pendingStart;
    final recoveryBlocked =
        error && view.errorCode == 'WINDOWS_RECOVERY_BLOCKED';
    final primaryRetry = error && !recoveryBlocked && view.identityReady;
    final retryCleanup = error && view.needsDisconnectCleanup;
    final action = strings.get(
      pendingStart
          ? 'cancel'
          : retryCleanup
          ? 'retry_disconnect'
          : primaryRetry
          ? 'retry'
          : error && !recoveryBlocked && !view.identityReady
          ? 'configure_identity'
          : connection.actionKey,
    );
    final canAct = view.canAct;
    final accent = presentation.indicatorColor(
      VoidlineTokens.of(context),
      theme.colorScheme,
    );
    // After first-run setup the ring settles into place inside the arriving
    // page, picking up the ring that setup just closed.
    Widget ring(double size) => SetupEntranceTransition(
      lift: 0,
      scale: 0.92,
      fade: false,
      child: ConnectionRing(
        phase: view.phase,
        presentation: chainStatus.drivesHome ? presentation : null,
        accentColor: accent,
        busy: view.busy,
        actionLabel: action,
        semanticLabel: '${strings.get('connection_status')}: $status',
        size: size,
        compactControl: compact,
        onPressed: !canAct
            ? null
            : pendingStart || retryCleanup
            ? controller.disconnect
            : primaryRetry
            ? controller.retry
            : () => _connectOrRepairIdentity(context),
      ),
    );
    final headline = _StatusHeadline(
      status: status,
      statusKey: ValueKey(
        chainStatus.drivesHome ? chainStatus.labelKey : view.phase,
      ),
      color: accent,
      centered: compact,
      style: compact
          ? theme.textTheme.headlineMedium
          : theme.textTheme.displaySmall,
    );
    final canDisconnectProtectedError =
        view.canDisconnectProtectedError && !pendingStart && !retryCleanup;
    final retry = connection.recoverable && !error
        ? FilledButton.tonalIcon(
            onPressed: view.busy ? null : controller.retry,
            icon: const Icon(LucideIcons.refreshCw, size: 18),
            label: Text(strings.get('retry')),
          )
        : canDisconnectProtectedError
        ? FilledButton.tonalIcon(
            key: const ValueKey('home-error-disconnect'),
            onPressed: view.busy ? null : controller.disconnect,
            icon: const Icon(LucideIcons.powerOff, size: 18),
            label: Text(strings.get('disconnect')),
          )
        : null;

    if (compact) {
      return LayoutBuilder(
        key: const ValueKey('mobile-connection-section'),
        builder: (context, constraints) {
          final size = (constraints.maxWidth * 0.54).clamp(180.0, 228.0);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: ring(size)),
              const SizedBox(height: VoidlineSpace.m),
              headline,
              const SizedBox(height: VoidlineSpace.s),
              _CompactSessionLine(
                controller: controller,
                onOpenChainProxy: onOpenChainProxy,
              ),
              ?banner,
              if (retry != null) ...[
                const SizedBox(height: VoidlineSpace.s),
                Center(child: retry),
              ],
            ],
          );
        },
      );
    }

    final session = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: VoidlineSpace.s,
          runSpacing: VoidlineSpace.xs,
          children: [
            _AccountEyebrow(
              name: view.profileName,
              strings: strings,
              onOpen: controller.openAccounts,
            ),
            _SessionClock(controller: controller),
          ],
        ),
        const SizedBox(height: VoidlineSpace.xs),
        headline,
        const SizedBox(height: VoidlineSpace.s),
        _DesktopSessionReadout(
          controller: controller,
          onOpenChainProxy: onOpenChainProxy,
        ),
        if (retry != null) ...[
          const SizedBox(height: VoidlineSpace.m),
          Align(alignment: AlignmentDirectional.centerStart, child: retry),
        ],
      ],
    );
    final Widget body;
    if (ringSize case final size?) {
      body = Row(
        children: [
          SizedBox(
            width: size * 1.24,
            child: Center(child: ring(size)),
          ),
          const SizedBox(width: VoidlineSpace.l),
          Expanded(child: session),
        ],
      );
    } else {
      body = LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: ring(constraints.maxWidth.clamp(180.0, 260.0))),
            const SizedBox(height: VoidlineSpace.l),
            session,
          ],
        ),
      );
    }
    return Column(
      key: const ValueKey('home-desktop-connection'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (fill)
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: body,
            ),
          )
        else
          body,
        if (footer case final footer?) ...[
          const SizedBox(height: VoidlineSpace.m),
          Divider(height: 1, color: VoidlineTokens.of(context).hairline),
          footer,
        ],
      ],
    );
  }

  Future<void> _connectOrRepairIdentity(BuildContext context) async {
    if (controller.snapshot.isConnected ||
        controller.snapshot.isTransitional ||
        controller.hasPendingConnectionStart) {
      await controller.connectOrDisconnect();
      return;
    }
    final profile = controller.activeProfile;
    if (!controller.identityState(profile.id).canConnect) {
      final repaired = await showProfileIdentityDialog(
        context,
        controller: controller,
        profile: profile,
      );
      if (!repaired || !context.mounted) return;
    }
    await controller.connectOrDisconnect();
  }
}

/// The overall status with a lamp in the phase colour. The words carry the
/// state; the lamp only supports them.
class _StatusHeadline extends StatelessWidget {
  const _StatusHeadline({
    required this.status,
    required this.statusKey,
    required this.color,
    required this.centered,
    required this.style,
  });

  final String status;
  final Key statusKey;
  final Color color;
  final bool centered;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final lampSize = centered ? 9.0 : 10.0;
    return Semantics(
      liveRegion: true,
      child: Row(
        mainAxisAlignment: centered
            ? MainAxisAlignment.center
            : MainAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: AnimatedContainer(
              duration: VoidlineMotion.of(context, VoidlineMotion.base),
              curve: VoidlineMotion.standard,
              width: lampSize,
              height: lampSize,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ),
          const SizedBox(width: VoidlineSpace.s - 2),
          Flexible(
            child: FadeThroughSwitcher(
              alignment: centered
                  ? Alignment.center
                  : AlignmentDirectional.centerStart,
              child: Text(
                status,
                key: statusKey,
                textAlign: centered ? TextAlign.center : TextAlign.start,
                style: style,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The active account above the status, named for assistive technology.
class _AccountEyebrow extends StatelessWidget {
  const _AccountEyebrow({
    required this.name,
    required this.strings,
    required this.onOpen,
  });

  final VoidCallback onOpen;

  final String name;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = '${strings.get('active_profile')}: $name';
    return Tooltip(
      message: label,
      child: Semantics(
        label: label,
        button: true,
        onTap: onOpen,
        excludeSemantics: true,
        child: Material(
          color: theme.colorScheme.sheet.withValues(alpha: .8),
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                key: const ValueKey('home-active-account'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    LucideIcons.circleUserRound,
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: VoidlineSpace.xs),
                  Flexible(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  const SizedBox(width: VoidlineSpace.xs),
                  const Icon(LucideIcons.chevronRightDir, size: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SessionClock extends StatelessWidget {
  const _SessionClock({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) => ControllerSelector<DateTime?>(
    controller: controller,
    active: (app) => app.section == AppSection.home,
    selector: (app) =>
        app.snapshot.isConnected ? app.snapshot.connectedAt : null,
    builder: (context, since) {
      final theme = Theme.of(context);
      return Wrap(
        spacing: VoidlineSpace.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            controller.strings.get('duration'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          LiveDuration(
            since: since,
            style: VoidlineTheme.readout(context, size: 16),
          ),
        ],
      );
    },
  );
}

typedef _SessionView = ({
  String catalogId,
  String killKey,
  bool alwaysOn,
  bool lockdown,
});

_SessionView _sessionView(AppController app) {
  final snapshot = app.snapshot;
  final strings = app.strings;
  return (
    catalogId: strings.catalogId,
    killKey: killSwitchStatusKey(
      profile: app.activeProfile,
      snapshot: snapshot,
    ),
    alwaysOn: snapshot.alwaysOn,
    lockdown: snapshot.platformLockdown,
  );
}

/// Exit selection, shortcuts and protection under the desktop status.
class _DesktopSessionReadout extends StatelessWidget {
  const _DesktopSessionReadout({
    required this.controller,
    this.onOpenChainProxy,
  });
  final AppController controller;
  final VoidCallback? onOpenChainProxy;

  @override
  Widget build(BuildContext context) => ControllerSelector<_SessionView>(
    controller: controller,
    active: (app) => app.section == AppSection.home,
    selector: _sessionView,
    builder: (context, view) {
      final strings = controller.strings;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          HomeExitLocation(
            controller: controller,
            onOpenChainProxy: onOpenChainProxy,
          ),
          const SizedBox(height: VoidlineSpace.s),
          ScenarioHomeLink(controller: controller),
          EndpointSubscriptionHomeLink(controller: controller),
          HomeProtectionLine(
            killKey: view.killKey,
            alwaysOn: view.alwaysOn,
            lockdown: view.lockdown,
            strings: strings,
          ),
        ],
      );
    },
  );
}

/// Kill Switch and platform protection as one quiet line of statuses.
class HomeProtectionLine extends StatelessWidget {
  const HomeProtectionLine({
    required this.killKey,
    required this.alwaysOn,
    required this.lockdown,
    required this.strings,
    super.key,
  });

  final String killKey;
  final bool alwaysOn;
  final bool lockdown;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, tone) = killSwitchPresentation(killKey);
    Widget item(
      IconData icon,
      Color iconColor,
      String label,
      String value, {
      Color? valueColor,
    }) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(child: Icon(icon, size: 16, color: iconColor)),
        const SizedBox(width: VoidlineSpace.xs - 2),
        // Long translations wrap the value under its label.
        Flexible(
          child: Wrap(
            spacing: VoidlineSpace.xs - 2,
            children: [
              Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              Text(
                value,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: valueColor ?? theme.colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    final toneColor = statusToneColor(context, tone);
    return Wrap(
      key: const ValueKey('home-protection'),
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: VoidlineSpace.m,
      runSpacing: VoidlineSpace.xs,
      children: [
        item(
          icon,
          toneColor,
          strings.get('kill_switch'),
          strings.get(killKey),
          valueColor: tone == StatusTone.neutral ? null : toneColor,
        ),
        if (alwaysOn)
          item(
            LucideIcons.shield,
            theme.colorScheme.onSurfaceVariant,
            strings.get('always_on'),
            strings.get('on'),
          ),
        if (lockdown)
          item(
            LucideIcons.shieldBan,
            theme.colorScheme.onSurfaceVariant,
            strings.get('lockdown'),
            strings.get('on'),
          ),
      ],
    );
  }
}

/// Exit selection under the phone status.
class _CompactSessionLine extends StatelessWidget {
  const _CompactSessionLine({required this.controller, this.onOpenChainProxy});
  final AppController controller;
  final VoidCallback? onOpenChainProxy;

  @override
  Widget build(BuildContext context) => HomeExitLocation(
    controller: controller,
    compact: true,
    onOpenChainProxy: onOpenChainProxy,
  );
}
