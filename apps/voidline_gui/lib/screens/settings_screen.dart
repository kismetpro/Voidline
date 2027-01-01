import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/legal_links.dart';
import '../models/app_models.dart';
import '../models/network_settings.dart';
import '../state/app_controller.dart';
import '../ui/components.dart';
import '../ui/voidline_theme.dart';
import '../widgets/clear_data_panel.dart';
import '../widgets/controller_selector.dart';
import '../widgets/desktop_shortcuts.dart';
import '../widgets/linux_service_section.dart';
import '../widgets/macos_service_section.dart';
import '../widgets/tv_text_input.dart';
import '../widgets/update_panel.dart';
import 'about_screen.dart';
import 'advanced_settings_screen.dart';
import 'diagnostics_screen.dart';
import 'geo_direct_settings_screen.dart';
import 'network_quality_screen.dart';
import 'per_app_proxy_screen.dart';
import 'profiles_screen.dart';
import 'proxy_screen.dart';
import 'tunnel_hosts_screen.dart';

enum SettingsCategory {
  protection('connection_protection_group', LucideIcons.shieldCheck),
  appearance('appearance_group', LucideIcons.sunMoon),
  application('general', LucideIcons.slidersHorizontal),
  updates('updates', LucideIcons.bell);

  const SettingsCategory(this.label, this.icon);
  final String label;
  final IconData icon;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    required this.controller,
    this.category,
    this.onBack,
    super.key,
  });

  final SettingsCategory? category;

  final VoidCallback? onBack;

  final AppController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'Settings search');

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _find() {
    _searchFocus.requestFocus();
    _search.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _search.text.length,
    );
    final field = _searchFocus.context;
    if (field != null) Scrollable.ensureVisible(field);
  }

  void _clear() {
    setState(_search.clear);
    _searchFocus.requestFocus();
  }

  bool _savingKillSwitch = false;
  AppController get controller => widget.controller;

  Future<void> _savePreference(Future<bool> result) async {
    if (await result || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(controller.strings.get('operation_failed'))),
      );
  }

  Future<void> _setKillSwitch(bool value) async {
    if (_savingKillSwitch || controller.networkShortcutsLocked) return;
    setState(() => _savingKillSwitch = true);
    try {
      await controller.saveNetwork(
        controller.activeProfile.copyWith(killSwitch: value),
        changedFields: const ['kill_switch'],
      );
    } finally {
      if (mounted) setState(() => _savingKillSwitch = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ControllerSelector<Object>(
      controller: controller,
      active: widget.onBack == null
          ? null
          : (app) => app.section == AppSection.settings,
      selector: (controller) => (
        catalog: controller.strings.catalogId,
        theme: controller.themePreference,
        dynamicColorEnabled: controller.dynamicColorEnabled,
        locale: controller.localePreference,
        startOnBoot: controller.startOnBoot,
        startOnBootBusy: controller.startOnBootBusy,
        loginApprovalRequired: controller.loginApprovalRequired,
        closeToTray: controller.closeToTray,
        closeToTrayBusy: controller.closeToTrayBusy,
        trayAvailable: controller.trayAvailable,
        hideFromRecents: controller.hideFromRecents,
        hideFromRecentsKnown: controller.hideFromRecentsKnown,
        hideFromRecentsBusy: controller.hideFromRecentsBusy,
        recentsSettingsError: controller.recentsSettingsError,
        tunnelOutputSupported: controller.tunnelOutputSupported,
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
        settingsStatus: controller.networkSettingsMessage,
        desktopPerApp: controller.supportsDesktopPerApp,
        networkCanReconnect: controller.networkSettingsCanReconnect,
        networkLocked: controller.networkShortcutsLocked,
        canRefresh: controller.networkSettings.canRefresh,
        refreshing: controller.networkSettings.refreshing,
        capabilities: controller.engineCapabilities,
        subscriptions: controller.endpointSubscriptions.supported,
        perApp: controller.perAppProxy,
        hosts: controller.activeTunnelHosts,
      ),
      builder: (context, _) => _page(context),
    );
  }

  Widget _page(BuildContext context) {
    final strings = controller.strings;
    final bool android = defaultTargetPlatform == TargetPlatform.android;
    final bool desktop =
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS;
    final query = _search.text.trim().toLowerCase();
    final words = query.split(RegExp(r'\s+'));
    var found = false;
    (String, Widget) link(LinkRow row) =>
        ([row.title, ?row.subtitle, ?row.value].join(' '), row);
    (String, Widget) setting(List<String> labels, Widget child) =>
        (labels.map((key) => strings.get(key)).join(' '), child);

    List<Widget> groups(List<(String, List<(String, Widget)>)> sections) {
      final result = <Widget>[];
      for (final (title, items) in sections) {
        final matches = [
          for (final (keywords, row) in items)
            if (words.every('$title $keywords'.toLowerCase().contains)) row,
        ];
        if (matches.isEmpty) continue;
        found = true;
        result.add(ContentGroup(title: title, children: matches));
      }
      return result;
    }

    final wide =
        desktop &&
        MediaQuery.sizeOf(context).width >= 1044 &&
        MediaQuery.textScalerOf(context).scale(14) <= 19 &&
        query.isEmpty;
    final autoConnect = setting(
      ['auto_connect'],
      ContentSection(
        padding: RowInsets.tile,
        child: SwitchListTile(
          key: const ValueKey('settings-auto-connect'),
          contentPadding: EdgeInsets.zero,
          secondary: const RowLeadingIcon(LucideIcons.zap),
          title: Text(strings.get('auto_connect')),
          value: controller.activeProfile.autoConnect,
          onChanged: desktop && controller.networkShortcutsLocked
              ? null
              : (value) => controller.updateNetwork(
                  controller.activeProfile.copyWith(autoConnect: value),
                  changedFields: const ['auto_connect'],
                ),
        ),
      ),
    );
    final protection = <(String, Widget)>[
      if (!desktop) autoConnect,
      if (controller.engineCapabilities?.chainTor == true)
        setting(
          ['tor_warmup', 'tor_warmup_help'],
          ContentSection(
            padding: RowInsets.tile,
            child: SwitchListTile(
              key: const ValueKey('settings-tor-warmup'),
              contentPadding: EdgeInsets.zero,
              secondary: const RowLeadingIcon(LucideIcons.globe),
              title: Text(strings.get('tor_warmup')),
              subtitle: Text(strings.get('tor_warmup_help')),
              value: controller.torWarmupEnabled,
              onChanged: (value) =>
                  _savePreference(controller.setTorWarmup(value)),
            ),
          ),
        ),
      setting(
        [
          'kill_switch',
          android ? 'kill_switch_help_android' : 'kill_switch_help',
        ],
        ContentSection(
          padding: RowInsets.tile,
          child: SwitchListTile(
            key: const ValueKey('settings-kill-switch-row'),
            contentPadding: EdgeInsets.zero,
            secondary: const RowLeadingIcon(LucideIcons.shieldCheck),
            title: Text(strings.get('kill_switch')),
            subtitle:
                defaultTargetPlatform == TargetPlatform.macOS &&
                    !controller.tunnelOutputSupported
                ? Text(strings.get('macos_kill_switch_unavailable'))
                : null,
            value: controller.activeProfile.killSwitch,
            onChanged: _savingKillSwitch || controller.networkShortcutsLocked
                ? null
                : _setKillSwitch,
          ),
        ),
      ),
      if (android)
        link(
          LinkRow(
            icon: LucideIcons.shield,
            title: strings.get('always_on_vpn'),
            onTap: controller.openAlwaysOnVpnSettings,
          ),
        ),
    ];
    final appearance = <(String, Widget)>[
      setting(
        ['theme', 'theme_system', 'theme_light', 'theme_dark'],
        ContentSection(
          padding: RowInsets.row,
          child: _SettingRow(
            icon: LucideIcons.sunMoon,
            title: strings.get('theme'),
            control: _Picker<ThemePreference>(
              semanticLabel: strings.get('theme'),
              value: controller.themePreference,
              values: ThemePreference.values,
              onChanged: (value) => _savePreference(controller.setTheme(value)),
              labelOf: (value) => strings.get(switch (value) {
                ThemePreference.system => 'theme_system',
                ThemePreference.light => 'theme_light',
                ThemePreference.dark => 'theme_dark',
              }),
            ),
          ),
        ),
      ),
      setting(
        ['dynamic_color', 'dynamic_color_help'],
        ContentSection(
          padding: RowInsets.tile,
          child: SwitchListTile(
            key: const ValueKey('settings-dynamic-color-row'),
            contentPadding: EdgeInsets.zero,
            secondary: const RowLeadingIcon(LucideIcons.palette),
            title: Text(strings.get('dynamic_color')),

            value: controller.dynamicColorEnabled,
            onChanged: (value) =>
                _savePreference(controller.setDynamicColorEnabled(value)),
          ),
        ),
      ),
      setting(
        ['language'],
        ContentSection(
          padding: RowInsets.row,
          child: _SettingRow(
            icon: LucideIcons.languages,
            title: strings.get('language'),
            control: _Picker<LocalePreference>(
              semanticLabel: strings.get('language'),
              value: controller.localePreference,
              values: LocalePreference.pickerOrder,
              onChanged: (value) =>
                  _savePreference(controller.setLocale(value)),
              labelOf: (value) => strings.get(value.languageLabelKey),
            ),
          ),
        ),
      ),
    ];
    final application = <(String, Widget)>[
      setting(
        [
          'start_on_boot',
          if (controller.loginApprovalRequired) 'macos_login_approval',
        ],
        ContentSection(
          padding: RowInsets.tile,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const RowLeadingIcon(LucideIcons.power),
              title: Text(strings.get('start_on_boot')),
              subtitle: controller.loginApprovalRequired
                  ? Text(strings.get('macos_login_approval'))
                  : null,
              value: controller.startOnBoot,
              onChanged: controller.startOnBootBusy
                  ? null
                  : controller.setStartOnBoot,
            ),
            if (controller.loginApprovalRequired)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  key: const ValueKey('settings-cancel-login-item'),
                  onPressed: controller.startOnBootBusy
                      ? null
                      : () => controller.setStartOnBoot(false),
                  child: Text(strings.get('cancel')),
                ),
              ),
          ],
        ),
      ),
      if (android)
        setting(
          ['hide_from_recents', 'hide_from_recents_help'],
          ContentSection(
            padding: RowInsets.tile,
            children: [
              SwitchListTile(
                key: const ValueKey('settings-hide-recents'),
                contentPadding: EdgeInsets.zero,
                secondary: const RowLeadingIcon(LucideIcons.layers3),
                title: Text(strings.get('hide_from_recents')),
                subtitle: controller.recentsSettingsError
                    ? Text(strings.get('hide_recents_failed'))
                    : !controller.hideFromRecentsKnown
                    ? Text(strings.get('hide_recents_loading'))
                    : null,
                value: controller.hideFromRecents,
                onChanged: controller.canSetHideFromRecents
                    ? controller.setHideFromRecents
                    : null,
              ),
              if (controller.recentsSettingsError)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    key: const ValueKey('settings-recents-retry'),
                    onPressed: controller.canRefreshRecents
                        ? controller.refreshHideFromRecents
                        : null,
                    child: Text(strings.get('retry')),
                  ),
                ),
            ],
          ),
        ),
      if (desktop) autoConnect,
      if (desktop)
        setting(
          ['close_to_tray'],
          ContentSection(
            padding: RowInsets.tile,
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const RowLeadingIcon(LucideIcons.panelTopClose),
              title: Text(strings.get('close_to_tray')),
              subtitle: controller.trayAvailable
                  ? null
                  : Text(strings.get('linux_tray_unavailable')),
              value: controller.closeToTray,
              onChanged: controller.trayAvailable && !controller.closeToTrayBusy
                  ? controller.setCloseToTray
                  : null,
            ),
          ),
        ),
      if (controller.supportsMacosServiceMaintenance)
        setting([
          'macos_service_title',
        ], MacosServiceSection(controller: controller)),
      if (controller.supportsLinuxServiceMaintenance)
        setting([
          'linux_service_title',
        ], LinuxServiceSection(controller: controller)),
      if (android)
        link(
          LinkRow(
            icon: LucideIcons.panelTop,
            title: strings.get('add_quick_settings_tile'),
            onTap: controller.requestAddQuickSettingsTile,
          ),
        ),
    ];
    final updates = <(String, Widget)>[
      setting(
        ['check_updates', 'check_now', 'update_startup_description'],
        ContentSection(
          padding: RowInsets.tile.copyWith(bottom: 12),
          children: <Widget>[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const RowLeadingIcon(LucideIcons.bell),
              title: Text(strings.get('check_updates')),

              value: controller.updateChecksEnabled,
              onChanged: (value) =>
                  _savePreference(controller.setUpdateChecks(value)),
            ),
            const SizedBox(height: 6),
            UpdatePanel(controller: controller),
          ],
        ),
      ),
    ];
    final options = {
      SettingsCategory.protection: protection,
      SettingsCategory.appearance: appearance,
      SettingsCategory.application: application,
      SettingsCategory.updates: updates,
    };
    final notices = <Widget>[
      BannerSlot(
        child: controller.lastError == null
            ? null
            : WarningBanner(
                title: strings.get('error_generic'),
                message: controller.lastError!,
                danger: true,
                onDismiss: controller.clearError,
              ),
      ),
      BannerSlot(
        child: controller.lastNotice == null
            ? null
            : WarningBanner(
                title: strings.get('notice'),
                message: controller.lastNotice!,
                onDismiss: controller.clearNotice,
              ),
      ),
      BannerSlot(child: _networkSettingsProblem(controller)),
    ];
    if (widget.category case final category?) {
      return SubPage(
        title: strings.get(category.label),
        backLabel: strings.get('back'),
        contentWidth: 880,
        child: RowTileTheme(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...notices,
              ContentList(
                children: [for (final (_, row) in options[category]!) row],
              ),
              if (category == SettingsCategory.application) ...[
                const SizedBox(height: VoidlineSpace.l),
                ClearDataPanel(controller: controller),
              ],
            ],
          ),
        ),
      );
    }

    // Search uses the same platform-filtered labels as the detail pages.
    // Only navigation rows are mounted here, so no service reads or changes
    // are initiated while the user is browsing categories.
    (String, Widget) category(SettingsCategory target) {
      final title = strings.get(target.label);
      final labels = [
        for (final (label, _) in options[target]!) label,
        if (target == SettingsCategory.application)
          strings.get('clear_all_data'),
      ].join(' ');
      return (
        '$title $labels',
        LinkRow(
          key: ValueKey('settings-category-${target.name}'),
          icon: target.icon,
          title: title,
          onTap: () {
            _searchFocus.unfocus();
            _open(
              context,
              SettingsScreen(controller: controller, category: target),
            );
          },
        ),
      );
    }

    final networkGroups = groups([
      (
        strings.get('profiles'),
        [
          link(
            LinkRow(
              key: const ValueKey('settings-accounts'),
              icon: LucideIcons.users,
              title: strings.get('profiles_manage_accounts'),
              subtitle: strings.accountName(controller.activeProfile),
              onTap: () => _open(context, AccountsPage(controller: controller)),
            ),
          ),
          link(
            LinkRow(
              key: const ValueKey('settings-scenes'),
              icon: LucideIcons.layers3,
              title: strings.get('scenario_scenes'),
              onTap: () {
                controller.setProfilesTab(ProfilesTab.scenes);
                _open(
                  context,
                  ProfilesScreen(controller: controller, embedded: true),
                );
              },
            ),
          ),
          if (controller.endpointSubscriptions.supported)
            link(
              LinkRow(
                key: const ValueKey('settings-subscriptions'),
                icon: LucideIcons.listChecks,
                title: strings.get('sub_tab_label'),
                onTap: () {
                  controller.setProfilesTab(ProfilesTab.subscriptions);
                  _open(
                    context,
                    ProfilesScreen(controller: controller, embedded: true),
                  );
                },
              ),
            ),
        ],
      ),
      (
        strings.get('proxy_routing_group'),
        [
          category(SettingsCategory.protection),
          link(
            LinkRow(
              icon: LucideIcons.slidersHorizontal,
              title: strings.get('advanced'),
              onTap: () => _open(
                context,
                AdvancedSettingsScreen(controller: controller),
              ),
            ),
          ),
          if (desktop && controller.supportsTunnelHosting)
            link(
              LinkRow(
                icon: LucideIcons.cloud,
                title: 'Cloudflare Tunnel',
                subtitle: controller.activeTunnelHosts == 0
                    ? strings.get('tunnelIntro')
                    : '${strings.get('tunnelRunning')} · ${controller.activeTunnelHosts}',
                onTap: () =>
                    _open(context, TunnelHostsScreen(controller: controller)),
              ),
            ),
          link(
            LinkRow(
              key: const ValueKey('settings-proxy'),
              icon: LucideIcons.network,
              title: strings.get('proxy'),
              onTap: () => _open(
                context,
                ProxyScreen(controller: controller, showBack: true),
              ),
            ),
          ),
          link(
            LinkRow(
              icon: LucideIcons.route,
              title: strings.get('geo_direct'),
              subtitle: _bypassSummary(controller),
              onTap: () => _open(
                context,
                GeoDirectSettingsScreen(controller: controller),
              ),
            ),
          ),
          if (android || controller.supportsDesktopPerApp)
            link(
              LinkRow(
                icon: LucideIcons.layers3,
                title: strings.get('per_app_proxy'),
                subtitle: !android
                    ? strings.get('desktop_per_app_selection')
                    : switch (controller.perAppProxy.mode) {
                        PerAppMode.off => strings.get('per_app_proxy_off'),
                        PerAppMode.include =>
                          strings
                              .get('per_app_proxy_on')
                              .replaceAll(
                                '{count}',
                                '${controller.perAppProxy.packageNames.length}',
                              ),
                        PerAppMode.exclude =>
                          strings
                              .get('per_app_bypass_on')
                              .replaceAll(
                                '{count}',
                                '${controller.perAppProxy.bypassPackageNames.length}',
                              ),
                      },
                onTap: () =>
                    _open(context, PerAppProxyScreen(controller: controller)),
              ),
            ),
        ],
      ),
    ]);
    final appGroups = groups([
      (
        strings.get('tools_group'),
        [
          if (controller.engineCapabilities?.networkQuality ?? false)
            link(
              LinkRow(
                icon: LucideIcons.gauge,
                title: strings.get('network_quality'),
                onTap: () => _open(
                  context,
                  NetworkQualityScreen(controller: controller),
                ),
              ),
            ),
          link(
            LinkRow(
              icon: LucideIcons.activity,
              title: strings.get('diagnostics'),
              onTap: () =>
                  _open(context, DiagnosticsScreen(controller: controller)),
            ),
          ),
        ],
      ),
      (
        strings.get('application_group'),
        [
          category(SettingsCategory.application),
          category(SettingsCategory.appearance),
          category(SettingsCategory.updates),
          setting(
            ['terms_title', for (final (key, _) in kCloudflareLegalLinks) key],
            LinkRow(
              key: const ValueKey('settings-cloudflare-terms'),
              icon: LucideIcons.fileText,
              title: strings.get('terms_title'),
              onTap: () =>
                  _open(context, CloudflareTermsScreen(controller: controller)),
            ),
          ),
          link(
            LinkRow(
              key: const ValueKey('settings-about'),
              icon: LucideIcons.info,
              title: MaterialLocalizations.of(
                context,
              ).aboutListTileTitle('Voidline'),
              onTap: () => _open(context, AboutScreen(controller: controller)),
            ),
          ),
        ],
      ),
    ]);
    return PageShortcut(
      activator: primaryDesktopShortcut(LogicalKeyboardKey.keyF),
      onInvoke: _find,
      child: PageFrame(
        title: strings.get('settings'),
        titleWidget: widget.onBack == null
            ? null
            : Row(
                children: [
                  IconButton(
                    key: const ValueKey('section-home'),
                    tooltip: strings.get('home'),
                    onPressed: widget.onBack,
                    icon: const Icon(LucideIcons.arrowLeftDir),
                  ),
                  const SizedBox(width: VoidlineSpace.xs),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        strings.get('settings'),
                        style: Theme.of(context).textTheme.headlineLarge,
                      ),
                    ),
                  ),
                ],
              ),
        contentWidth: desktop ? 1280 : 880,
        actions: [
          SizedBox(
            width: 400,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  if (_search.text.isNotEmpty) {
                    _clear();
                  } else {
                    _searchFocus.unfocus();
                  }
                },
              },
              child: tvTextField(
                key: const ValueKey('settings-search'),
                controller: _search,
                focusNode: _searchFocus,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: strings.get('settings_search'),
                  prefixIcon: const Icon(LucideIcons.search, size: 20),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          key: const ValueKey('settings-search-clear'),
                          tooltip: strings.get('settings_clear_search'),
                          icon: const Icon(LucideIcons.x, size: 18),
                          onPressed: _clear,
                        ),
                  filled: true,
                  fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
                  border: OutlineInputBorder(
                    borderSide: BorderSide.none,
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
              ),
            ),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            ...notices,
            if (found)
              RowTileTheme(
                key: const ValueKey('settings-groups'),
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: PanelStack(children: networkGroups)),
                          const SizedBox(width: VoidlineSpace.l),
                          Expanded(child: PanelStack(children: appGroups)),
                        ],
                      )
                    : PanelStack(children: [...networkGroups, ...appGroups]),
              ),
            if (!found)
              Semantics(
                liveRegion: true,
                child: Panel(
                  child: ContentHeading(
                    icon: LucideIcons.search,
                    title: strings.get('settings_no_results'),
                    trailing: TextButton(
                      onPressed: _clear,
                      child: Text(strings.get('settings_clear_search')),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

void _open(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

String _bypassSummary(AppController controller) {
  final profile = controller.activeProfile;
  return controller.strings
      .get('bypass_summary')
      .replaceAll('{countries}', '${profile.geoDirectCountries.length}')
      .replaceAll(
        '{targets}',
        '${profile.routing.rules.length + profile.bypassCidrs.length + profile.bypassDomains.length}',
      );
}

/// Settings has no apply bar of its own, so only a network-settings problem
/// that still needs attention is surfaced here. Success results stay with the
/// page that made the change.
Widget? _networkSettingsProblem(AppController controller) {
  final settings = controller.networkSettings;
  final status = settings.state?.status;
  final failed =
      settings.saveError != null || status == NetworkSettingsApplyStatus.failed;
  final message = controller.networkSettingsMessage;
  if (message == null ||
      !(failed ||
          settings.unconfirmed ||
          status == NetworkSettingsApplyStatus.unknown)) {
    return null;
  }
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: <Widget>[
      Semantics(
        liveRegion: true,
        child: WarningBanner(title: null, message: message, danger: failed),
      ),
      if (settings.canRefresh) ...<Widget>[
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: OutlinedButton(
            onPressed: settings.refreshing
                ? null
                : () => settings.refresh(requireRuntime: true),
            child: Text(controller.strings.get('settings_refresh')),
          ),
        ),
      ] else if (controller.networkSettingsCanReconnect) ...<Widget>[
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: OutlinedButton(
            onPressed: controller.retry,
            child: Text(controller.strings.get('settings_reconnect')),
          ),
        ),
      ],
    ],
  );
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.icon,
    required this.title,
    required this.control,
  });

  final IconData icon;
  final String title;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    // The same icon tile, gap and title style as the neighbouring list rows.
    Widget label() => Row(
      children: <Widget>[
        RowLeadingIcon(icon),
        const SizedBox(width: 12),
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520 || textScale > 1.3) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[label(), const SizedBox(height: 10), control],
          );
        }
        return Row(
          children: <Widget>[
            Expanded(child: label()),
            const SizedBox(width: 12),
            SizedBox(
              width: constraints.maxWidth < 680
                  ? constraints.maxWidth * 0.48
                  : 320,
              child: control,
            ),
          ],
        );
      },
    );
  }
}

/// Enum picker drawn as a bordered control rather than Material's underlined
/// dropdown, so it matches the text fields elsewhere in the app.
class _Picker<T> extends StatelessWidget {
  const _Picker({
    required this.semanticLabel,
    required this.value,
    required this.values,
    required this.labelOf,
    required this.onChanged,
  });

  final String semanticLabel;
  final T value;
  final List<T> values;
  final String Function(T value) labelOf;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => VoidlineDropdown<T>(
    value: value,
    semanticLabel: semanticLabel,
    entries: <VoidlineDropdownEntry<T>>[
      for (final item in values) VoidlineDropdownEntry<T>(item, labelOf(item)),
    ],
    onChanged: onChanged,
  );
}
