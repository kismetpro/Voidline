import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_strings.dart';
import '../models/app_models.dart';
import '../models/onboarding_models.dart';
import '../state/app_controller.dart';
import '../state/exit_choice.dart';
import '../ui/components.dart';
import '../ui/voidline_theme.dart';
import '../widgets/controller_selector.dart';
import '../widgets/desktop_shortcuts.dart';
import '../widgets/exit_picker.dart';
import '../widgets/exit_region.dart';
import '../widgets/home/home_hero.dart';
import '../widgets/home/home_phone.dart';
import '../widgets/home/home_traffic.dart';
import '../widgets/home_desktop_controls.dart';
import 'diagnostics_screen.dart';

export '../widgets/home/home_details.dart' show killSwitchStatusKey;

/// The instrument panel: one connection control, one status readout, and the
/// live numbers that prove the tunnel is doing something.
///
/// Each block subscribes to its own slice of the controller, so a traffic
/// sample arriving every second repaints the traffic card instead of the
/// page. Cards group the session, the outputs and the traffic; everything
/// else stays on the canvas.
class HomeScreen extends StatelessWidget {
  const HomeScreen({
    required this.controller,
    this.onOpenDiagnostics,
    super.key,
  });

  final AppController controller;

  /// Opens Diagnostics with a Standard run; the shell keeps it in Settings.
  final VoidCallback? onOpenDiagnostics;

  @override
  Widget build(BuildContext context) {
    final AppStrings strings = controller.strings;
    final viewport = MediaQuery.sizeOf(context);
    // Windows always keeps the desktop sections; a narrow window stacks them
    // instead of dropping the output switches and local proxies.
    final bool compact =
        defaultTargetPlatform != TargetPlatform.windows &&
        defaultTargetPlatform != TargetPlatform.linux &&
        defaultTargetPlatform != TargetPlatform.macOS &&
        (viewport.width < 760 ||
            defaultTargetPlatform == TargetPlatform.android &&
                viewport.shortestSide < 600);
    final diagnose =
        onOpenDiagnostics ?? () => openDiagnostics(context, controller);
    final notice = _HomeAdvisoryNotices(controller: controller);
    final errorSlot = _ErrorSlot(
      controller: controller,
      strings: strings,
      onOpenDiagnostics: diagnose,
    );
    if (compact) {
      final expansion = _phoneExpansion(context);
      return PageFrame(
        title: strings.get('home'),
        titleWidget: HomePhoneHeader(controller: controller),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const SizedBox(height: VoidlineSpace.xxs),
            notice,
            Panel(
              key: const ValueKey('home-phone-hero'),
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 18),
              radius: 36,
              gradient: RadialGradient(
                center: const Alignment(0, -.36),
                radius: .86,
                colors: [
                  Theme.of(context).colorScheme.primaryContainer,
                  Theme.of(context).colorScheme.surfaceContainerLow,
                ],
              ),
              child: HomeConnectionHero(
                controller: controller,
                strings: strings,
                compact: true,
                banner: errorSlot,
              ),
            ),
            SizedBox(height: VoidlineSpace.s + expansion * VoidlineSpace.xs),
            HomeTrafficCard(
              controller: controller,
              compact: true,
              chartHeight: 64 + expansion * 24,
            ),
            const SizedBox(height: VoidlineSpace.m),
          ],
        ),
      );
    }
    // Cmd/Ctrl+L opens the exit picker, like the location row.
    return PageShortcut(
      activator: primaryDesktopShortcut(LogicalKeyboardKey.keyL),
      // The picker itself does nothing for engines without other exits.
      onInvoke: () => showExitPicker(context, controller),
      child: PageFrame(
        title: strings.get('home'),
        showHeading:
            defaultTargetPlatform != TargetPlatform.windows &&
            defaultTargetPlatform != TargetPlatform.macOS,
        contentWidth: desktopShortcutsSupported
            ? 1360
            : PageFrame.maxContentWidth,
        fillViewport: true,
        child: _DesktopHome(
          controller: controller,
          strings: strings,
          header: [notice, errorSlot],
        ),
      ),
    );
  }
}

/// Shares a small, bounded amount of breathing room across the phone
/// sections on tall screens. Large text and short viewports keep the compact
/// spacing.
double _phoneExpansion(BuildContext context) {
  final media = MediaQuery.of(context);
  if (media.textScaler.scale(14) > 21) return 0;
  final usableHeight = media.size.height - media.viewPadding.vertical;
  return ((usableHeight - 812) / 120).clamp(0, 1).toDouble();
}

/// Let the chart take the spare height after measuring translations and warnings.
class _DesktopHome extends StatelessWidget {
  const _DesktopHome({
    required this.controller,
    required this.strings,
    required this.header,
  });

  final AppController controller;
  final AppStrings strings;
  final List<Widget> header;

  /// The traffic chart grows into spare window height up to this card height.
  static const double _maxTrafficExtent = 520;
  static const double _cardGap = VoidlineSpace.s;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final largeText = MediaQuery.textScalerOf(context).scale(14) > 21;
      final split = desktopShortcutsSupported && !largeText && width >= 980;
      final ring = split
          ? (width * .17).clamp(176.0, 224.0)
          : !largeText && width >= 620
          ? (width >= 760 ? 224.0 : 184.0)
          : null;
      final hero = Panel(
        key: const ValueKey('home-desktop-hero'),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
        radius: VoidlineRadii.hero,
        gradient: Theme.of(context).colorScheme.heroGradient,
        child: Center(
          child: HomeConnectionHero(
            controller: controller,
            strings: strings,
            ringSize: ring,
          ),
        ),
      );
      final controls = Panel(
        key: const ValueKey('home-desktop-controls'),
        padding: EdgeInsets.all(split ? 10 : 4),
        radius: split ? VoidlineRadii.hero : VoidlineRadii.card,
        color: split ? Theme.of(context).colorScheme.surfaceContainerLow : null,
        child: Center(
          child: HomeDesktopControls(controller: controller, fill: split),
        ),
      );
      return FillColumn(
        maxLastExtent: split ? 680 : _maxTrafficExtent,
        children: [
          ...header,
          if (split)
            _SessionRow(
              direction: Directionality.of(context),
              children: [hero, controls],
            )
          else ...[
            hero,
            const SizedBox(height: _cardGap),
            controls,
          ],
          SizedBox(height: split ? VoidlineSpace.m : _cardGap),
          HomeTrafficCard(controller: controller),
        ],
      );
    },
  );
}

/// Match the two cards without fixing their height. A tight second layout
/// would isolate the cells from their parent, so a newly added Retry button
/// or save error could overflow instead of growing the row.
class _SessionRow extends MultiChildRenderObjectWidget {
  const _SessionRow({required this.direction, required super.children});

  final TextDirection direction;

  @override
  _RenderSessionRow createRenderObject(BuildContext context) =>
      _RenderSessionRow(direction);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSessionRow renderObject,
  ) {
    renderObject.direction = direction;
  }
}

class _SessionParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderSessionRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _SessionParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _SessionParentData> {
  _RenderSessionRow(this._direction);

  TextDirection _direction;
  set direction(TextDirection value) {
    if (value == _direction) return;
    _direction = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _SessionParentData) {
      child.parentData = _SessionParentData();
    }
  }

  @override
  void performLayout() {
    assert(childCount == 2);
    final hero = firstChild!;
    final controls = lastChild!;
    final width = constraints.maxWidth;
    final space = width - VoidlineSpace.m;
    final heroWidth = space * 3 / 5;
    final controlsWidth = space - heroWidth;
    void measure(RenderBox card, double width, [double minHeight = 0]) {
      card.layout(
        BoxConstraints(minWidth: width, maxWidth: width, minHeight: minHeight),
        parentUsesSize: true,
      );
    }

    measure(hero, heroWidth);
    measure(controls, controlsWidth);
    if (hero.size.height < controls.size.height) {
      measure(hero, heroWidth, controls.size.height);
    } else if (controls.size.height < hero.size.height) {
      measure(controls, controlsWidth, hero.size.height);
    }
    final rtl = _direction == TextDirection.rtl;
    (hero.parentData! as _SessionParentData).offset = Offset(
      rtl ? width - heroWidth : 0,
      0,
    );
    (controls.parentData! as _SessionParentData).offset = Offset(
      rtl ? 0 : width - controlsWidth,
      0,
    );
    size = constraints.constrain(Size(width, hero.size.height));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

class _HomeAdvisoryNotices extends StatelessWidget {
  const _HomeAdvisoryNotices({required this.controller});

  final AppController controller;

  @override
  Widget build(
    BuildContext context,
  ) => ControllerSelector<(bool, bool, bool, bool)>(
    controller: controller,
    active: (app) => app.section == AppSection.home,
    selector: (app) => (
      app.hasCustomZeroTrustEndpointRisk,
      app.snapshot.isConnected &&
          app.snapshot.endpointSource == 'manual_ipv4_fallback',
      (app.keychainAccessPending ||
              (defaultTargetPlatform == TargetPlatform.linux &&
                  !app.profileIdentitiesLoading &&
                  app.lastError == null)) &&
          app.identityState(app.activeProfileId) == ProfileIdentityState.locked,
      app.busy,
    ),
    builder: (context, state) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.$2)
          Padding(
            padding: const EdgeInsets.only(bottom: VoidlineSpace.m),
            child: HintText(
              controller.strings.get('endpoint_preset_fallback_active'),
              key: const ValueKey('home-endpoint-preset-fallback'),
            ),
          ),
        if (state.$3 && defaultTargetPlatform == TargetPlatform.linux)
          Padding(
            padding: const EdgeInsets.only(bottom: VoidlineSpace.m),
            child: HintText(
              controller.strings.get('linux_keyring_unavailable'),
            ),
          )
        else if (state.$3)
          Padding(
            padding: const EdgeInsets.only(bottom: VoidlineSpace.m),
            child: WarningBanner(
              key: const ValueKey('home-macos-keychain-access'),
              title: controller.strings.get('macos_keychain_unlock_title'),
              message: controller.strings.get('macos_keychain_unlock_body'),
              action: TextButton.icon(
                key: const ValueKey('home-macos-keychain-allow'),
                onPressed: state.$4 ? null : controller.allowKeychainAccess,
                icon: const Icon(LucideIcons.keyRound, size: 18),
                label: Text(controller.strings.get('macos_keychain_unlock')),
              ),
            ),
          ),
        if (state.$1)
          Padding(
            padding: const EdgeInsets.only(bottom: VoidlineSpace.m),
            child: WarningBanner(
              key: const ValueKey('home-zero-trust-endpoint-risk'),
              danger: true,
              title: controller.strings.get(
                'zero_trust_endpoint_home_risk_title',
              ),
              message: controller.strings.get(
                'zero_trust_endpoint_home_risk_body',
              ),
            ),
          ),
      ],
    ),
  );
}

class _ErrorSlot extends StatelessWidget {
  const _ErrorSlot({
    required this.controller,
    required this.strings,
    this.onOpenDiagnostics,
  });

  final AppController controller;
  final AppStrings strings;
  final VoidCallback? onOpenDiagnostics;

  /// The chosen exit failed, not WARP itself, so another exit can help.
  static ({bool region, bool chain}) _exitFailure(AppController app) {
    final snapshot = app.snapshot;
    final profile = app.activeProfile;
    if (snapshot.phase != ConnectionPhase.error ||
        !exitPickerAvailable(app.engineCapabilities)) {
      return (region: false, chain: false);
    }
    final chain = snapshot.chainExit;
    return (
      region:
          profile.regionEnabled &&
          (snapshot.failure?.sanitizedDetail?.startsWith('exit_region_') ??
              false),
      chain:
          profile.chainEnabled &&
          (chain.failureSource == 'proxy_node' ||
              chain.failureSource == null &&
                  (chain.stage == 'error' ||
                      snapshot.vpnGate.stage == 'error')),
    );
  }

  Future<void> _retryDefaultExit(BuildContext context) async {
    const choice = DefaultExit();
    final intent = controller.connectionIntent;
    final target = exitChange(controller.activeProfile, choice).profile;
    if (!await applyExitChoice(context, controller, choice) ||
        !context.mounted ||
        intent != controller.connectionIntent ||
        !sameExitInputs(controller.activeProfile, target) ||
        !controller.connectionActionEnabled ||
        controller.connectionActionDisconnects ||
        controller.networkShortcutsLocked) {
      return;
    }
    await controller.retry();
  }

  @override
  Widget build(BuildContext context) {
    return ControllerSelector<
      ({
        String? error,
        bool failed,
        ({bool region, bool chain}) exit,
        OnboardingPhase? setup,
        bool busy,
      })
    >(
      controller: controller,
      active: (controller) => controller.section == AppSection.home,
      selector: (controller) => (
        error: controller.lastError,
        failed: controller.snapshot.phase == ConnectionPhase.error,
        exit: _exitFailure(controller),
        setup: controller.showAccountSetup ? controller.onboardingPhase : null,
        busy: controller.showAccountSetup && controller.busy,
      ),
      builder: (context, view) {
        if (view.setup case final phase?) {
          final pending =
              view.busy ||
              phase == OnboardingPhase.submitting ||
              (phase == OnboardingPhase.reconciling && view.error == null);
          final uncertain = phase == OnboardingPhase.interrupted;
          return BannerSlot(
            child: pending
                ? Semantics(
                    liveRegion: true,
                    child: HintText(
                      strings.get(
                        phase == OnboardingPhase.reconciling
                            ? 'onboarding_reconciling'
                            : 'onboarding_submitting',
                      ),
                    ),
                  )
                : WarningBanner(
                    title: strings.get('identity_title'),
                    message: uncertain
                        ? strings.get('onboarding_result_unknown')
                        : view.error ?? strings.get('register_new'),
                    action: TextButton(
                      key: const ValueKey('home-setup-retry'),
                      onPressed: () => controller.setupFreeAccount(retry: true),
                      child: Text(
                        strings.get(
                          uncertain ? 'onboarding_retry_registration' : 'retry',
                        ),
                      ),
                    ),
                  ),
          );
        }
        final diagnose = view.failed && onOpenDiagnostics != null
            ? TextButton.icon(
                key: const ValueKey('home-error-diagnostics'),
                onPressed: onOpenDiagnostics,
                icon: const Icon(LucideIcons.stethoscope),
                label: Text(strings.get('diag_start')),
              )
            : null;
        // An exit that could not be reached or verified is fixed by choosing
        // again, never by silently leaving the requested one.
        final exit = view.exit.region || view.exit.chain
            ? Wrap(
                spacing: VoidlineSpace.xs,
                runSpacing: VoidlineSpace.xxs,
                children: [
                  TextButton.icon(
                    key: const ValueKey('home-error-exit-change'),
                    onPressed: () => showExitPicker(context, controller),
                    icon: const Icon(LucideIcons.mapPin),
                    label: Text(strings.get('exit_change')),
                  ),
                  if (view.exit.region)
                    TextButton.icon(
                      key: const ValueKey('home-error-region-default'),
                      onPressed: () => _retryDefaultExit(context),
                      icon: const Icon(LucideIcons.globe),
                      label: Text(strings.get('region_clear_retry')),
                    ),
                  ?diagnose,
                ],
              )
            : null;
        return BannerSlot(
          child: view.error == null
              ? null
              : WarningBanner(
                  // The connection heading already names a failed connection.
                  // Other operations share this slot and get a neutral title.
                  title: view.failed ? null : strings.get('error_generic'),
                  message: view.error!,
                  danger: true,
                  compact: defaultTargetPlatform == TargetPlatform.android,
                  onDismiss: controller.clearError,
                  // A failed connection gets a next step beyond Retry; other
                  // operations sharing this slot report their own outcome.
                  action: exit ?? diagnose,
                ),
        );
      },
    );
  }
}
