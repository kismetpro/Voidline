import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import 'core/app_strings.dart';
import 'models/app_models.dart';
import 'screens/shell_screen.dart';
import 'services/engine_client.dart';
import 'services/engine_client_factory.dart';
import 'services/gui_startup_observation.dart';
import 'services/platform_shell_bridge.dart';
import 'services/update_downloader.dart';
import 'state/app_controller.dart';
import 'state/window_frame.dart';
import 'ui/dynamic_color_host.dart';
import 'ui/voidline_theme.dart';
import 'widgets/controller_selector.dart';
import 'widgets/tv_input_scope.dart';
import 'widgets/window_titlebar.dart';

typedef _BootstrapView = ({
  bool initialized,
  bool onboardingComplete,
  ThemePreference theme,
  bool dynamicColor,
  LocalePreference locale,
  String catalogId,
  String? startupError,
  bool uiVisible,
});

class VoidlineBootstrap extends StatefulWidget {
  const VoidlineBootstrap({
    super.key,
    this.engine,
    this.updateDownloader,
    this.builder,
  });

  final EngineClient? engine;
  final UpdateDownloader? updateDownloader;
  final TransitionBuilder? builder;

  @override
  State<VoidlineBootstrap> createState() => _VoidlineBootstrapState();
}

class _VoidlineBootstrapState extends State<VoidlineBootstrap>
    with WidgetsBindingObserver {
  late final AppController controller;
  late final PlatformShellBridge shellBridge;
  bool _waitingForFirstShow =
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  bool _shown = false;
  bool _checkNotifications = false;

  // Run only after the first visible shell frame. A tray launch, a paused
  // Activity and a data reset must never create an account in the background.
  void _afterShow() {
    if (!mounted || !controller.initialized || !controller.uiVisible) return;
    if (defaultTargetPlatform == TargetPlatform.android &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (!_shown || controller.freeAccountSetupDeferred) {
      _shown = true;
      if (!controller.onboardingComplete) {
        _checkNotifications = true;
        unawaited(controller.setupFreeAccount());
        return;
      }
    }
    if (_checkNotifications && controller.onboardingComplete) {
      _checkNotifications = false;
      if (controller.requiresOnboardingPermissions &&
          controller.onboardingPermissions?.notification ==
              OnboardingNotificationPermission.notRequested) {
        unawaited(controller.prepareOnboardingPermissions());
      }
    }
  }

  @override
  void initState() {
    super.initState();
    controller = AppController(
      widget.engine ?? createDefaultEngineClient(),
      updateDownloader: widget.updateDownloader,
    );
    controller.noteSystemLocale(
      WidgetsBinding.instance.platformDispatcher.locale,
    );
    if (_waitingForFirstShow) {
      // The native visibility query also covers an initially hidden --background
      // launch, before Flutter has received any window lifecycle transition.
      controller.setUiVisible(false);
    }
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null) didChangeAppLifecycleState(lifecycle);
    shellBridge = PlatformShellBridge(controller);
    if (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        GuiStartupObservation.instance.mark(2);
        controller.initialize();
      });
    } else {
      controller.initialize();
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    controller.noteSystemLocale(
      locales?.firstOrNull ?? WidgetsBinding.instance.platformDispatcher.locale,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Desktop tray sessions keep observing while their window is hidden.
    if (state == AppLifecycleState.resumed &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.macOS)) {
      unawaited(controller.refreshDesktopLoginItem());
    }
    if (defaultTargetPlatform != TargetPlatform.android) return;
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        controller.setObservationVisible(false);
      case AppLifecycleState.resumed:
        controller.setObservationVisible(true);
        WidgetsBinding.instance.addPostFrameCallback((_) => _afterShow());
        WidgetsBinding.instance.ensureVisualUpdate();
      case AppLifecycleState.inactive:
        // Focus loss (including permission dialogs) can leave the UI visible.
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    shellBridge.dispose();
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TvInputHost(
      child: ControllerSelector<_BootstrapView>(
        controller: controller,
        observeWhenHidden: true,
        selector: (controller) => (
          initialized: controller.initialized,
          startupError: controller.startupError,
          onboardingComplete: controller.onboardingComplete,
          theme: controller.themePreference,
          dynamicColor: controller.dynamicColorEnabled,
          locale: controller.localePreference,
          catalogId: controller.strings.catalogId,
          uiVisible: controller.uiVisible,
        ),
        builder: (context, view) {
          // A desktop tray launch needs the controller and platform bridge,
          // but no tabs yet. Once opened, retain navigation and unsaved edits
          // across subsequent hides.
          if (view.uiVisible) _waitingForFirstShow = false;
          if (view.initialized &&
              view.uiVisible &&
              (!_shown ||
                  controller.freeAccountSetupDeferred ||
                  (_checkNotifications && view.onboardingComplete))) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _afterShow());
          }
          final themeMode = switch (view.theme) {
            ThemePreference.system => ThemeMode.system,
            ThemePreference.light => ThemeMode.light,
            ThemePreference.dark => ThemeMode.dark,
          };
          final locale = view.locale == LocalePreference.system
              ? null
              : AppStrings(view.locale).locale;
          return VoidlineDynamicColorHost(
            enabled: view.dynamicColor,
            builder: (lightDynamic, darkDynamic) => MaterialApp(
              title: 'Voidline',
              debugShowCheckedModeBanner: false,
              theme: VoidlineTheme.light(scheme: lightDynamic),
              darkTheme: VoidlineTheme.dark(scheme: darkDynamic),
              themeMode: themeMode,
              locale: locale,
              localeListResolutionCallback: (locales, _) => AppStrings(
                view.locale,
                systemLocale: locales?.firstOrNull,
              ).locale,
              supportedLocales: const <Locale>[
                Locale('en'),
                Locale('zh', 'CN'),
                Locale('zh', 'HK'),
                Locale('zh', 'TW'),
                Locale('ja'),
                Locale('ko'),
                Locale('es'),
                Locale('pt', 'BR'),
                Locale('fr'),
                Locale('nl'),
                Locale('tr'),
                Locale('ru'),
                Locale('fa'),
                Locale('ar'),
                Locale('de'),
                Locale('id'),
                Locale('it'),
                Locale('pl'),
                Locale('th'),
                Locale('uk'),
                Locale('vi'),
              ],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              builder: (context, child) {
                final content = WindowFrame.instance.enabled
                    ? _WindowChrome(
                        controller: controller,
                        child: child ?? const SizedBox.shrink(),
                      )
                    : child ?? const SizedBox.shrink();
                return VoidlineThemeScope(
                  child: TickerMode(
                    enabled: view.uiVisible,
                    child: widget.builder?.call(context, content) ?? content,
                  ),
                );
              },
              home: !view.initialized
                  ? _LoadingScreen(
                      controller: controller,
                      error: view.startupError,
                    )
                  : _waitingForFirstShow
                  ? const SizedBox.shrink()
                  : ShellScreen(controller: controller),
            ),
          );
        },
      ),
    );
  }
}

typedef _ChromeView = ({ConnectionPhase phase, LocalePreference locale});

/// Wraps every route in the Flutter-drawn desktop caption.
class _WindowChrome extends StatelessWidget {
  const _WindowChrome({required this.controller, required this.child});

  final AppController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ControllerSelector<_ChromeView>(
      controller: controller,
      selector: (controller) => (
        phase: controller.snapshot.phase,
        locale: controller.localePreference,
      ),
      builder: (context, view) => WindowFrameScaffold(
        strings: controller.strings,
        phase: view.phase,
        child: child,
      ),
    );
  }
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen({required this.controller, this.error});
  final AppController controller;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: error != null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.error_outline_rounded,
                      size: 40,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(height: 16),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Text(
                        error!,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyLarge,
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: controller.initialize,
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(controller.strings.get('retry')),
                    ),
                  ],
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Semantics(
                    label: controller.strings.get('app_loading'),
                    child: const M3ELoadingIndicator(
                      variant: M3ELoadingIndicatorVariant.contained,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    controller.strings.get('app_name'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
