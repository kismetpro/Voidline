import 'dart:async';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_expressive/components.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_strings.dart';
import '../core/chain_strings.dart';
import '../core/proton_strings.dart';
import '../core/user_facing_errors.dart';
import '../models/app_models.dart';
import '../state/app_controller.dart';
import '../ui/components.dart';
import '../ui/voidline_theme.dart';
import '../widgets/chain_source_icon.dart';
import '../widgets/chain_source_picker.dart';
import '../widgets/controller_selector.dart';
import '../widgets/country_flag.dart';

/// The quick-switch Chain proxy page.
///
/// Only the three frequent actions live here: turning the chain on or off,
/// choosing an exit source, and choosing a server. Selecting a server or
/// flipping the switch saves immediately; deeper configuration management
/// stays in Settings and opens the full editor through [onManage].
class ChainProxyTabScreen extends StatefulWidget {
  const ChainProxyTabScreen({
    required this.controller,
    this.onManage,
    super.key,
  });

  final AppController controller;
  final ValueChanged<ChainSource>? onManage;

  @override
  State<ChainProxyTabScreen> createState() => _ChainProxyTabScreenState();
}

typedef _TabView = ({
  String catalogId,
  UsqueProfile profile,
  ChainSource storedSource,
  bool chainEnabled,
  ChainExitSettings? chainExit,
  VpnGateSettings vpnGate,
  ConnectionPhase phase,
  bool connected,
  bool transitional,
  String chainStage,
  String gateStage,
  String? chainFailure,
  String? gateFailure,
  EngineCapabilities? capabilities,
});

class _ChainProxyTabScreenState extends State<ChainProxyTabScreen> {
  late ChainSource _source;
  List<ChainProfileSummary> _library = const <ChainProfileSummary>[];
  VpnGateDirectory? _gate;
  bool _loadingLibrary = false;
  bool _loadingGate = false;
  bool _gateAttempted = false;
  bool _saving = false;
  bool _preparing = false;
  bool _libraryLoaded = false;
  int _libraryRevision = -1;
  String? _libraryError;
  String? _gateError;
  String? _error;
  String? _accountId;

  AppController get _app => widget.controller;
  bool get _busy => _saving || _preparing;

  @override
  void initState() {
    super.initState();
    _accountId = _app.activeProfile.id;
    _source = _app.activeProfile.chainSource;
    _app.addListener(_controllerChanged);
    _maybeLoadLibrary();
    _maybeLoadGate();
  }

  @override
  void dispose() {
    _app.removeListener(_controllerChanged);
    super.dispose();
  }

  void _controllerChanged() {
    if (!mounted) return;
    final profile = _app.activeProfile;
    if (profile.id != _accountId) {
      _accountId = profile.id;
      _source = profile.chainSource;
      _library = const <ChainProfileSummary>[];
      _libraryLoaded = false;
      _libraryRevision = -1;
      _libraryError = null;
      _gate = null;
      _gateError = null;
      _gateAttempted = false;
      _error = null;
      setState(() {});
      _maybeLoadLibrary();
      _maybeLoadGate();
      return;
    }
    if (_app.chainLibraryRevision != _libraryRevision) {
      _libraryRevision = -1;
      _libraryLoaded = false;
      _maybeLoadLibrary();
    }
    if (!_libraryLoaded &&
        !_loadingLibrary &&
        (_app.engineCapabilities?.chainProfileImport ?? false)) {
      _maybeLoadLibrary();
    }
    if (_source == ChainSource.vpnGate) _maybeLoadGate();
  }

  void _maybeLoadLibrary() {
    if (_loadingLibrary || _libraryLoaded) return;
    if (!(_app.engineCapabilities?.chainProfileImport ?? false)) return;
    unawaited(_loadLibrary());
  }

  Future<void> _loadLibrary() async {
    if (_loadingLibrary) return;
    final app = _app;
    if (!(app.engineCapabilities?.chainProfileImport ?? false)) return;
    final revision = app.chainLibraryRevision;
    setState(() {
      _loadingLibrary = true;
      _libraryRevision = revision;
      _libraryError = null;
    });
    try {
      final result = await app.chainProfile({'action': 'list'});
      if (!mounted) return;
      setState(() {
        _library = result.profiles;
        _libraryLoaded = true;
        _loadingLibrary = false;
        _libraryError = result.error == null
            ? null
            : app.strings.chainError(result.error!);
      });
      if (app.chainLibraryRevision != revision) {
        _libraryLoaded = false;
        _libraryRevision = -1;
        unawaited(_loadLibrary());
      }
    } on Object {
      if (!mounted) return;
      setState(() {
        _loadingLibrary = false;
        _libraryLoaded = true;
        _libraryError = app.strings.chain('secure_storage_failed');
      });
    }
  }

  void _retryLibrary() {
    _libraryLoaded = false;
    _libraryRevision = -1;
    _libraryError = null;
    _maybeLoadLibrary();
  }

  void _maybeLoadGate() {
    if (_source != ChainSource.vpnGate ||
        _loadingGate ||
        _gateAttempted ||
        _gate != null) {
      return;
    }
    unawaited(_loadGate());
  }

  Future<void> _loadGate() async {
    if (_loadingGate) return;
    final app = _app;
    setState(() {
      _loadingGate = true;
      _gateAttempted = true;
      _gateError = null;
    });
    try {
      final result = await app.listVpnGate(limit: 20);
      if (!mounted) return;
      setState(() {
        _gate = result;
        _loadingGate = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingGate = false;
        _gateError = userFacingError(app.strings, error);
      });
    }
  }

  void _retryGate() {
    _gate = null;
    _gateError = null;
    _gateAttempted = false;
    _maybeLoadGate();
  }

  void _selectSource(ChainSource source) {
    if (_busy || source == _source) return;
    setState(() {
      _source = source;
      _error = null;
    });
    _maybeLoadGate();
  }

  bool _storedSelection(UsqueProfile profile) {
    final source = profile.chainSource;
    if (source == ChainSource.vpnGate) {
      return profile.vpnGate.hasSelection &&
          ChainSourcePicker.available(
            _app.engineCapabilities,
            ChainSource.vpnGate,
          );
    }
    final exit = profile.chainExit;
    return exit != null &&
        exit.source == source &&
        (exit.profileId?.isNotEmpty ?? false) &&
        (exit.revision?.isNotEmpty ?? false) &&
        ChainSourcePicker.available(_app.engineCapabilities, source);
  }

  Future<void> _toggle(bool enabled) async {
    final app = _app;
    if (_busy || app.networkShortcutsLocked) return;
    final profile = app.activeProfile;
    if (profile.chainEnabled == enabled) return;
    if (enabled &&
        (_source != profile.chainSource || !_storedSelection(profile))) {
      setState(() => _error = app.strings.chain('select_required'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final source = profile.chainSource;
    final UsqueProfile updated;
    final List<String> fields;
    if (source == ChainSource.vpnGate) {
      updated = profile.copyWith(
        vpnGate: profile.vpnGate.copyWith(enabled: enabled),
        chainExit: profile.chainExit == null
            ? (enabled
                  ? ChainExitSettings(
                      enabled: true,
                      source: ChainSource.vpnGate,
                    )
                  : null)
            : profile.chainExit!.copyWith(enabled: enabled),
      );
      fields = <String>[
        'vpn_gate',
        if (profile.chainExit != null) 'chain_exit',
      ];
    } else {
      final exit = profile.chainExit;
      if (exit == null) {
        setState(() {
          _saving = false;
          _error = app.strings.chain('no_selection');
        });
        return;
      }
      updated = profile.copyWith(
        chainExit: exit.copyWith(enabled: enabled),
        vpnGate: profile.vpnGate.copyWith(enabled: false),
      );
      fields = <String>[
        'chain_exit',
        if (profile.vpnGate.enabled) 'vpn_gate',
      ];
    }
    final saved = await app.saveNetwork(updated, changedFields: fields);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (!saved) {
        _error = app.lastError ?? app.strings.get('changes_failed');
      }
    });
  }

  Future<void> _selectProfile(ChainProfileSummary profile) async {
    final app = _app;
    if (_busy || app.networkShortcutsLocked) return;
    final latest = app.activeProfile;
    final exit = latest.chainExit;
    final same = exit?.source == profile.source && exit?.profileId == profile.id;
    final target = ChainExitSettings(
      enabled: true,
      source: profile.source,
      profileId: profile.id,
      revision: profile.revision,
      endpointOverride: same ? exit?.endpointOverride : null,
      protonServerId: same ? exit?.protonServerId : null,
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    final saved = await app.saveNetwork(
      latest.copyWith(
        chainExit: target,
        vpnGate: latest.vpnGate.copyWith(enabled: false),
      ),
      changedFields: <String>[
        'chain_exit',
        if (latest.vpnGate.enabled) 'vpn_gate',
      ],
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (!saved) {
        _error = app.lastError ?? app.strings.get('changes_failed');
      }
    });
  }

  Future<void> _selectGate(VpnGateServer server) async {
    final app = _app;
    if (_busy || app.networkShortcutsLocked) return;
    final profile = app.activeProfile;
    setState(() {
      _preparing = true;
      _error = null;
    });
    try {
      if (app.engineCapabilities?.vpnGatePoolFavorites ?? false) {
        final prepared = await _prepareGate(server);
        if (!prepared) return;
      }
      if (!mounted) return;
      final latest = app.activeProfile;
      if (latest.id != profile.id) return;
      final saved = await app.saveNetwork(
        latest.copyWith(
          vpnGate: VpnGateSettings(
            enabled: true,
            serverId: server.id,
            configSha256: server.configSha256,
          ),
          chainExit: const ChainExitSettings(
            enabled: true,
            source: ChainSource.vpnGate,
          ),
        ),
        changedFields: const <String>['vpn_gate', 'chain_exit'],
      );
      if (!mounted) return;
      if (!saved) {
        _error = app.lastError ?? app.strings.get('changes_failed');
      }
    } on Object catch (error) {
      if (mounted) {
        _error = userFacingError(app.strings, error);
      }
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<bool> _prepareGate(VpnGateServer server) async {
    final app = _app;
    final operationId = app.newVpnGateOperationId();
    final account = app.activeProfile.id;
    final intent = app.connectionIntent;
    try {
      await app.vpnGateNode(
        VpnGateNodeRequest(
          operationId: operationId,
          action: 'prepare',
          serverId: server.id,
          configSha256: server.configSha256,
        ),
      );
      while (mounted) {
        if (app.activeProfile.id != account || app.connectionIntent != intent) {
          return false;
        }
        final progress = (await app.listVpnGate(
          limit: 1,
          statusOnly: true,
        )).nodeProgress;
        if (!mounted) return false;
        if (progress.operationId != operationId) {
          throw StateError('The node operation was replaced.');
        }
        if (progress.stage == 'complete') return true;
        if (progress.stage == 'cancelled') return false;
        if (progress.stage == 'failed') {
          throw StateError(progress.error ?? 'Node preparation failed.');
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      return false;
    } on Object catch (error) {
      try {
        await app.vpnGateNode(
          VpnGateNodeRequest(
            operationId: operationId,
            action: 'cancel',
            expectedSourceEpoch: '',
          ),
        );
      } on Object {
        // A disconnected service cannot complete a UI cancel.
      }
      if (mounted) {
        setState(() => _error = userFacingError(app.strings, error));
      }
      return false;
    }
  }

  String? _savedProfileName(UsqueProfile profile) {
    final source = profile.chainSource;
    if (source == ChainSource.vpnGate) {
      if (profile.vpnGate.hasSelection) {
        final server =
            _gate?.servers
                .where((item) => item.matches(profile.vpnGate))
                .firstOrNull ??
            (_gate?.savedServer?.matches(profile.vpnGate) == true
                ? _gate?.savedServer
                : null);
        if (server != null) {
          return '${server.countryCode ?? '—'} · ${server.ip}';
        }
        return null;
      }
      return null;
    }
    final id = profile.chainExit?.profileId;
    if (id == null || profile.chainExit?.source != source) return null;
    final match = _library.where((item) => item.id == id).firstOrNull;
    return match?.name;
  }

  String _statusLabel(AppStrings strings, _TabView view) {
    if (!view.chainEnabled) return strings.chain('disabled');
    if (view.phase == ConnectionPhase.error ||
        view.chainFailure != null ||
        view.gateFailure != null) {
      return strings.chain('error');
    }
    if (view.connected &&
        (view.chainStage == 'connected' || view.gateStage == 'connected')) {
      return strings.chain('connected');
    }
    if (view.transitional ||
        view.chainStage == 'connecting' ||
        view.gateStage == 'connecting' ||
        view.gateStage == 'connecting_warp' ||
        view.gateStage == 'connecting_server') {
      return strings.chain('connecting');
    }
    return strings.chain('enabled_idle');
  }

  StatusTone _statusTone(_TabView view) {
    if (!view.chainEnabled) return StatusTone.neutral;
    if (view.phase == ConnectionPhase.error ||
        view.chainFailure != null ||
        view.gateFailure != null) {
      return StatusTone.danger;
    }
    if (view.connected &&
        (view.chainStage == 'connected' || view.gateStage == 'connected')) {
      return StatusTone.success;
    }
    if (view.transitional) return StatusTone.brand;
    return StatusTone.neutral;
  }

  @override
  Widget build(BuildContext context) => ControllerSelector<_TabView>(
    controller: widget.controller,
    active: (app) => app.section == AppSection.proxy,
    selector: (app) {
      final snapshot = app.snapshot;
      final profile = app.activeProfile;
      final phase = snapshot.phase;
      return (
        catalogId: app.strings.catalogId,
        profile: profile,
        storedSource: profile.chainSource,
        chainEnabled: profile.chainEnabled,
        chainExit: profile.chainExit,
        vpnGate: profile.vpnGate,
        phase: phase,
        connected: snapshot.isConnected,
        transitional: snapshot.isTransitional,
        chainStage: snapshot.chainExit.stage,
        gateStage: snapshot.vpnGate.stage,
        chainFailure: snapshot.chainExit.failure,
        gateFailure: snapshot.vpnGate.failure,
        capabilities: app.engineCapabilities,
      );
    },
    builder: (context, view) {
      final app = _app;
      final strings = app.strings;
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final statusLabel = _statusLabel(strings, view);
      final statusTone = _statusTone(view);
      final savedName = _savedProfileName(view.profile);
      final sourceLabel = strings.chainSourceLabel(view.storedSource);
      final title = savedName ?? strings.chain('no_selection');
      final failure = view.chainFailure ?? view.gateFailure;
      final canToggle = !_busy && !app.networkShortcutsLocked;
      final available = ChainSource.values
          .where(
            (source) =>
                source == _source ||
                source == view.storedSource ||
                ChainSourcePicker.available(view.capabilities, source),
          )
          .toList(growable: false);
      final Widget? banner = switch ((_error, failure)) {
        (final error?, _) => WarningBanner(
          key: const ValueKey('chain-tab-error'),
          title: strings.get('error_generic'),
          message: error,
          danger: true,
          onDismiss: () => setState(() => _error = null),
        ),
        (_, final failure?) => WarningBanner(
          key: const ValueKey('chain-tab-failure'),
          title: strings.chain('error'),
          message: strings
              .chain('failure_reason')
              .replaceAll(
                '{reason}',
                strings.chain('failure_$failure'),
              ),
          danger: true,
        ),
        _ => null,
      };
      return PageFrame(
        title: strings.chain('title'),
        subtitle: strings.chain('subtitle'),
        contentWidth: 880,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Panel(
              key: const ValueKey('chain-tab-hero'),
              padding: const EdgeInsets.all(18),
              gradient: _heroGradient(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      ExpressiveIcon(
                        LucideIcons.link,
                        size: ExpressiveIconSize.medium,
                        backgroundColor: Color.lerp(
                          scheme.primaryContainer,
                          scheme.surface,
                          0.16,
                        ),
                        foregroundColor: scheme.onPrimaryContainer,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              title,
                              key: const ValueKey('chain-tab-current'),
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              sourceLabel,
                              key: const ValueKey('chain-tab-status'),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Semantics(
                        label: strings.chain('enable'),
                        child: Switch.adaptive(
                          key: const ValueKey('chain-tab-toggle'),
                          value: view.chainEnabled,
                          onChanged: canToggle ? _toggle : null,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      MetaChip(
                        label: statusLabel,
                        icon: statusTone == StatusTone.danger
                            ? LucideIcons.circleAlert
                            : statusTone == StatusTone.success
                            ? LucideIcons.circleCheck
                            : view.chainEnabled
                            ? LucideIcons.loaderCircle
                            : LucideIcons.circleSlash,
                        tone: statusTone,
                      ),
                    ],
                  ),
                  if (_busy) ...<Widget>[
                    const SizedBox(height: 14),
                    const LinearProgressIndicator(minHeight: 2),
                  ],
                ],
              ),
            ),
            if (banner != null) ...<Widget>[
              const SizedBox(height: 16),
              banner,
            ],
            const SizedBox(height: 24),
            ContentSection(
              title: strings.chain('source'),
              gap: 10,
              children: <Widget>[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final source in available)
                      _SourceChip(
                        key: ValueKey('chain-mode-${source.wire}'),
                        source: source,
                        label: strings.chainSourceLabel(source),
                        selected: source == _source,
                        enabled: !_busy,
                        onSelected: () => _selectSource(source),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 24),
            ContentSection(
              title: _source == ChainSource.vpnGate
                  ? strings.get('gate_servers')
                  : strings.chain('profiles'),
              gap: 10,
              trailing: widget.onManage == null
                  ? null
                  : IconButton(
                      key: const ValueKey('chain-tab-manage'),
                      tooltip: strings.chain('menu'),
                      onPressed: _busy
                          ? null
                          : () => widget.onManage!(_source),
                      icon: const Icon(LucideIcons.slidersHorizontal, size: 20),
                    ),
              children: <Widget>[
                if (_source == ChainSource.vpnGate)
                  ..._gateSection(context, view, strings)
                else
                  ..._librarySection(context, view, strings),
                if (widget.onManage != null &&
                    _source == ChainSource.protonVpn)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FilledButton.tonalIcon(
                      key: const ValueKey('chain-tab-proton-manage'),
                      onPressed: _busy
                          ? null
                          : () => widget.onManage!(_source),
                      icon: const Icon(LucideIcons.slidersHorizontal, size: 18),
                      label: Text(strings.chain('menu')),
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );

  List<Widget> _librarySection(
    BuildContext context,
    _TabView view,
    AppStrings strings,
  ) {
    if (!(_app.engineCapabilities?.chainProfileImport ?? false)) {
      return <Widget>[
        WarningBanner(
          key: const ValueKey('chain-tab-unsupported'),
          title: strings.chainSourceLabel(_source),
          message: strings.chain('unsupported'),
        ),
      ];
    }
    final profiles = _library
        .where((profile) => profile.source == _source)
        .toList(growable: false);
    return <Widget>[
      if (_loadingLibrary && profiles.isEmpty)
        const LinearProgressIndicator(minHeight: 2),
      if (_libraryError != null) ...<Widget>[
        WarningBanner(
          key: const ValueKey('chain-tab-library-error'),
          title: strings.get('error_generic'),
          message: _libraryError!,
          danger: true,
          action: TextButton(
            onPressed: _busy ? null : _retryLibrary,
            child: Text(strings.get('retry')),
          ),
        ),
        const SizedBox(height: 8),
      ] else if (!_loadingLibrary && profiles.isEmpty) ...<Widget>[
        const SizedBox(height: 4),
        _EmptyServers(
          message: _source == ChainSource.protonVpn
              ? strings.proton('empty_login')
              : strings.chain(_source.isProxy ? 'empty_proxy' : 'empty'),
          actionLabel: widget.onManage == null || _source == ChainSource.protonVpn
              ? null
              : strings.chain('menu'),
          onAction: widget.onManage == null || _busy
              ? null
              : () => widget.onManage!(_source),
          actionKey: const ValueKey('chain-tab-empty-manage'),
        ),
      ] else
        ContentList(
          key: const ValueKey('chain-tab-library'),
          children: <Widget>[
            for (final profile in profiles)
              _profileRow(
                context,
                view,
                strings,
                profile,
              ),
          ],
        ),
    ];
  }

  Widget _profileRow(
    BuildContext context,
    _TabView view,
    AppStrings strings,
    ChainProfileSummary profile,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected =
        view.storedSource == profile.source &&
        view.chainExit?.profileId == profile.id;
    final udpBlocked =
        profile.requiresUdp && view.profile.dataPlane == DataPlaneMode.l4Proxy;
    final enabled = !_busy && !_app.networkShortcutsLocked && !udpBlocked;
    final muted = theme.colorScheme.onSurfaceVariant;
    return ActionRow(
      key: ValueKey('chain-tab-profile-${profile.id}'),
      onTap: enabled ? () => unawaited(_selectProfile(profile)) : null,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      minHeight: 64,
      child: Row(
        children: <Widget>[
          ExcludeSemantics(
            child: Icon(
              selected ? LucideIcons.circleCheck : LucideIcons.circle,
              size: 20,
              color: selected ? scheme.primary : muted,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(profile.name, style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  '${profile.host}:${profile.port} · ${profile.transportLabel}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: VoidlineTheme.address(context, color: muted),
                ),
                if (udpBlocked) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    strings.chain('requires_connect_ip'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _gateSection(
    BuildContext context,
    _TabView view,
    AppStrings strings,
  ) {
    if (!(_app.engineCapabilities?.vpnGateTcp ?? false)) {
      return <Widget>[
        WarningBanner(
          key: const ValueKey('chain-tab-unsupported'),
          title: strings.chainSourceLabel(ChainSource.vpnGate),
          message: strings.chain('unsupported'),
        ),
      ];
    }
    final servers = <VpnGateServer>[];
    if (_gate?.servers case final cached?) servers.addAll(cached);
    final saved = _gate?.savedServer;
    if (saved != null &&
        !servers.any(
          (server) =>
              server.id == saved.id &&
              server.configSha256 == saved.configSha256,
        )) {
      servers.insert(0, saved);
    }
    if (servers.isEmpty && view.vpnGate.hasSelection) {
      final savedServer =
          _gate?.servers
              .where((item) => item.matches(view.vpnGate))
              .firstOrNull ??
          (_gate?.savedServer?.matches(view.vpnGate) == true
              ? _gate?.savedServer
              : null);
      if (savedServer != null) servers.add(savedServer);
    }
    return <Widget>[
      if (_loadingGate) const LinearProgressIndicator(minHeight: 2),
      if (_gateError != null) ...<Widget>[
        WarningBanner(
          key: const ValueKey('chain-tab-gate-error'),
          title: strings.get('gate_fetch_error'),
          message: _gateError!,
          danger: true,
          action: TextButton(
            onPressed: _busy ? null : _retryGate,
            child: Text(strings.get('retry')),
          ),
        ),
        const SizedBox(height: 8),
      ] else if (!_loadingGate && servers.isEmpty) ...<Widget>[
        const SizedBox(height: 4),
        _EmptyServers(
          message: strings.get('gate_empty'),
          actionLabel: widget.onManage == null ? null : strings.chain('menu'),
          onAction: widget.onManage == null || _busy
              ? null
              : () => widget.onManage!(ChainSource.vpnGate),
          actionKey: const ValueKey('chain-tab-empty-manage'),
        ),
      ] else
        ContentList(
          key: const ValueKey('chain-tab-gate'),
          children: <Widget>[
            for (final server in servers)
              _gateRow(context, view, strings, server),
          ],
        ),
    ];
  }

  Widget _gateRow(
    BuildContext context,
    _TabView view,
    AppStrings strings,
    VpnGateServer server,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurfaceVariant;
    final selected =
        view.storedSource == ChainSource.vpnGate &&
        server.matches(view.vpnGate);
    final udpBlocked =
        server.requiresUdp && view.profile.dataPlane == DataPlaneMode.l4Proxy;
    final enabled = !_busy && !_app.networkShortcutsLocked && !udpBlocked;
    final detail = <String>[
      if (server.countryName?.trim().isNotEmpty == true) server.countryName!,
      if (server.pingMs != null) '${server.pingMs} ms',
      if (server.protocol?.isNotEmpty == true) server.protocol!.toUpperCase(),
    ].join(' · ');
    return ActionRow(
      key: ValueKey('chain-tab-gate-${server.id}'),
      onTap: enabled ? () => unawaited(_selectGate(server)) : null,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      minHeight: 64,
      child: Row(
        children: <Widget>[
          ExcludeSemantics(
            child: Icon(
              selected ? LucideIcons.circleCheck : LucideIcons.circle,
              size: 20,
              color: selected ? scheme.primary : muted,
            ),
          ),
          const SizedBox(width: 12),
          CountryFlag(countryCode: server.countryCode),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '${server.countryCode ?? '—'} · ${server.ip}',
                  style: theme.textTheme.titleMedium,
                ),
                if (detail.isNotEmpty || udpBlocked) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    udpBlocked
                        ? '${strings.chain('requires_connect_ip')}${detail.isEmpty ? '' : ' · $detail'}'
                        : detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: udpBlocked ? scheme.error : muted,
                      fontFeatures: VoidlineTheme.tabularFigures,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

LinearGradient _heroGradient(BuildContext context) {
  final ColorScheme scheme = Theme.of(context).colorScheme;
  final bool dark = Theme.of(context).brightness == Brightness.dark;
  return LinearGradient(
    begin: AlignmentDirectional.topStart,
    end: AlignmentDirectional.bottomEnd,
    colors: <Color>[
      Color.lerp(
        scheme.surfaceContainerLow,
        scheme.primaryContainer,
        dark ? 0.30 : 0.36,
      )!,
      scheme.surfaceContainerLow,
    ],
  );
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({
    required this.source,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onSelected,
    super.key,
  });

  final ChainSource source;
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = !enabled
        ? theme.disabledColor
        : selected
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant;
    return ChoiceChip(
      showCheckmark: false,
      selected: selected,
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ChainSourceIcon(source: source, size: 18, color: foreground),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(color: foreground),
            ),
          ),
          if (selected) ...<Widget>[
            const SizedBox(width: 6),
            Icon(LucideIcons.check, size: 16, color: foreground),
          ],
        ],
      ),
      onSelected: enabled ? (_) => onSelected() : null,
    );
  }
}

class _EmptyServers extends StatelessWidget {
  const _EmptyServers({
    required this.message,
    required this.actionLabel,
    required this.onAction,
    this.actionKey,
  });

  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Key? actionKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      key: const ValueKey('chain-tab-empty'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(LucideIcons.inbox, size: 20, color: muted),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                ),
              ),
            ],
          ),
          if (actionLabel != null && onAction != null) ...<Widget>[
            const SizedBox(height: 14),
            FilledButton.tonalIcon(
              key: actionKey,
              onPressed: onAction,
              icon: const Icon(LucideIcons.slidersHorizontal, size: 18),
              label: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}
