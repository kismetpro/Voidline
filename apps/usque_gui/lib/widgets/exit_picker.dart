import 'dart:async';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_strings.dart';
import '../core/chain_strings.dart';
import '../core/country_strings.dart';
import '../core/iso_countries.dart';
import '../core/proton_strings.dart';
import '../core/tor_countries.dart';
import '../core/warp_strings.dart';
import '../models/app_models.dart';
import '../screens/chain_proxy_screen.dart';
import '../state/app_controller.dart';
import '../state/exit_choice.dart';
import '../state/exit_region_sources.dart';
import '../ui/voidline_motion.dart';
import 'chain_source_icon.dart';
import 'chain_source_picker.dart';
import 'country_flag.dart';
import 'exit_choice_tile.dart';
import 'exit_region.dart';
import 'proton_vpn_panel.dart';
import 'tv_text_input.dart';
import 'warp_wireguard_panel.dart';

/// Traffic leaves through WARP itself, or through a node reached by WARP.
enum _Side { warp, chain }

/// Whether the connected engine offers any exit besides the default one.
bool exitPickerAvailable(EngineCapabilities? capabilities) =>
    capabilities != null &&
    (capabilities.exitRegion ||
        ChainSource.values.any(
          (source) => ChainSourcePicker.available(capabilities, source),
        ));

/// Source changes stay in the sheet. Choosing an exit commits immediately.
Future<void> showExitPicker(BuildContext context, AppController app) async {
  if (!exitPickerAvailable(app.engineCapabilities)) return;
  final useSheet = MediaQuery.sizeOf(context).width < 600;
  final ExitChoice? pick;
  if (useSheet) {
    pick = await showModalBottomSheet<ExitChoice>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      sheetAnimationStyle: VoidlineMotion.reduced(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (_) => _ExitPicker(app: app, inSheet: true),
    );
  } else {
    pick = await showDialog<ExitChoice>(
      context: context,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: _ExitPicker(app: app, inSheet: false),
      ),
    );
  }
  if (context.mounted && pick != null) {
    await applyExitChoice(context, app, pick);
  }
}

class _ExitPicker extends StatefulWidget {
  const _ExitPicker({required this.app, required this.inSheet});

  final AppController app;
  final bool inSheet;

  @override
  State<_ExitPicker> createState() => _ExitPickerState();
}

class _ExitPickerState extends State<_ExitPicker> {
  AppController get app => widget.app;
  late final _sources = ExitRegionSources(app, app.activeProfile.id);
  final _search = TextEditingController();
  late _Side _side = exitMode(app.activeProfile) == ExitMode.chain
      ? _Side.chain
      : _Side.warp;

  late ChainSource? _warp = switch (app.activeProfile.exitRegion) {
    final r? when r.enabled => switch (r.helperSource) {
      'proton' => ChainSource.protonVpn,
      'vpngate' => ChainSource.vpnGate,
      'tor' => ChainSource.tor,
      _ => r.custom?.source ?? (r.node == null ? null : ChainSource.vpnGate),
    },
    _ => null,
  };
  late ChainSource _chain = app.activeProfile.chainEnabled
      ? app.activeProfile.chainSource
      : _chainSources.where(_available).firstOrNull ?? ChainSource.tor;

  static const _warpSources = <ChainSource?>[
    null,
    ChainSource.tor,
    ChainSource.vpnGate,
    ChainSource.protonVpn,
  ];
  static const _chainSources = [
    ChainSource.tor,
    ChainSource.vpnGate,
    ChainSource.protonVpn,
    ChainSource.warpWireguard,
    ChainSource.openvpnCustom,
    ChainSource.wireguardCustom,
    ChainSource.httpProxy,
    ChainSource.socks5Proxy,
  ];

  int _generation = 0;
  bool _libraryFailed = false;
  List<ChainProfileSummary>? _library;
  final _servers = <String, List<_Node>?>{};
  final _loading = <String>{};
  final _warpPanel = GlobalKey<WarpWireguardPanelState>();
  ChainProfileSummary? _tagging;
  bool _setup = false;
  bool _importing = false;
  bool get _regionSupported => app.engineCapabilities?.exitRegion == true;
  bool _available(ChainSource source) =>
      ChainSourcePicker.available(app.engineCapabilities, source);
  bool get _isWarp => _side == _Side.warp || !_chainSources.any(_available);
  ChainSource? get _source => _isWarp ? _warp : _chain;
  bool get _locked => app.networkShortcutsLocked || _importing;
  bool _supported(ChainSource? source) {
    if (source == null) return true;
    if (!_isWarp) return _available(source);
    return _regionSupported &&
        switch (source) {
          ChainSource.vpnGate => true,
          ChainSource.tor => app.engineCapabilities?.chainTor == true,
          ChainSource.protonVpn =>
            app.engineCapabilities?.chainProtonVpn == true,
          _ => false,
        };
  }

  @override
  void initState() {
    super.initState();
    _sources.addListener(_sourcesChanged);
    unawaited(_sources.load());
    unawaited(_loadLibrary());
  }

  @override
  void dispose() {
    _sources.removeListener(_sourcesChanged);
    _sources.dispose();
    _search.dispose();
    super.dispose();
  }

  void _pick(ExitChoice choice) {
    if (_locked ||
        app.activeProfile.id != _sources.profileId ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    Navigator.of(context).pop(choice);
  }

  void _reload() {
    setState(() {
      _generation++;
      _servers.clear();
      _loading.clear();
    });
    unawaited(_sources.readProton());
    unawaited(_loadLibrary());
  }

  Future<void> _loadLibrary() async {
    if (app.engineCapabilities?.chainProfileImport != true) {
      _library = const [];
      return;
    }
    final generation = _generation;
    List<ChainProfileSummary>? profiles;
    try {
      final result = await app.chainProfile({'action': 'list'});
      if (result.error == null) profiles = result.profiles;
    } on Object {
      // A locked library still leaves every other exit available.
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _library = profiles ?? const [];
      _libraryFailed = profiles == null;
    });

    _loadProton();
  }

  void _sourcesChanged() {
    setState(() {});
    _loadProton();
  }

  void _loadProton() {
    if (_isWarp ||
        _chain != ChainSource.protonVpn ||
        app.engineCapabilities?.protonServerSwitching != true) {
      return;
    }
    for (final item in _library ?? const <ChainProfileSummary>[]) {
      if (item.source != ChainSource.protonVpn ||
          _servers.containsKey(item.id) ||
          (_sources.protonAccounts[item.id]?.servers ?? 0) == 0 ||
          _sources.protonNeedsLogin.contains(item.id) ||
          !_loading.add(item.id)) {
        continue;
      }
      unawaited(_readServers(item, _generation));
    }
  }

  Future<void> _readServers(ChainProfileSummary item, int generation) async {
    List<_Node>? nodes;
    try {
      final raw = await loadCachedProtonServers(
        app,
        item.id,
        isCurrent: () => mounted && generation == _generation,
      );
      nodes = [
        for (final node in raw)
          _Node(item, server: protonServer(node), load: node['load'] as int?),
      ];
    } on Object {
      // Allow other accounts and the automatic account preference to work.
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _loading.remove(item.id);
      _servers[item.id] = nodes;
    });
  }

  void _reset() {
    _search.clear();
    _setup = false;
    _tagging = null;
    FocusScope.of(context).unfocus();
  }

  void _select(ChainSource? source) {
    if (_isWarp &&
        source == null &&
        exitMode(app.activeProfile) != ExitMode.automatic) {
      _pick(const DefaultExit());
      return;
    }
    setState(() {
      _reset();
      if (_isWarp) {
        _warp = source;
      } else {
        _chain = source!;
      }
    });
    _loadProton();
    if (source == ChainSource.vpnGate && !_sources.gateDownloaded) {
      unawaited(_sources.readGate(refresh: true));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    builder: (context, _) => PopScope<ExitChoice>(
      canPop: _tagging == null && !_setup,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_reset);
      },
      child: _sized(LayoutBuilder(builder: _exits)),
    ),
  );

  Widget _exits(BuildContext context, BoxConstraints constraints) {
    final s = app.strings;
    final theme = Theme.of(context);
    final chainAvailable = _chainSources.any(_available);
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final compact = constraints.maxHeight < (largeText ? 540 : 360);
    final header = <Widget>[
      Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                s.get('region_mode'),
                style: theme.textTheme.titleLarge,
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('exit-picker-close'),
            tooltip: s.get('close'),
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(LucideIcons.x),
          ),
        ],
      ),
      if (chainAvailable)
        SegmentedButton<_Side>(
          key: const ValueKey('exit-picker-side'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: _Side.warp,
              icon: largeText ? null : const Icon(LucideIcons.cloud, size: 18),
              label: const Text('WARP', key: ValueKey('exit-side-warp')),
            ),
            ButtonSegment(
              value: _Side.chain,
              icon: largeText ? null : const Icon(LucideIcons.link, size: 18),
              label: Text(
                s.chain('title'),
                key: const ValueKey('exit-side-chain'),
              ),
            ),
          ],
          selected: {_side},
          onSelectionChanged: (selection) {
            setState(() {
              _reset();
              _side = selection.first;
            });
            _loadProton();
          },
        ),
    ];

    final source = _source;
    final choices = _isWarp ? _warpSources : _chainSources;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact) ...header,
        Expanded(
          child: ListView(
            key: ValueKey((_side, source, _tagging?.id)),
            padding: const EdgeInsets.only(bottom: 12),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (compact) ...header,
                  _heading(
                    _isWarp ? s.get('region_sources') : s.chain('source'),
                  ),
                  for (var i = 0; i < choices.length; i += 4)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          for (final item in choices.skip(i).take(4))
                            Expanded(
                              child: _SourceButton(
                                key: ValueKey(
                                  item == null
                                      ? 'exit-default'
                                      : 'exit-source-'
                                            '${item.wire}',
                                ),
                                source: item,
                                selected:
                                    item == source &&
                                    (item != null ||
                                        exitMode(app.activeProfile) ==
                                            ExitMode.automatic),
                                label: switch (item) {
                                  null => s.get('region_mode_off'),
                                  ChainSource.warpWireguard => 'WARP WG',
                                  _ => item.label,
                                },
                                onTap: _locked || !_supported(item)
                                    ? null
                                    : () => _select(item),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
              if (_locked)
                const Icon(
                  LucideIcons.lockKeyhole,
                  key: ValueKey('exit-picker-locked'),
                  size: 18,
                ),
              if (source != null && _supported(source))
                if (_tagging case final profile?)
                  ..._tags(s, profile)
                else
                  ..._options(s, source),
            ],
          ),
        ),
      ],
    );
  }

  Widget _heading(String text, {Widget? trailing}) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(6, 10, 0, 6),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(text, style: Theme.of(context).textTheme.titleSmall),
          ),
        ),
        ?trailing,
      ],
    ),
  );

  /// A fixed height keeps both sides in place under the finger.
  Widget _sized(Widget body) {
    final height = MediaQuery.sizeOf(context).height;
    if (widget.inSheet) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SizedBox(
            height: height * 0.84,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: body,
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: (height * 0.84).clamp(280.0, 720.0),
      width: 580,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
        child: body,
      ),
    );
  }

  /// Refreshes the VPN Gate list, which both sides read.
  Widget _refresh(AppStrings s) => _sources.refreshing
      ? const Padding(
          padding: EdgeInsets.all(12),
          child: SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        )
      : IconButton(
          key: const ValueKey('exit-gate-refresh'),
          tooltip: "VPN Gate · ${s.get('gate_refresh')}",
          icon: const Icon(LucideIcons.refreshCw, size: 18),
          onPressed: () => _sources.readGate(refresh: true),
        );

  Widget _searchField(AppStrings s) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: tvTextFormField(
      key: const ValueKey('exit-picker-search'),
      controller: _search,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        isDense: true,
        prefixIcon: const Icon(LucideIcons.search, size: 18),
        hintText: s.get('geo_search'),
      ),
    ),
  );

  List<Widget> _tags(AppStrings s, ChainProfileSummary item) {
    final countries = ExitRegionSources.rankCountries(s, {
      for (final country in kIsoCountries) country.code: 1,
    }, query: _search.text);
    Future<void> assign(String? code) async {
      var saved = false;
      try {
        saved = await app.setChainCountry(item.id, code);
      } on Object {
        saved = false;
      }
      if (!mounted || _tagging != item) return;
      if (saved) {
        setState(_reset);
      } else {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(s.get('settings_save_failed'))));
      }
    }

    final selected = app.chainCountry(item.id);
    return [
      _heading(
        item.name,
        trailing: IconButton(
          icon: const Icon(LucideIcons.x),
          tooltip: s.get('close'),
          onPressed: () => setState(_reset),
        ),
      ),
      _searchField(s),
      for (final code in [if (_search.text.isEmpty) null, ...countries])
        ExitChoiceTile(
          key: ValueKey('exit-tag-$code'),
          leading: CountryFlag(countryCode: code),
          title: s.countryName(code),
          selected: code == selected,
          onTap: _locked ? null : () => assign(code),
        ),
    ];
  }

  Future<void> _import(ChainSource source, {bool file = false}) async {
    if (_locked) return;
    setState(() => _importing = true);
    final selected = await importExitProfile(context, app, source, file: file);
    if (!mounted) return;
    setState(() {
      _importing = false;
      if (selected != null) _chain = selected.source;
    });
    _reload();
    if (selected != null && _available(selected.source)) _useProfile(selected);
  }

  void _useProfile(ChainProfileSummary item, {String? server}) {
    final choice = ChainExit.profile(
      app.activeProfile,
      item,
      remembered: app.rememberedChain(item.id),
      protonServer: server,
    );
    _pick(
      ChainExit(
        choice.chain,
        dataPlane: item.requiresUdp ? DataPlaneMode.connectIp : null,
      ),
    );
  }

  List<Widget> _configuration(AppStrings s, ChainSource source, bool empty) {
    if (source.isManaged) return const [];
    if (source == ChainSource.protonVpn) {
      if (!empty && !_setup) return const [];
      return [
        ProtonVpnPanel(controller: app, accountsOnly: true, onChanged: _reload),
      ];
    }
    return [
      if (source == ChainSource.warpWireguard && (empty || _setup))
        WarpWireguardPanel(
          key: _warpPanel,
          controller: app,
          endpoint: null,
          overrideEndpoint: null,
          onEndpoint: (_) {},
          onValid: (_) {},
          onGenerated: _reload,
        ),
      if (empty || _setup)
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (source == ChainSource.warpWireguard)
              FilledButton.tonalIcon(
                onPressed: _locked
                    ? null
                    : () => _warpPanel.currentState?.generate(),
                icon: const Icon(LucideIcons.plus),
                label: Text(s.warp('generate')),
              ),
            if (!source.isProxy)
              FilledButton.tonalIcon(
                key: const ValueKey('exit-import-file'),
                onPressed: _locked ? null : () => _import(source, file: true),
                icon: const Icon(LucideIcons.fileUp),
                label: Text(s.chain('import_file')),
              ),
            FilledButton.tonalIcon(
              key: const ValueKey('exit-add-profile'),
              onPressed: _locked ? null : () => _import(source),
              icon: Icon(
                source.isProxy ? LucideIcons.plus : LucideIcons.clipboard,
              ),
              label: Text(s.chain(source.isProxy ? 'add_proxy' : 'paste')),
            ),
          ],
        ),
    ];
  }

  bool _eligible(ChainProfileSummary item) =>
      !_sources.protonNeedsLogin.contains(item.id) &&
      (item.candidates.length <= 1 ||
          app.engineCapabilities?.chainOpenvpnMultiEndpoint == true);

  List<Widget> _options(AppStrings s, ChainSource source) {
    final profile = app.activeProfile;
    final active =
        !_isWarp && profile.chainEnabled && profile.chainSource == source;
    final items = [
      for (final item in _library ?? const <ChainProfileSummary>[])
        if (item.source == source) item,
    ];
    final nodes = [
      for (final item in items.where(_eligible))
        if (source == ChainSource.protonVpn)
          ...?_servers[item.id]
        else
          _Node(item, countryTag: app.chainCountry(item.id)),
    ];
    final tor = source == ChainSource.tor;
    final gate = source == ChainSource.vpnGate;
    final proton = source == ChainSource.protonVpn;
    final groups = <String, List<_Node>>{};
    for (final node in nodes) {
      final code = node.country;
      if (code == null) continue;
      (groups[code] ??= []).add(node);
    }
    final counts = switch (source) {
      ChainSource.tor => {for (final code in kTorExitCountries) code: 1},
      ChainSource.vpnGate => _sources.gateCountries,
      ChainSource.protonVpn when _isWarp => _sources.protonCountries,
      _ => {
        for (final group in groups.entries)
          group.key: group.value
              .map((n) => n.server?.id ?? n.profile.id)
              .toSet()
              .length,
      },
    };
    final current = profile.chainExit;
    final selected = _isWarp
        ? profile.regionEnabled &&
                  profile.exitRegion?.helperSource == _helper(source)
              ? profile.exitRegion?.country
              : null
        : !active
        ? null
        : tor
        ? current?.torCountry
        : gate
        ? profile.vpnGate.country
        : nodes
              .where(
                (node) =>
                    node.profile.id == current?.profileId &&
                    node.server?.id == current?.protonServerId,
              )
              .firstOrNull
              ?.country;
    final query = _search.text.trim().toLowerCase();
    final ranked = ExitRegionSources.rankCountries(s, counts, query: query);
    final priority = [
      ?selected,
      if (_isWarp) ...app.recentRegions,
      if (tor) ...const [
        'US',
        'DE',
        'NL',
        'FR',
        'GB',
        'CH',
        'SE',
        'CA',
        'FI',
        'RO',
      ],
    ];
    final countries = <String>{
      for (final code in priority)
        if (ranked.contains(code)) code,
      ...ranked,
    };
    final loading = tor
        ? false
        : gate
        ? _sources.refreshing
        : _sources.loading || _library == null || _loading.isNotEmpty;
    final empty = proton
        ? counts.isEmpty && !loading
        : !source.isManaged && items.isEmpty && _library != null;
    final automatic =
        !_isWarp &&
        (tor ||
            gate && counts.isNotEmpty ||
            !source.isManaged && items.any(_eligible));
    final canChoose = !_locked && (tor || !loading || !proton);

    void choose(String? country) {
      if (_isWarp) {
        _pick(
          RegionExit(
            ExitRegionSettings(
              country: country!,
              helperSource: _helper(source),
            ),
          ),
        );
      } else if (tor) {
        _pick(
          ChainExit(
            ChainExitSettings(
              enabled: true,
              source: source,
              torCountry: country,
            ),
          ),
        );
      } else if (gate) {
        final target =
            country ?? ExitRegionSources.rankCountries(s, counts).first;
        _pick(ChainExit.gate(VpnGateSettings(enabled: true, country: target)));
      } else {
        final candidates =
            (country == null ? nodes : groups[country]) ?? const <_Node>[];
        if (candidates.isEmpty) {
          _useProfile(items.firstWhere(_eligible), server: proton ? '' : null);
          return;
        }
        final node = _chooseNode(candidates, app);
        _useProfile(node.profile, server: node.server?.id);
      }
    }

    return [
      _heading(
        s.get('gate_country'),
        trailing: gate
            ? _refresh(s)
            : source.isManaged || empty
            ? null
            : IconButton(
                key: const ValueKey('exit-setup'),
                tooltip: s.get('exit_add_profile'),
                onPressed: _locked
                    ? null
                    : () => setState(() => _setup = !_setup),
                icon: Icon(_setup ? LucideIcons.x : LucideIcons.plus, size: 20),
              ),
      ),
      if (!_locked) ..._configuration(s, source, empty),
      if (loading) const LinearProgressIndicator(),
      if (gate && !_sources.gateDownloaded && !_sources.refreshing)
        TextButton.icon(
          key: const ValueKey('exit-gate-download'),
          onPressed: _locked ? null : () => _sources.readGate(refresh: true),
          icon: const Icon(LucideIcons.download),
          label: Text(s.get('region_get_gate')),
        ),
      if (gate && _sources.gateFailed) Text(s.get('gate_fetch_error')),
      if (proton && (_sources.protonFailed || _servers.values.contains(null)))
        Text(s.proton('failed')),
      if (!source.isManaged && _libraryFailed)
        Text(s.chain('secure_storage_failed')),
      if (counts.isNotEmpty || items.isNotEmpty && !proton) _searchField(s),
      if (automatic && query.isEmpty)
        ExitChoiceTile(
          key: const ValueKey('exit-auto'),
          leading: const Icon(LucideIcons.sparkles, size: 20),
          title: s.get('automatic'),
          selected: active && tor && selected == null,
          onTap: canChoose ? () => choose(null) : null,
        ),
      if (gate && !loading && counts.isEmpty && _sources.gateDownloaded)
        Text(s.get('region_no_nodes')),
      if (query.isNotEmpty && countries.isEmpty && (source.isManaged || proton))
        Text(s.get('gate_empty')),
      for (final code in countries)
        ExitChoiceTile(
          key: ValueKey(
            _isWarp
                ? 'exit-region-$code'
                : gate
                ? 'exit-gate-$code'
                : 'exit-chain-country-$code',
          ),
          leading: CountryFlag(countryCode: code),
          title: s.countryName(code),
          value: tor ? null : '${counts[code]}',
          selected: code == selected,
          onTap: canChoose ? () => choose(code) : null,
        ),
      if (!source.isManaged && !proton && items.isNotEmpty) ...[
        _heading(s.chain('profiles')),
        for (final item in items)
          if (query.isEmpty ||
              item.name.toLowerCase().contains(query) ||
              (app.chainCountry(item.id)?.toLowerCase().contains(query) ??
                  false))
            Row(
              children: [
                Expanded(
                  child: ExitChoiceTile(
                    key: ValueKey('exit-chain-${item.id}'),
                    leading: CountryFlag(
                      countryCode: app.chainCountry(item.id),
                    ),
                    title: item.name,
                    selected: active && current?.profileId == item.id,
                    subtitle: _eligible(item)
                        ? null
                        : s.chain('multi_endpoint_unavailable'),
                    onTap: _locked || !_eligible(item)
                        ? null
                        : () => _useProfile(item),
                  ),
                ),
                IconButton(
                  key: ValueKey('exit-assign-${item.id}'),
                  tooltip: s.get('gate_country'),
                  icon: const Icon(LucideIcons.mapPin, size: 19),
                  onPressed: _locked
                      ? null
                      : () => setState(() {
                          _reset();
                          _tagging = item;
                        }),
                ),
              ],
            ),
      ],
    ];
  }

  String? _helper(ChainSource source) => switch (source) {
    ChainSource.tor => 'tor',
    ChainSource.vpnGate => 'vpngate',
    ChainSource.protonVpn => 'proton',
    _ => null,
  };
}

class _Node {
  const _Node(this.profile, {this.server, this.load, this.countryTag});
  final ChainProfileSummary profile;
  final ProtonServer? server;
  final int? load;
  final String? countryTag;
  String? get country => server?.country ?? countryTag;
}

// Penalize a failed route first. Use the lightest known load, then a
// working session and endpoint diversity. Rotate ties across time windows.
_Node _chooseNode(List<_Node> nodes, AppController app) {
  final chain = app.activeProfile.chainExit;
  final window = DateTime.now().millisecondsSinceEpoch ~/ 300000;
  int score(_Node node) {
    final current =
        chain?.profileId == node.profile.id &&
        chain?.protonServerId == node.server?.id;
    final failed =
        current &&
        (app.snapshot.chainExit.stage == 'error' ||
            app.snapshot.phase == ConnectionPhase.error);
    final healthy =
        current && app.snapshot.isConnected && chain?.enabled == true;
    final load = node.server == null ? 0 : node.load ?? 101;
    return (failed ? 1000000 : 0) +
        load.clamp(0, 200).toInt() * 100 -
        (healthy ? 300 : 0) -
        node.profile.candidates.length.clamp(0, 8).toInt() * 10 +
        Object.hash(node.server?.id ?? node.profile.id, window) % 10;
  }

  return nodes.reduce((a, b) => score(a) <= score(b) ? a : b);
}

class _SourceButton extends StatelessWidget {
  const _SourceButton({
    required this.source,
    required this.label,
    required this.selected,
    required this.onTap,
    super.key,
  });
  final ChainSource? source;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tint = onTap == null
        ? theme.disabledColor
        : selected
        ? colors.onPrimaryContainer
        : colors.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected
              ? colors.primaryContainer
              : colors.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(selected ? 25 : 16),
          ),
          animationDuration: VoidlineMotion.of(context, VoidlineMotion.fast),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: 70,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (source == null)
                    Icon(LucideIcons.locateFixed, color: tint, size: 22)
                  else if (source == ChainSource.vpnGate)
                    Icon(LucideIcons.network, color: tint, size: 22)
                  else
                    ChainSourceIcon(source: source!, size: 22, color: tint),
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: tint,
                          fontWeight: selected
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
