import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/services/engine_client.dart';
import 'package:voidline/state/app_controller.dart';
import 'package:voidline/widgets/exit_picker.dart';

import 'ui_workflow_test.dart' show WorkflowEngine, pumpWorkflow, workflowHost;

const _wireguard = ChainProfileSummary(
  id: 'wg',
  revision: 'r1',
  editRevision: 'e1',
  name: 'Home',
  source: ChainSource.wireguardCustom,
  protocol: 'wireguard',
  host: '192.0.2.2',
  port: 51820,
);
const _proton = ChainProfileSummary(
  id: 'proton',
  revision: 'r1',
  editRevision: 'e1',
  name: 'Account',
  source: ChainSource.protonVpn,
  protocol: 'wireguard',
  host: '192.0.2.1',
  port: 443,
);

const _warp = ChainProfileSummary(
  id: 'warp',
  revision: 'r1',
  editRevision: 'e1',
  name: 'Second WARP',
  source: ChainSource.warpWireguard,
  protocol: 'wireguard',
  host: '192.0.2.3',
  port: 2408,
);

class _Engine extends WorkflowEngine
    implements VpnGateClient, ChainProfileClient, ProtonVpnClient {
  List<ChainProfileSummary> library = const [_proton, _wireguard];
  Map<String, Object?>? libraryError;
  bool downloaded = true;
  bool protonNeedsLogin = false;
  bool protonListFails = false;

  /// Servers of the Proton account as (ID, name, country, city).
  List<(String, String, String, String)> protonServers = const [
    ('us1', 'US-FREE#1', 'US', 'New York'),
    ('jp1', 'JP-FREE#1', 'JP', 'Tokyo'),
    ('jp2', 'JP-FREE#2', 'JP', 'Osaka'),
  ];
  VpnGateServer? saved;
  List<VpnGateServer> directory = const [];
  int refreshes = 0;
  final nodeRequests = <VpnGateNodeRequest>[];
  String? rejection;

  @override
  Future<NetworkSettingsState> saveNetworkSettings(
    String operationId,
    String accountId,
    VoidlineProfile values,
    List<String> changedFields,
  ) async {
    if (rejection case final code?) throw EngineException(code, '');
    return super.saveNetworkSettings(
      operationId,
      accountId,
      values,
      changedFields,
    );
  }

  @override
  Future<VpnGateDirectory> listVpnGate({
    String? countryCode,
    bool unknownCountry = false,
    int offset = 0,
    int limit = 50,
    bool favoritesOnly = false,
    bool statusOnly = false,
    VpnGateSort sort = VpnGateSort.status,
  }) async => VpnGateDirectory(
    countries: [
      if (downloaded) ...const [
        VpnGateCountry(code: 'KR', count: 90, verifiedCount: 52),
        VpnGateCountry(code: 'JP', count: 80, verifiedCount: 42),
        VpnGateCountry(code: 'DE', count: 3),
      ],
    ],
    fetchedAt: downloaded ? DateTime.now() : null,
    savedServer: saved,
    servers: directory.skip(offset).take(limit).toList(),
    total: directory.length,
    nodeProgress: nodeRequests.isEmpty
        ? const VpnGateNodeProgress()
        : VpnGateNodeProgress(
            stage: 'complete',
            operationId: nodeRequests.last.operationId,
            serverId: nodeRequests.last.serverId,
            configSha256: nodeRequests.last.configSha256,
          ),
    refreshStage: 'complete',
  );

  @override
  Future<void> refreshVpnGate({bool cancel = false}) async {
    refreshes++;
    downloaded = true;
  }

  @override
  Future<void> vpnGateNode(VpnGateNodeRequest request) async =>
      nodeRequests.add(request);

  @override
  Future<List<ChainConfigurationFile>> pickChainConfigurations() async => [];

  @override
  Future<ChainProfileResult> chainProfile(Map<String, Object?> request) async =>
      ChainProfileResult(profiles: library, error: libraryError);

  @override
  Future<ProtonVpnResult> protonVpn(
    Map<String, Object?> command, {
    Uint8List? sensitiveInput,
  }) async => ProtonVpnResult(
    metadata: {
      if (command['action'] == 'servers') ...{
        if (protonListFails) 'error': 'invalid_request',
        'server_total': protonServers.length,
        'server_revision': 'r1',
        'server_offset': 0,
        'servers': [
          for (final (id, name, country, city) in protonServers)
            {
              'id': id,
              'name': name,
              'country': country,
              'city': city,
              'load': id == 'jp2' ? 12 : 75,
            },
        ],
      },
      'region_counts': <String, Object?>{},
      'profiles': [
        {
          'id': 'proton',
          'name': 'Account',
          'needs_login': protonNeedsLogin,
          'server_id': null,
          'node_name': '',
          'server_count': protonServers.length,
          'related_ids': ['proton'],
        },
      ],
    },
  );
}

EngineCapabilities _capabilities({bool region = true, bool chain = true}) =>
    EngineCapabilities(
      tlsFingerprints: TlsFingerprint.values,
      networkSettingsApplication: true,
      automaticEndpoints: true,
      l4Tcp: true,
      exitRegion: region,
      vpnGateTcp: chain,
      vpnGateCountry: chain,
      vpnGateEpochRequests: chain,
      vpnGatePoolFavorites: chain,
      chainProfileImport: chain,
      chainTor: chain,
      chainHttpProxy: chain,
      chainSocks5Proxy: chain,
      chainWireguard: chain,
      chainWarpWireguard: chain,
      chainProtonVpn: chain,
      protonServerSwitching: chain,
    );

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _reveal(WidgetTester tester, String key) async {
  if (_key(key).evaluate().isEmpty) {
    await tester.dragUntilVisible(
      _key(key),
      find.byType(ListView).last,
      const Offset(0, -140),
    );
  }
  await tester.ensureVisible(_key(key));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  await _reveal(tester, key);
  await tester.pumpAndSettle();
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

ListTile _tile(WidgetTester tester, String key) => tester.widget<ListTile>(
  find.descendant(of: _key(key), matching: find.byType(ListTile)),
);

Future<(AppController, Future<void> Function())> _open(
  WidgetTester tester,
  _Engine engine, {
  EngineCapabilities? capabilities,
  VoidlineProfile Function(VoidlineProfile profile)? profile,
  EngineSnapshot snapshot = const EngineSnapshot(),
  Size size = const Size(1280, 900),
}) async {
  SharedPreferences.setMockInitialValues({'update_checks_enabled': false});
  final app = await pumpWorkflow(tester, engine, size: size);
  if (profile != null) {
    engine.storedProfiles = engine.storedProfiles.map(profile).toList();
  }
  // Load the provisioned account before testing a live country connection.
  engine.legacyProfilesImported = true;
  await app.initialize();
  app.engineCapabilities = capabilities ?? _capabilities();
  await tester.pumpAndSettle();
  if (profile != null) app.sharedNetwork = profile(app.sharedNetwork);
  app.snapshot = snapshot;
  Future<void> open() async {
    await tester.pumpWidget(const SizedBox.shrink());
    late BuildContext page;
    await tester.pumpWidget(
      workflowHost(
        app,
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );
    showExitPicker(page, app).ignore();
    await tester.pumpAndSettle();
  }

  await open();
  return (app, open);
}

VoidlineProfile _gateCountry(VoidlineProfile profile) => profile.copyWith(
  vpnGate: const VpnGateSettings(enabled: true, country: 'JP'),
  chainExit: const ChainExitSettings(
    enabled: true,
    source: ChainSource.vpnGate,
  ),
);

void main() {
  for (final size in const [Size(1280, 900), Size(390, 844), Size(320, 540)]) {
    testWidgets('default, Tor, Gate and chain share a source grid $size', (
      tester,
    ) async {
      final engine = _Engine();
      final (app, open) = await _open(tester, engine, size: size);
      expect(_key('exit-picker-search'), findsNothing);
      expect(_key('exit-warp-more'), findsNothing);
      for (final source in ['tor', 'vpn_gate', 'proton_vpn']) {
        expect(
          tester.getTopLeft(_key('exit-source-$source')).dy,
          tester.getTopLeft(_key('exit-default')).dy,
        );
      }
      await _tap(tester, 'exit-source-tor');
      expect(_tile(tester, 'exit-auto').selected, isTrue);
      expect(app.activeProfile.regionEnabled, isFalse);
      expect(
        tester.getTopLeft(_key('exit-region-US')).dy,
        lessThan(tester.getTopLeft(_key('exit-region-DE')).dy),
      );
      await tester.enterText(_key('exit-picker-search'), 'Germany');
      await tester.pumpAndSettle();
      expect(_key('exit-auto'), findsNothing);
      expect(_key('exit-region-US'), findsNothing);
      await _tap(tester, 'exit-region-DE');
      expect(
        app.activeProfile.exitRegion,
        const ExitRegionSettings(country: 'DE', helperSource: 'tor'),
      );
      expect(_key('region-confirm'), findsNothing);
      await open();
      expect(_tile(tester, 'exit-auto').selected, isFalse);
      expect(_tile(tester, 'exit-region-DE').selected, isTrue);
      await _tap(tester, 'exit-auto');
      final region = app.activeProfile.exitRegion!;
      expect(region.enabled, isTrue);
      expect(region.country, isEmpty);
      expect(region.helperSource, isNull);
      expect(region.custom?.source, ChainSource.tor);
      expect(region.custom?.enabled, isTrue);
      expect(region.custom?.torCountry, isNull);
      expect(region.direct, isFalse);
      expect(app.activeProfile.chainEnabled, isFalse);
      await open();
      expect(_tile(tester, 'exit-auto').selected, isTrue);
      expect(_tile(tester, 'exit-region-US').selected, isFalse);
      await _tap(tester, 'exit-source-vpn_gate');
      expect(_key('exit-auto'), findsNothing);
      expect(_key('exit-region-DE'), findsNothing);
      await _tap(tester, 'exit-region-KR');
      expect(
        app.activeProfile.exitRegion,
        const ExitRegionSettings(country: 'KR', helperSource: 'vpngate'),
      );
      await open();
      await _tap(tester, 'exit-side-chain');
      expect(_key('exit-chain-manage'), findsNothing);
      final rows = {
        for (final item in ChainSource.values)
          tester.getTopLeft(_key('exit-source-${item.wire}')).dy,
      };
      expect(rows, hasLength(2));
      await _tap(tester, 'exit-source-vpn_gate');
      await _tap(tester, 'exit-gate-JP');
      expect(app.activeProfile.vpnGate.country, 'JP');
      expect(engine.lastConnectedProfile?.vpnGate.country, 'JP');
      expect(engine.calls.where((call) => call == 'connect'), hasLength(1));
      expect(app.activeProfile.regionEnabled, isFalse);
      expect(engine.nodeRequests, isEmpty);
      await open();
      await _tap(tester, 'exit-side-warp');
      await _tap(tester, 'exit-default');
      expect(app.activeProfile.chainEnabled, isFalse);
      expect(app.activeProfile.regionEnabled, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Tor country and automatic do not reuse a pinned country', (
    tester,
  ) async {
    final (app, open) = await _open(tester, _Engine());
    await _tap(tester, 'exit-side-chain');
    await _tap(tester, 'exit-source-tor');
    await _tap(tester, 'exit-chain-country-US');
    expect(app.activeProfile.chainExit?.torCountry, 'US');
    await open();
    await _tap(tester, 'exit-auto');
    expect(app.activeProfile.chainExit?.torCountry, isNull);
    expect(app.activeProfile.chainSource, ChainSource.tor);
  });

  testWidgets('Proton uses the least loaded server in the requested country', (
    tester,
  ) async {
    final (app, _) = await _open(tester, _Engine());
    await _tap(tester, 'exit-side-chain');
    await _tap(tester, 'exit-source-proton_vpn');
    await _tap(tester, 'exit-chain-country-JP');
    expect(app.activeProfile.chainExit?.protonServerId, 'jp2');
    expect(app.activeProfile.chainExit?.profileId, 'proton');
  });

  testWidgets('Proton rotation skips repeated server IDs and other countries', (
    tester,
  ) async {
    final engine = _Engine();
    final (app, open) = await _open(tester, engine);
    await _tap(tester, 'exit-side-chain');
    await _tap(tester, 'exit-source-proton_vpn');
    final change = _key('exit-change-node');
    expect(tester.widget<OutlinedButton>(change).onPressed, isNull);
    await _tap(tester, 'exit-chain-country-US');
    await open();
    expect(tester.widget<OutlinedButton>(change).onPressed, isNull);
    await _tap(tester, 'exit-chain-country-JP');
    final initial = app.activeProfile.chainExit!.protonServerId;
    await open();
    await _tap(tester, 'exit-change-node');
    expect(app.activeProfile.chainExit!.protonServerId, 'jp1');
    expect(app.activeProfile.chainExit!.protonServerId, isNot(initial));
    await open();
    await _tap(tester, 'exit-change-node');
    expect(app.activeProfile.chainExit!.protonServerId, initial);
  });

  testWidgets('a new Gate country can start after a failed connection', (
    tester,
  ) async {
    final engine = _Engine();
    await _open(
      tester,
      engine,
      profile: _gateCountry,
      snapshot: const EngineSnapshot(phase: ConnectionPhase.error),
    );
    await _tap(tester, 'exit-gate-KR');
    expect(engine.lastConnectedProfile?.vpnGate.country, 'KR');
    expect(engine.calls, isNot(contains('disconnect')));
  });

  testWidgets('a live Gate change leaves reconnection to the engine', (
    tester,
  ) async {
    final engine = _Engine();
    final (app, _) = await _open(
      tester,
      engine,
      profile: _gateCountry,
      snapshot: const EngineSnapshot(phase: ConnectionPhase.connected),
    );
    await _tap(tester, 'exit-gate-KR');
    expect(app.activeProfile.vpnGate.country, 'KR');
    expect(engine.calls, isNot(contains('disconnect')));
    expect(engine.calls, isNot(contains('connect')));
  });

  testWidgets('a Gate choice waits for a ready account and cleanup', (
    tester,
  ) async {
    for (final pending in [false, true]) {
      final engine = _Engine();
      final (app, _) = await _open(
        tester,
        engine,
        profile: _gateCountry,
        snapshot: EngineSnapshot(pendingCleanup: pending),
      );
      if (!pending) app.profileIdentityStates = {};
      await _tap(tester, 'exit-gate-KR');
      expect(app.activeProfile.vpnGate.country, pending ? 'JP' : 'KR');
      expect(engine.calls, isNot(contains('connect')));
      expect(engine.calls, isNot(contains('disconnect')));
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('VPN Gate changes the IP and prefers fresh local results', (
    tester,
  ) async {
    VpnGateServer node(String id, String ip, String code, {int age = 0}) =>
        VpnGateServer(
          id: id,
          hostname: id,
          ip: ip,
          countryCode: code,
          configSha256: 'hash-$id',
          pool: VpnGatePoolMetadata(
            vpnStatus: VpnGateProbeStatus.verified,
            checkedAt: DateTime.now().subtract(Duration(hours: age)),
          ),
        );
    final active = node('a', '192.0.2.1', 'JP');
    final engine = _Engine()
      ..directory = [
        active,
        node('b', active.ip, 'JP'),
        node('c', '192.0.2.2', 'US'),
        node('d', '192.0.2.3', 'JP', age: 26),
        node('e', '192.0.2.4', 'JP'),
      ];
    final (app, _) = await _open(
      tester,
      engine,
      profile: _gateCountry,
      snapshot: EngineSnapshot(
        vpnGate: VpnGateStatus(stage: 'connected', server: active),
      ),
    );
    await _tap(tester, 'exit-change-node');
    expect(app.activeProfile.vpnGate.serverId, 'e');
    expect(engine.nodeRequests.first.action, 'prepare');
    expect(engine.nodeRequests.last.action, 'release');
  });

  testWidgets('VPN Gate can rotate to an untested same-country alternative', (
    tester,
  ) async {
    const active = VpnGateServer(
      id: 'first',
      hostname: 'first',
      ip: '192.0.2.1',
      configSha256: 'hash-first',
      countryCode: 'JP',
      pool: VpnGatePoolMetadata(),
    );
    final engine = _Engine()
      ..directory = const [
        active,
        VpnGateServer(
          id: 'next',
          hostname: 'next',
          ip: '192.0.2.2',
          configSha256: 'hash-next',
          countryCode: 'JP',
          pool: VpnGatePoolMetadata(),
        ),
      ];
    final (app, _) = await _open(
      tester,
      engine,
      profile: _gateCountry,
      snapshot: EngineSnapshot(
        vpnGate: VpnGateStatus(stage: 'connected', server: active),
      ),
    );
    await _tap(tester, 'exit-change-node');
    expect(app.activeProfile.vpnGate.serverId, 'next');
  });

  testWidgets('custom choices use the configuration name and endpoint', (
    tester,
  ) async {
    final (app, _) = await _open(tester, _Engine());
    await _tap(tester, 'exit-side-chain');
    await _tap(tester, 'exit-source-wireguard_custom');
    expect(find.text(app.strings.get('gate_country')), findsNothing);
    expect(_key('exit-change-node'), findsNothing);
    expect(_key('exit-assign-wg'), findsNothing);
    await tester.enterText(_key('exit-picker-search'), '192.0.2');
    await tester.pumpAndSettle();
    await _tap(tester, 'exit-chain-wg');
    expect(app.activeProfile.chainExit?.profileId, 'wg');
  });

  testWidgets('sources with no profiles offer inline setup', (tester) async {
    await _open(tester, _Engine()..library = const []);
    await _tap(tester, 'exit-side-chain');
    await _tap(tester, 'exit-source-openvpn_custom');
    expect(_key('exit-import-file'), findsOneWidget);
    expect(_key('exit-add-profile'), findsOneWidget);
    await _tap(tester, 'exit-source-socks5_proxy');
    expect(_key('exit-import-file'), findsNothing);
    expect(_key('exit-add-profile'), findsOneWidget);
  });

  testWidgets('a rejected choice says so where it was made', (tester) async {
    final engine = _Engine()..rejection = 'VPN_GATE_SELECTION_STALE';
    final (app, _) = await _open(
      tester,
      engine,
      profile: _gateCountry,
      size: const Size(390, 844),
    );
    await _tap(tester, 'exit-gate-KR');
    expect(app.activeProfile.vpnGate.country, 'JP');
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text(app.strings.get('settings_save_failed')), findsOneWidget);
  });

  testWidgets('another chain in between keeps a configuration as it was set', (
    tester,
  ) async {
    const customized = ChainExitSettings(
      enabled: true,
      source: ChainSource.warpWireguard,
      profileId: 'warp',
      revision: 'r0',
      endpointOverride: ChainEndpoint('198.51.100.9', 500),
    );
    final engine = _Engine()..library = const [_warp, _wireguard];
    final (app, open) = await _open(
      tester,
      engine,
      profile: (profile) => profile.copyWith(chainExit: customized),
    );
    await _tap(tester, 'exit-source-vpn_gate');
    await _tap(tester, 'exit-gate-JP');
    await open();
    await _tap(tester, 'exit-source-wireguard_custom');
    await _tap(tester, 'exit-chain-wg');
    expect(app.rememberedChain('wg'), isNull);
    await open();
    await _tap(tester, 'exit-source-warp_wireguard');
    await _tap(tester, 'exit-chain-warp');
    expect(
      engine.storedProfiles.first.chainExit,
      customized.copyWith(revision: 'r1'),
    );
    // The settings hold it again; removing the endpoint there is final.
    expect(app.rememberedChain('warp'), isNull);
  });

  testWidgets('nothing can be chosen while the connection changes', (
    tester,
  ) async {
    final engine = _Engine();
    await _open(
      tester,
      engine,
      profile: _gateCountry,
      snapshot: const EngineSnapshot(phase: ConnectionPhase.connectingH3),
    );
    expect(_key('exit-picker-locked'), findsOneWidget);
    expect(_key('exit-picker-note'), findsNothing);
    final writes = engine.writes;
    await tester.tap(_key('exit-source-wireguard_custom'), warnIfMissed: false);
    await _reveal(tester, 'exit-gate-KR');
    await tester.tap(_key('exit-gate-KR'));
    await tester.pumpAndSettle();
    expect(engine.writes, writes);
    expect(_tile(tester, 'exit-gate-JP').selected, isTrue);
  });
}
