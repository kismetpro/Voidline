import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/connection_presentation.dart';
import '../models/app_models.dart';
import '../models/network_settings.dart';
import '../state/app_controller.dart';
import '../ui/components.dart';
import '../ui/voidline_theme.dart';
import '../widgets/controller_selector.dart';
import '../widgets/desktop_shortcuts.dart';
import '../widgets/external_link.dart';
import '../widgets/home/home_details.dart';
import '../widgets/linux_service_section.dart';
import '../widgets/macos_service_section.dart';
import '../widgets/tv_text_input.dart';
import '../widgets/usque_dialog.dart';
import 'about_screen.dart';
import 'advanced_settings_screen.dart';
import 'diagnostics_screen.dart';
import 'geo_direct_settings_screen.dart';
import 'network_quality_screen.dart';
import 'per_app_proxy_screen.dart';
import 'profiles_screen.dart';
import 'proxy_screen.dart';
import 'tunnel_hosts_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({required this.controller, super.key});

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
    _search.selection = TextSelection(baseOffset: 0, extentOffset: _search.text.length);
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

    Widget group(String title, List<(String, Widget)> items) {
      final visible = <int>{};
      for (final (index, item) in items.indexed) {
        final text = '$title ${item.$1}'.toLowerCase();
        if (words.every(text.contains)) visible.add(index);
      }
      final gap = found;
      if (visible.isNotEmpty) found = true;
      return Visibility(
        visible: visible.isNotEmpty,
        maintainState: true,
        child: Padding(
          padding: EdgeInsets.only(top: gap ? VoidlineSpace.l : 0),
          child: ContentGroup(
            title: title,
            visibleRows: visible,
            children: [for (final item in items) item.$2],
          ),
        ),
      );
    }

    final groups = <Widget>[
                group(strings.get('profiles'),
                  [
                    link(LinkRow(
                      key: const ValueKey('settings-scenes'),
                      icon: LucideIcons.layers3,
                      title: strings.get('scenario_scenes'),
                      subtitle: strings.get('profiles_subtitle'),
                      onTap: () {
                        controller.setProfilesTab(ProfilesTab.scenes);
                        _open(
                          context,
                          ProfilesScreen(
                            controller: controller,
                            embedded: true,
                          ),
                        );
                      },
                    )),
                    if (controller.endpointSubscriptions.supported)
                      link(LinkRow(
                        key: const ValueKey('settings-subscriptions'),
                        icon: LucideIcons.listChecks,
                        title: strings.get('sub_tab_label'),
                        onTap: () {
                          controller.setProfilesTab(ProfilesTab.subscriptions);
                          _open(
                            context,
                            ProfilesScreen(
                              controller: controller,
                              embedded: true,
                            ),
                          );
                        },
                      )),
                    link(LinkRow(
                      key: const ValueKey('settings-accounts'),
                      icon: LucideIcons.users,
                      title: strings.get('profiles_manage_accounts'),
                      subtitle: strings.accountName(controller.activeProfile),
                      onTap: () =>
                          _open(context, AccountsPage(controller: controller)),
                    )),
                  ],
                ),
                group(strings.get('connection_protection_group'),
                  [
                    setting(['auto_connect'], ContentSection(
                      padding: RowInsets.tile,
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        secondary: const RowLeadingIcon(LucideIcons.zap),
                        title: Text(strings.get('auto_connect')),
                        value: controller.activeProfile.autoConnect,
                        onChanged: (value) => controller.updateNetwork(
                          controller.activeProfile.copyWith(autoConnect: value),
                          changedFields: const ['auto_connect'],
                        ),
                      ),
                    )),
                    setting(['kill_switch', android ? 'kill_switch_help_android' : 'kill_switch_help'], ContentSection(
                      padding: RowInsets.tile,
                      child: SwitchListTile(
                        key: const ValueKey('settings-kill-switch-row'),
                        contentPadding: EdgeInsets.zero,
                        secondary: const RowLeadingIcon(
                          LucideIcons.shieldCheck,
                        ),
                        title: Text(strings.get('kill_switch')),
                        subtitle: Text(
                          strings.get(
                            android
                                ? 'kill_switch_help_android'
                                : defaultTargetPlatform ==
                                          TargetPlatform.macOS &&
                                      !controller.tunnelOutputSupported
                                ? 'macos_kill_switch_unavailable'
                                : 'kill_switch_help',
                          ),
                        ),
                        value: controller.activeProfile.killSwitch,
                        onChanged:
                            _savingKillSwitch ||
                                controller.networkShortcutsLocked
                            ? null
                            : _setKillSwitch,
                      ),
                    )),
                    if (android)
                      link(LinkRow(
                        icon: LucideIcons.shield,
                        title: strings.get('always_on_vpn'),
                        subtitle: strings.get('always_on_vpn_help'),
                        onTap: controller.openAlwaysOnVpnSettings,
                      )),
                    if (controller.supportsMacosServiceMaintenance)
                      setting(['macos_service_title'], MacosServiceSection(controller: controller)),
                    if (controller.supportsLinuxServiceMaintenance)
                      setting(['linux_service_title'], LinuxServiceSection(controller: controller)),
                    link(LinkRow(
                      icon: LucideIcons.slidersHorizontal,
                      title: strings.get('advanced'),
                      subtitle: strings.get('advanced_subtitle'),
                      onTap: () => _open(
                        context,
                        AdvancedSettingsScreen(controller: controller),
                      ),
                    )),
                  ],
                ),
                group(strings.get('proxy_routing_group'),
                  [
                    if (desktop && controller.supportsTunnelHosting)
                      link(LinkRow(
                        icon: LucideIcons.cloud,
                        title: 'Cloudflare Tunnel',
                        subtitle: controller.activeTunnelHosts == 0
                            ? strings.get('tunnelIntro')
                            : '${strings.get('tunnelRunning')} · ${controller.activeTunnelHosts}',
                        onTap: () => _open(
                          context,
                          TunnelHostsScreen(controller: controller),
                        ),
                      )),
                    link(LinkRow(
                      key: const ValueKey('settings-proxy'),
                      icon: LucideIcons.network,
                      title: strings.get('proxy'),
                      subtitle: strings.get('proxy_subtitle'),
                      onTap: () => _open(
                        context,
                        ProxyScreen(controller: controller, showBack: true),
                      ),
                    )),
                    link(LinkRow(
                      icon: LucideIcons.route,
                      title: strings.get('geo_direct'),
                      subtitle: _bypassSummary(controller),
                      onTap: () => _open(
                        context,
                        GeoDirectSettingsScreen(controller: controller),
                      ),
                    )),
                    if (android || controller.supportsDesktopPerApp)
                      link(LinkRow(
                        icon: LucideIcons.layers3,
                        title: strings.get('per_app_proxy'),
                        subtitle: !android
                            ? strings.get('desktop_per_app_selection')
                            : switch (controller.perAppProxy.mode) {
                                PerAppMode.off => strings.get(
                                  'per_app_proxy_off',
                                ),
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
                        onTap: () => _open(
                          context,
                          PerAppProxyScreen(controller: controller),
                        ),
                      )),
                  ],
                ),
                group(strings.get('tools_group'),
                  [
                    if (controller.engineCapabilities?.networkQuality ?? false)
                      link(LinkRow(
                        icon: LucideIcons.gauge,
                        title: strings.get('network_quality'),
                        subtitle: strings.get('nq_subtitle'),
                        onTap: () => _open(
                          context,
                          NetworkQualityScreen(controller: controller),
                        ),
                      )),
                    link(LinkRow(
                      icon: LucideIcons.activity,
                      title: strings.get('diagnostics'),
                      subtitle: strings.get('diagnostics_subtitle'),
                      onTap: () => _open(
                        context,
                        DiagnosticsScreen(controller: controller),
                      ),
                    )),
                  ],
                ),
                group(strings.get('application_group'),
                  [
                    setting(['theme', 'theme_system', 'theme_light', 'theme_dark'], ContentSection(
                      padding: RowInsets.row,
                      child: _SettingRow(
                        icon: LucideIcons.sunMoon,
                        title: strings.get('theme'),
                        control: _Picker<ThemePreference>(
                          semanticLabel: strings.get('theme'),
                          value: controller.themePreference,
                          values: ThemePreference.values,
                          onChanged: (value) =>
                              _savePreference(controller.setTheme(value)),
                          labelOf: (value) => strings.get(switch (value) {
                            ThemePreference.system => 'theme_system',
                            ThemePreference.light => 'theme_light',
                            ThemePreference.dark => 'theme_dark',
                          }),
                        ),
                      ),
                    )),
                    setting(['dynamic_color', 'dynamic_color_help'], ContentSection(
                      padding: RowInsets.tile,
                      child: SwitchListTile(
                        key: const ValueKey('settings-dynamic-color-row'),
                        contentPadding: EdgeInsets.zero,
                        secondary: const RowLeadingIcon(LucideIcons.palette),
                        title: Text(strings.get('dynamic_color')),
                        subtitle: Text(strings.get('dynamic_color_help')),
                        value: controller.dynamicColorEnabled,
                        onChanged: controller.setDynamicColorEnabled,
                      ),
                    )),
                    setting(['language'], ContentSection(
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
                          labelOf: (value) =>
                              strings.get(value.languageLabelKey),
                        ),
                      ),
                    )),
                    setting(['start_on_boot'], ContentSection(
                      padding: RowInsets.tile,
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        secondary: const RowLeadingIcon(LucideIcons.power),
                        title: Text(strings.get('start_on_boot')),
                        subtitle: android
                            ? Text(strings.get('start_on_boot_android'))
                            : null,
                        value: controller.startOnBoot,
                        onChanged: controller.setStartOnBoot,
                      ),
                    )),
                    if (android)
                      setting(['hide_from_recents', 'hide_from_recents_help'], ContentSection(
                        padding: RowInsets.tile,
                        children: [
                          SwitchListTile(
                            key: const ValueKey('settings-hide-recents'),
                            contentPadding: EdgeInsets.zero,
                            secondary: const RowLeadingIcon(
                              LucideIcons.layers3,
                            ),
                            title: Text(strings.get('hide_from_recents')),
                            subtitle: Text(
                              controller.recentsSettingsError
                                  ? strings.get('hide_recents_failed')
                                  : !controller.hideFromRecentsKnown
                                  ? strings.get('hide_recents_loading')
                                  : strings.get('hide_from_recents_help'),
                            ),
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
                      )),
                    if (desktop)
                      setting(['close_to_tray'], ContentSection(
                        padding: RowInsets.tile,
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          secondary: const RowLeadingIcon(
                            LucideIcons.panelTopClose,
                          ),
                          title: Text(strings.get('close_to_tray')),
                          subtitle: controller.trayAvailable
                              ? null
                              : Text(strings.get('linux_tray_unavailable')),
                          value: controller.closeToTray,
                          onChanged: controller.trayAvailable
                              ? controller.setCloseToTray
                              : null,
                        ),
                      )),
                    if (android)
                      link(LinkRow(
                        icon: LucideIcons.panelTop,
                        title: strings.get('add_quick_settings_tile'),
                        subtitle: strings.get('add_quick_settings_tile_help'),
                        onTap: controller.requestAddQuickSettingsTile,
                      )),
                    setting(['check_updates', 'check_now', 'update_startup_description'], ContentSection(
                      padding: RowInsets.tile.copyWith(bottom: 12),
                      children: <Widget>[
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          secondary: const RowLeadingIcon(LucideIcons.bell),
                          title: Text(strings.get('check_updates')),
                          subtitle: Text(
                            strings.get('update_startup_description'),
                          ),
                          value: controller.updateChecksEnabled,
                          onChanged: (value) => _savePreference(
                            controller.setUpdateChecks(value),
                          ),
                        ),
                        const SizedBox(height: 6),
                        _UpdateActions(controller: controller),
                      ],
                    )),
                    link(LinkRow(
                      key: const ValueKey('settings-about'),
                      icon: LucideIcons.info,
                      title: MaterialLocalizations.of(
                        context,
                      ).aboutListTileTitle('Voidline'),
                      onTap: () =>
                          _open(context, AboutScreen(controller: controller)),
                    )),
                  ],
                ),
    ];
    return PageShortcut(
      activator: primaryDesktopShortcut(LogicalKeyboardKey.keyF),
      onInvoke: _find,
      child: PageFrame(
      title: strings.get('settings'),
      contentWidth: 880,
      actions: [
        SizedBox(
          width: 360,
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
                suffixIcon: _search.text.isEmpty ? null : IconButton(
                  key: const ValueKey('settings-search-clear'),
                  tooltip: strings.get('settings_clear_search'),
                  icon: const Icon(LucideIcons.x, size: 18),
                  onPressed: _clear,
                ),
                fillColor: Theme.of(context).colorScheme.sheet,
              ),
            ),
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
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
          if (query.isEmpty) ...[
            _SettingsHero(controller: controller),
            const SizedBox(height: VoidlineSpace.l),
          ],
          RowTileTheme(
            key: const ValueKey('settings-groups'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: groups,
            ),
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

class _UpdateActions extends StatelessWidget {
  const _UpdateActions({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final strings = controller.strings;
    final UpdateCheckResult? update = controller.updateResult;
    final UpdatePackage? package = update?.package;
    final bool offerRelease =
        update != null &&
        update.available &&
        (update.releaseUrl?.isNotEmpty ?? false);
    final bool canDownload =
        update?.available == true &&
        package != null &&
        (controller.updatePhase == UpdateOperationPhase.available ||
            controller.updatePhase == UpdateOperationPhase.failed);
    final bool canInstall =
        controller.updatePhase == UpdateOperationPhase.ready &&
        controller.downloadedUpdatePath != null;
    final String? statusKey = switch (controller.updatePhase) {
      UpdateOperationPhase.downloading => 'update_downloading',
      UpdateOperationPhase.verifying => 'update_verifying',
      UpdateOperationPhase.ready => 'update_ready',
      UpdateOperationPhase.installing => 'update_installing',
      _ => null,
    };
    final bool showProgress =
        controller.updatePhase == UpdateOperationPhase.downloading ||
        controller.updatePhase == UpdateOperationPhase.verifying;
    final Widget actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.end,
      children: <Widget>[
        OutlinedButton.icon(
          onPressed: controller.busy || controller.updateOperationActive
              ? null
              : () async {
                  await controller.checkForUpdates();
                  await WidgetsBinding.instance.endOfFrame;
                  if (context.mounted &&
                      controller.section == AppSection.settings &&
                      ModalRoute.isCurrentOf(context) == true) {
                    context.findRenderObject()?.showOnScreen();
                  }
                },
          icon: const Icon(LucideIcons.refreshCw),
          label: Text(strings.get('check_now')),
        ),
        if (canDownload)
          FilledButton.icon(
            onPressed: controller.downloadUpdate,
            icon: const Icon(LucideIcons.download),
            label: Text(
              controller.updatePhase == UpdateOperationPhase.failed
                  ? strings.get('retry')
                  : strings.get('download'),
            ),
          ),
        if (controller.updatePhase == UpdateOperationPhase.downloading)
          OutlinedButton.icon(
            onPressed: controller.cancelUpdateDownload,
            icon: const Icon(LucideIcons.x),
            label: Text(strings.get('cancel')),
          ),
        if (canInstall)
          FilledButton.icon(
            onPressed: () => _confirmInstall(context),
            icon: const Icon(LucideIcons.rotateCw),
            label: Text(
              package?.platform == 'android'
                  ? strings.get('update_install_android')
                  : strings.get('update_restart_install'),
            ),
          ),
        if (offerRelease)
          FilledButton.tonalIcon(
            onPressed: () =>
                openExternalLink(context, strings, update.releaseUrl!),
            icon: const Icon(LucideIcons.externalLink),
            label: Text(strings.get('open_release')),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (update?.available == true) ...<Widget>[
          Row(
            children: <Widget>[
              Icon(
                LucideIcons.packageCheck,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  <String>[
                    'v${(update?.version ?? '').replaceFirst(RegExp(r'^v'), '')}',
                    if (package != null) package.variant,
                    if (package != null) _formatUpdateBytes(package.size),
                  ].join('  •  '),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
          if (package == null) ...<Widget>[
            const SizedBox(height: 10),
            WarningBanner(
              title: strings.get('updates'),
              message: strings.get('update_package_unavailable'),
            ),
          ],
          const SizedBox(height: 12),
        ],
        if (statusKey != null) ...<Widget>[
          Text(
            strings.get(statusKey),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (showProgress) ...<Widget>[
          Semantics(
            label: strings.get(statusKey ?? 'update_downloading'),
            value: controller.updateProgress == null
                ? null
                : '${(controller.updateProgress! * 100).round()}%',
            child: LinearProgressIndicator(
              value: controller.updatePhase == UpdateOperationPhase.downloading
                  ? controller.updateProgress
                  : null,
            ),
          ),
          if (controller.updatePhase ==
              UpdateOperationPhase.downloading) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '${_formatUpdateBytes(controller.updateDownloadedBytes)} / '
              '${_formatUpdateBytes(controller.updateTotalBytes)}',
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 12),
        ],
        if (controller.updateError case final message?) ...<Widget>[
          WarningBanner(
            title: strings.get('error_generic'),
            message: message,
            danger: true,
          ),
          const SizedBox(height: 12),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            // The installed version sits in the switch's text column, so the
            // update actions always read against what is running now.
            final version = Padding(
              padding: const EdgeInsetsDirectional.only(
                start: RowInsets.textIndent,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    strings.get('app_version'),
                    key: const ValueKey('settings-app-version'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontFeatures: VoidlineTheme.tabularFigures,
                    ),
                  ),
                  if (controller.showCurrentVersion ||
                      controller.updatePhase == UpdateOperationPhase.checking)
                    Semantics(
                      liveRegion: true,
                      child: InlineStatus(
                        label: strings.get(
                          controller.showCurrentVersion
                              ? 'already_latest'
                              : 'update_checking',
                        ),
                        tone: controller.showCurrentVersion
                            ? StatusTone.success
                            : StatusTone.neutral,
                        icon: controller.showCurrentVersion
                            ? LucideIcons.circleCheck
                            : LucideIcons.refreshCw,
                      ),
                    ),
                ],
              ),
            );
            if (constraints.maxWidth < 280 ||
                MediaQuery.textScalerOf(context).scale(14) > 21) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[version, const SizedBox(height: 8), actions],
              );
            }
            return Row(
              children: <Widget>[
                Expanded(child: version),
                const SizedBox(width: 16),
                Expanded(child: actions),
              ],
            );
          },
        ),
      ],
    );
  }

  Future<void> _confirmInstall(BuildContext context) async {
    final strings = controller.strings;
    final package = controller.updateResult?.package;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => UsqueDialog(
        icon: LucideIcons.refreshCw,
        title: strings.get('update_confirm_title'),
        width: 430,
        content: Text(strings.get('update_confirm_body')),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.get('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              package?.platform == 'android'
                  ? strings.get('update_install_android')
                  : strings.get('update_restart_install'),
            ),
          ),
        ],
      ),
    );
    if (confirmed ?? false) await controller.installDownloadedUpdate();
  }
}

String _formatUpdateBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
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

class _SettingsHeroView {
  const _SettingsHeroView({
    required this.catalogId,
    required this.phase,
    required this.transport,
    required this.accountName,
    required this.killKey,
  });
  final String catalogId;
  final ConnectionPhase phase;
  final String? transport;
  final String accountName;
  final String killKey;

  @override
  bool operator ==(Object other) =>
      other is _SettingsHeroView &&
      other.catalogId == catalogId &&
      other.phase == phase &&
      other.transport == transport &&
      other.accountName == accountName &&
      other.killKey == killKey;

  @override
  int get hashCode =>
      Object.hash(catalogId, phase, transport, accountName, killKey);
}

/// A tonal summary of the current account and protection state at the top of
/// Settings, using a Material 3 Expressive hero card.
class _SettingsHero extends StatelessWidget {
  const _SettingsHero({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) => ControllerSelector<_SettingsHeroView>(
    controller: controller,
    active: (app) => app.section == AppSection.settings,
    selector: (app) => _SettingsHeroView(
      catalogId: app.strings.catalogId,
      phase: app.snapshot.phase,
      transport: app.snapshot.isConnected ? app.snapshot.transport : null,
      accountName: app.strings.accountName(app.activeProfile),
      killKey: killSwitchStatusKey(
        profile: app.activeProfile,
        snapshot: app.snapshot,
      ),
    ),
    builder: (context, view) {
      final strings = controller.strings;
      final connection = ConnectionPresentation.of(view.phase);
      final (killIcon, killTone) = killSwitchPresentation(view.killKey);
      final subtitle = <String>[
        strings.get(connection.labelKey),
        if (view.transport?.isNotEmpty ?? false) view.transport!,
      ].join(' · ');
      return ExpressiveHeroCard(
        icon: view.phase == ConnectionPhase.error
            ? LucideIcons.shieldAlert
            : LucideIcons.circleUserRound,
        title: view.accountName,
        subtitle: subtitle,
        onTap: controller.openAccounts,
        trailing: Icon(
          LucideIcons.chevronRightDir,
          size: 20,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        chips: <Widget>[
          MetaChip(
            label: "${strings.get('kill_switch')} · ${strings.get(view.killKey)}",
            icon: killIcon,
            tone: killTone,
          ),
        ],
      );
    },
  );
}
