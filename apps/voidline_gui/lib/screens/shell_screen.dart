import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/chain_strings.dart';
import '../models/app_models.dart';
import '../state/app_controller.dart';
import '../ui/voidline_motion.dart';
import '../widgets/animated_index_stack.dart';
import '../widgets/controller_selector.dart';
import '../widgets/desktop_shortcuts.dart';
import '../widgets/section_navigator.dart';
import '../widgets/tv_input_scope.dart';
import 'diagnostics_screen.dart';
import 'home_screen.dart';
import 'profiles_screen.dart';
import 'proxy_section.dart';
import 'settings_screen.dart';

class ShellScreen extends StatefulWidget {
  const ShellScreen({required this.controller, super.key});

  final AppController controller;

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> {
  AppController get controller => widget.controller;
  final _sectionNavigators = <AppSection, GlobalKey<SectionNavigatorState>>{
    AppSection.profiles: GlobalKey<SectionNavigatorState>(),
    AppSection.proxy: GlobalKey<SectionNavigatorState>(),
    AppSection.settings: GlobalKey<SectionNavigatorState>(),
  };
  bool _changingSection = false;
  bool _openingDiagnostics = false;
  bool _navigationScheduled = false;
  PageRoute<void>? _profilesRoute;
  late final bool Function() _nativeNetworkActionGuard =
      _canRunNativeNetworkAction;
  bool _nativeActionNotificationScheduled = false;

  void _nativeActionAvailabilityChanged() {
    if (_nativeActionNotificationScheduled) return;
    _nativeActionNotificationScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _nativeActionNotificationScheduled = false;
      if (mounted) controller.notifyNativeNetworkActionGuardChanged();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _canRunNativeNetworkAction() =>
      mounted &&
      !_changingSection &&
      routeChainIsCurrent(context) &&
      (_sectionNavigators[controller.section]
              ?.currentState
              ?.nativeNetworkActionsAllowed ??
          true);

  static const _sectionKeys = <LogicalKeyboardKey>[
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
  ];

  @override
  void initState() {
    super.initState();
    controller.nativeNetworkActionGuard = _nativeNetworkActionGuard;
    controller.addListener(_navigationRequested);
    _navigationRequested();
    if (desktopShortcutsSupported) {
      HardwareKeyboard.instance.addHandler(_handleShortcut);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Most dialogs use the root navigator; section observers cover local
    // popups and edits, while this subscription tracks those outer dialogs.
    ModalRoute.of(context);
    _nativeActionAvailabilityChanged();
  }

  @override
  void didUpdateWidget(covariant ShellScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != controller) {
      if (oldWidget.controller.nativeNetworkActionGuard ==
          _nativeNetworkActionGuard) {
        oldWidget.controller.nativeNetworkActionGuard = null;
      }
      controller.nativeNetworkActionGuard = _nativeNetworkActionGuard;
      oldWidget.controller.removeListener(_navigationRequested);
      controller.addListener(_navigationRequested);
      _navigationRequested();
    }
  }

  /// Startup requests can precede the first mounted section navigator. Consume
  /// each request once, after a frame, and route it into Settings.
  void _navigationRequested() {
    if (!controller.settingsNavigationPending &&
        controller.pendingProfilesDestination == null) {
      return;
    }
    // Hidden sections defer rebuilding and cannot mount a lazy navigator yet.
    if (!controller.uiVisible) return;
    if (_changingSection) {
      controller.takeSettingsNavigation();
      controller.takeProfilesDestination();
      return;
    }
    if (_navigationScheduled) return;
    _navigationScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _navigationScheduled = false;
      if (!mounted || !controller.uiVisible) return;
      if (controller.takeSettingsNavigation()) {
        _openNativeSettings();
        return;
      }
      final destination = controller.takeProfilesDestination();
      if (destination == null) return;
      if (controller.section == AppSection.profiles &&
          _sectionNavigators[AppSection.profiles]?.currentState != null) {
        unawaited(_openProfilesInHiddenSection(destination));
      } else {
        unawaited(_openProfilesInSettings(destination));
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Compatibility route for callers mounted on the legacy Profiles section:
  /// keep account and scene subpages inside that section's own stack.
  Future<void> _openProfilesInHiddenSection(
    ProfilesDestination destination,
  ) async {
    if (_changingSection) return;
    _changingSection = true;
    final selectedController = controller;
    try {
      final profiles = _sectionNavigators[AppSection.profiles]?.currentState;
      if (profiles == null) return;
      if (destination == ProfilesDestination.accounts &&
          _profilesRoute?.isCurrent == true) {
        return;
      }
      if (!await profiles.closeSubpages()) return;
      if (!mounted || controller != selectedController) return;
      if (destination == ProfilesDestination.subscriptions) {
        controller.setProfilesTab(ProfilesTab.subscriptions);
        return;
      }
      if (destination != ProfilesDestination.accounts) return;
      if (controller.engineCapabilities?.connectionScenarios == false) {
        controller.setProfilesTab(ProfilesTab.scenes);
        return;
      }
      final navigator = profiles.navigator;
      if (navigator == null) return;
      final route = MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/profiles/accounts'),
        builder: (_) => AccountsPage(controller: selectedController),
      );
      _profilesRoute = route;
      unawaited(
        navigator.push<void>(route).whenComplete(() {
          if (_profilesRoute == route) _profilesRoute = null;
        }),
      );
    } finally {
      _changingSection = false;
      _nativeActionAvailabilityChanged();
    }
  }

  Future<void> _openProfilesInSettings(ProfilesDestination destination) async {
    final selectedController = controller;
    if (controller.section != AppSection.settings) {
      if (!await _selectSection(AppSection.settings)) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          controller != selectedController ||
          controller.section != AppSection.settings) {
        return;
      }
    }
    final section = _sectionNavigators[AppSection.settings]?.currentState;
    if (section == null || section.closing) return;
    final navigator = section.navigator;
    if (navigator == null) return;
    if (destination == ProfilesDestination.accounts &&
        _profilesRoute?.isCurrent == true) {
      return;
    }
    final Widget page;
    final String name;
    switch (destination) {
      case ProfilesDestination.accounts:
        name = '/settings/accounts';
        page = AccountsPage(controller: selectedController);
      case ProfilesDestination.subscriptions:
        selectedController.setProfilesTab(ProfilesTab.subscriptions);
        name = '/settings/profiles';
        page = ProfilesScreen(controller: selectedController, embedded: true);
      case ProfilesDestination.root:
        name = '/settings/profiles';
        page = ProfilesScreen(controller: selectedController, embedded: true);
    }
    final route = MaterialPageRoute<void>(
      settings: RouteSettings(name: name),
      builder: (_) => page,
    );
    _profilesRoute = route;
    unawaited(
      navigator.push<void>(route).whenComplete(() {
        if (_profilesRoute == route) _profilesRoute = null;
      }),
    );
  }

  @override
  void dispose() {
    if (controller.nativeNetworkActionGuard == _nativeNetworkActionGuard) {
      controller.nativeNetworkActionGuard = null;
    }
    controller.removeListener(_navigationRequested);
    if (desktopShortcutsSupported) {
      HardwareKeyboard.instance.removeHandler(_handleShortcut);
    }
    super.dispose();
  }

  void _openNativeSettings() {
    if (mounted && routeChainIsCurrent(context)) {
      unawaited(_selectSection(AppSection.settings));
    }
  }

  /// Cmd/Ctrl+1–3 select a section. Escape and Alt+Left step back.
  bool _handleShortcut(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted || !routeChainIsCurrent(context)) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    final primary = mac
        ? keyboard.isMetaPressed && !keyboard.isControlPressed
        : keyboard.isControlPressed && !keyboard.isMetaPressed;
    if (mac &&
        primary &&
        key == LogicalKeyboardKey.comma &&
        !keyboard.isAltPressed &&
        !keyboard.isShiftPressed) {
      _openNativeSettings();
      return true;
    }
    final index = _sectionKeys.indexOf(key);
    if (index >= 0 &&
        primary &&
        !keyboard.isAltPressed &&
        !keyboard.isShiftPressed) {
      final sections = controller.availableSections;
      if (index >= sections.length) return false;
      unawaited(_selectSection(sections[index]));
      return true;
    }
    final back =
        key == LogicalKeyboardKey.escape &&
            !keyboard.isControlPressed &&
            !keyboard.isAltPressed &&
            !textInputHasFocus ||
        key == LogicalKeyboardKey.arrowLeft &&
            keyboard.isAltPressed &&
            !keyboard.isControlPressed &&
            !keyboard.isShiftPressed;
    return back && _goBack();
  }

  bool _goBack() {
    final section = controller.section;
    if (section == AppSection.home || _changingSection) return false;
    final stack = _sectionNavigators[section]?.currentState;
    // Escape belongs to an open dropdown or menu.
    if (stack == null || stack.popupOpen) return false;
    unawaited(stack.back());
    return true;
  }

  void _returnHome() => unawaited(_selectSection(AppSection.home));

  Future<void> _openDiagnostics() async {
    if (_openingDiagnostics) return;
    _openingDiagnostics = true;
    final selectedController = controller;
    try {
      if (!await _selectSection(AppSection.settings)) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          controller != selectedController ||
          controller.section != AppSection.settings) {
        return;
      }
      final section = _sectionNavigators[AppSection.settings]?.currentState;
      // An open Settings subpage keeps its unsaved-changes guard.
      if (section == null || !await section.closeSubpages()) return;
      final navigator = section.navigator;
      if (!mounted || controller != selectedController || navigator == null) {
        return;
      }
      startStandardDiagnostics(controller);
      unawaited(
        navigator.push<void>(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: '/settings/diagnostics'),
            builder: (_) => DiagnosticsScreen(controller: controller),
          ),
        ),
      );
    } finally {
      _openingDiagnostics = false;
    }
  }

  Future<bool> _selectSection(AppSection section) async {
    // Explicit navigation supersedes an unhandled launch request.
    controller.takeSettingsNavigation();
    controller.takeProfilesDestination();
    if (_changingSection) return false;
    _changingSection = true;
    final selectedController = controller;
    try {
      final navigator = _sectionNavigators[controller.section]?.currentState;
      if (navigator != null && !await navigator.closeSubpages()) {
        return false;
      }
      if (!mounted || controller != selectedController) return false;
      controller.selectSection(section);
      return true;
    } finally {
      _changingSection = false;
      _nativeActionAvailabilityChanged();
    }
  }

  Widget _root(AppSection section, Widget child) {
    final strings = controller.strings;
    return Column(
      children: [
        Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('section-home'),
                  tooltip: strings.get('home'),
                  onPressed: _goBack,
                  icon: const Icon(LucideIcons.arrowLeftDir),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    section == AppSection.proxy
                        ? strings.chain('title')
                        : strings.get('profiles'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ControllerSelector<AppSection>(
      controller: controller,
      selector: (controller) => controller.section,
      builder: (context, section) {
        final pages = <Widget>[
          // Home subscribes per block, so it takes the controller directly.
          HomeScreen(
            key: const ValueKey<String>('home-page'),
            controller: controller,
            onOpenDiagnostics: () => unawaited(_openDiagnostics()),
          ),
          _root(
            AppSection.proxy,
            ProxySection(
              navigatorKey: _sectionNavigators[AppSection.proxy]!,
              controller: controller,
              active: section == AppSection.proxy,
              onRootBack: _returnHome,
              onInteractionChanged: _nativeActionAvailabilityChanged,
            ),
          ),
          SectionNavigator(
            key: _sectionNavigators[AppSection.settings],
            active: section == AppSection.settings,
            rootName: '/settings',
            onRootBack: _returnHome,
            onInteractionChanged: _nativeActionAvailabilityChanged,
            builder: (context) =>
                ControllerSelector<
                  ({
                    ThemePreference theme,
                    bool dynamicColorEnabled,
                    LocalePreference locale,
                    bool startOnBoot,
                    bool startOnBootBusy,
                    bool closeToTray,
                    bool closeToTrayBusy,
                    bool trayAvailable,
                    bool hideFromRecents,
                    bool hideFromRecentsKnown,
                    bool hideFromRecentsBusy,
                    bool recentsSettingsError,
                    bool tunnelOutputSupported,
                    int activeTunnelHosts,
                    bool subscriptionsSupported,
                    bool desktopPerApp,
                    PerAppProxySettings perAppProxy,
                    bool networkShortcutsLocked,
                    String? networkMessage,
                    bool networkCanReconnect,
                    bool networkCanRefresh,
                    bool networkRefreshing,
                    bool networkQualitySupported,
                    bool updateChecksEnabled,
                    bool? torWarmup,
                    UpdateCheckResult? updateResult,
                    UpdateOperationPhase updatePhase,
                    int updateDownloadedBytes,
                    int updateTotalBytes,
                    String? updateError,
                    String? downloadedUpdatePath,
                    bool busy,
                    String? error,
                    String? notice,
                    VoidlineProfile profile,
                  })
                >(
                  key: const ValueKey<String>('settings-controller-selector'),
                  controller: controller,
                  active: (controller) =>
                      controller.section == AppSection.settings,
                  selector: (controller) => (
                    theme: controller.themePreference,
                    dynamicColorEnabled: controller.dynamicColorEnabled,
                    locale: controller.localePreference,
                    startOnBoot: controller.startOnBoot,
                    startOnBootBusy: controller.startOnBootBusy,
                    closeToTray: controller.closeToTray,
                    closeToTrayBusy: controller.closeToTrayBusy,
                    trayAvailable: controller.trayAvailable,
                    hideFromRecents: controller.hideFromRecents,
                    hideFromRecentsKnown: controller.hideFromRecentsKnown,
                    hideFromRecentsBusy: controller.hideFromRecentsBusy,
                    recentsSettingsError: controller.recentsSettingsError,
                    tunnelOutputSupported: controller.tunnelOutputSupported,
                    activeTunnelHosts: controller.activeTunnelHosts,
                    subscriptionsSupported:
                        controller.endpointSubscriptions.supported,
                    desktopPerApp: controller.supportsDesktopPerApp,
                    perAppProxy: controller.perAppProxy,
                    networkShortcutsLocked: controller.networkShortcutsLocked,
                    networkMessage: controller.networkSettingsMessage,
                    networkCanReconnect: controller.networkSettingsCanReconnect,
                    networkCanRefresh: controller.networkSettings.canRefresh,
                    networkRefreshing: controller.networkSettings.refreshing,
                    networkQualitySupported:
                        controller.engineCapabilities?.networkQuality ?? false,
                    updateChecksEnabled: controller.updateChecksEnabled,
                    torWarmup: controller.engineCapabilities?.chainTor == true
                        ? controller.torWarmupEnabled
                        : null,
                    updateResult: controller.updateResult,
                    updatePhase: controller.updatePhase,
                    updateDownloadedBytes: controller.updateDownloadedBytes,
                    updateTotalBytes: controller.updateTotalBytes,
                    updateError: controller.updateError,
                    downloadedUpdatePath: controller.downloadedUpdatePath,
                    busy: controller.busy,
                    error: controller.lastError,
                    notice: controller.lastNotice,
                    profile: controller.activeProfile,
                  ),
                  builder: (context, _) =>
                      SettingsScreen(controller: controller, onBack: _goBack),
                ),
          ),
          SectionNavigator(
            key: _sectionNavigators[AppSection.profiles],
            active: section == AppSection.profiles,
            rootName: '/profiles',
            onRootBack: _returnHome,
            onInteractionChanged: _nativeActionAvailabilityChanged,
            builder: (context) => _root(
              AppSection.profiles,
              ProfilesScreen(
                controller: controller,
                gateObservation: true,
                onOpenAccounts: controller.openAccounts,
              ),
            ),
          ),
        ];
        final tv = TvInputScope.enabled(context);
        // Keep one pop entry on the shell, even before a lazy navigator
        // mounts. Popups and subpages belong to the current section first.
        final scaffold = PopScope<void>(
          canPop: section == AppSection.home,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop ||
                _changingSection ||
                section != controller.section ||
                section == AppSection.home) {
              return;
            }
            final stack = _sectionNavigators[section]?.currentState;
            if (stack == null) {
              _returnHome();
            } else {
              unawaited(stack.back());
            }
          },
          child: Scaffold(
            body: SafeArea(
              child: AnimatedIndexStack(
                key: const ValueKey('shell-content'),
                index: switch (section) {
                  AppSection.home => 0,
                  AppSection.proxy => 1,
                  AppSection.settings => 2,
                  AppSection.profiles => 3,
                },
                duration: tv ? Duration.zero : VoidlineMotion.gentle,
                children: pages,
              ),
            ),
          ),
        );
        if (!desktopShortcutsSupported) return scaffold;
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            if (event.buttons & kBackMouseButton != 0) _goBack();
          },
          child: scaffold,
        );
      },
    );
  }
}
