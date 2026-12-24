import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:usque/models/app_models.dart';
import 'package:usque/screens/chain_proxy_tab.dart';
import 'package:usque/state/app_controller.dart';

import 'chain_proxy_test.dart' show ChainEngine, imported;
import 'ui_workflow_test.dart' show workflowHost;
import 'vpngate_test.dart' show server;

const _homeTunnel = ChainProfileSummary(
  id: 'home',
  revision: 'r2',
  editRevision: 'e2',
  name: 'Home tunnel',
  protocol: 'wireguard',
  source: ChainSource.wireguardCustom,
  host: 'home.example',
  port: 51820,
);

const _officeOpenVpn = ChainProfileSummary(
  id: 'ovpn',
  revision: 'r3',
  editRevision: 'e3',
  name: 'Office OpenVPN',
  protocol: 'openvpn_tcp',
  source: ChainSource.openvpnCustom,
  host: 'vpn.example',
  port: 443,
);

Future<AppController> _hostTab(
  WidgetTester tester,
  ChainEngine engine, {
  ChainExitSettings? exit,
  VpnGateSettings? gate,
  ValueChanged<ChainSource>? onManage,
  Size size = const Size(1100, 1000),
  double scale = 1,
}) async {
  SharedPreferences.setMockInitialValues({'update_checks_enabled': false});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  engine.legacyProfilesImported = true;
  engine.storedProfiles[0] = engine.storedProfiles[0].copyWith(
    chainExit: exit ?? const ChainExitSettings(enabled: false),
    vpnGate: gate,
  );
  final app = AppController(engine);
  await app.initialize();
  app
    ..localePreference = LocalePreference.english
    ..section = AppSection.proxy;
  addTearDown(app.dispose);
  await tester.pumpWidget(
    workflowHost(
      app,
      scale: scale,
      home: ChainProxyTabScreen(controller: app, onManage: onManage),
    ),
  );
  await tester.pumpAndSettle();
  return app;
}

void main() {
  testWidgets('choosing a server selects and enables the chain in one tap', (
    tester,
  ) async {
    final engine = ChainEngine()..library = [imported, _homeTunnel];
    final app = await _hostTab(
      tester,
      engine,
      exit: const ChainExitSettings(
        enabled: false,
        source: ChainSource.wireguardCustom,
      ),
    );
    expect(find.byKey(const ValueKey('chain-tab-library')), findsOneWidget);
    expect(find.text('Office tunnel'), findsOneWidget);
    expect(find.text('Home tunnel'), findsOneWidget);

    await tester.tap(
      find.byKey(ValueKey('chain-tab-profile-${imported.id}')),
    );
    await tester.pumpAndSettle();
    expect(app.activeProfile.chainExit?.profileId, imported.id);
    expect(app.activeProfile.chainExit?.enabled, isTrue);
    expect(engine.saves, 1);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('chain-tab-current'))).data,
      'Office tunnel',
    );
    expect(find.text('Enabled · not connected'), findsOneWidget);

    final toggle = find.byKey(const ValueKey('chain-tab-toggle'));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(app.activeProfile.chainExit?.enabled, isFalse);
    expect(engine.saves, 2);
    expect(find.text('Not enabled'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(app.activeProfile.chainExit?.enabled, isTrue);
    expect(engine.saves, 3);
  });

  testWidgets('changing the exit source then picking a server applies both', (
    tester,
  ) async {
    final engine = ChainEngine()
      ..library = [imported, _homeTunnel, _officeOpenVpn];
    final app = await _hostTab(
      tester,
      engine,
      exit: ChainExitSettings(
        enabled: true,
        source: ChainSource.wireguardCustom,
        profileId: imported.id,
        revision: imported.revision,
      ),
    );
    expect(find.text('Office tunnel'), findsNWidgets(2));
    await tester.tap(
      find.byKey(const ValueKey('chain-mode-openvpn_custom')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Office OpenVPN'), findsOneWidget);
    expect(
      find.byKey(ValueKey('chain-tab-profile-${imported.id}')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey('chain-tab-profile-ovpn')),
    );
    await tester.pumpAndSettle();
    expect(app.activeProfile.chainSource, ChainSource.openvpnCustom);
    expect(app.activeProfile.chainExit?.profileId, 'ovpn');
    expect(app.activeProfile.chainExit?.enabled, isTrue);
    expect(engine.saves, 1);
  });

  testWidgets('VPN Gate server choice prepares the node before saving', (
    tester,
  ) async {
    final engine = ChainEngine();
    final app = await _hostTab(
      tester,
      engine,
      exit: const ChainExitSettings(
        enabled: false,
        source: ChainSource.vpnGate,
      ),
    );
    final row = find.byKey(ValueKey('chain-tab-gate-${server.id}'));
    expect(row, findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(
      engine.nodeRequests.any(
        (request) =>
            request.action == 'prepare' && request.serverId == server.id,
      ),
      isTrue,
    );
    expect(engine.saves, 1);
    expect(app.activeProfile.chainSource, ChainSource.vpnGate);
    expect(app.activeProfile.chainEnabled, isTrue);
    expect(app.activeProfile.vpnGate.serverId, server.id);
    expect(app.activeProfile.vpnGate.enabled, isTrue);
  });

  testWidgets('manage opens the full editor for the viewed source', (
    tester,
  ) async {
    ChainSource? managed;
    final engine = ChainEngine()..library = [imported];
    await _hostTab(
      tester,
      engine,
      exit: const ChainExitSettings(
        enabled: false,
        source: ChainSource.wireguardCustom,
      ),
      onManage: (source) => managed = source,
    );
    await tester.tap(find.byKey(const ValueKey('chain-tab-manage')));
    await tester.pumpAndSettle();
    expect(managed, ChainSource.wireguardCustom);
  });

  testWidgets('quick switcher stays usable at 200 percent text', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final engine = ChainEngine()..library = [imported];
      await _hostTab(
        tester,
        engine,
        exit: const ChainExitSettings(
          enabled: false,
          source: ChainSource.wireguardCustom,
        ),
        size: const Size(375, 900),
        scale: 2,
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('chain-tab-hero')), findsOneWidget);
      expect(find.byKey(const ValueKey('chain-mode-wireguard_custom')), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
