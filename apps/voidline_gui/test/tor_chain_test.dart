import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/services/control_codec.dart';
import 'package:voidline/state/app_controller.dart';
import 'package:voidline/state/exit_region_sources.dart';
import 'package:voidline/widgets/chain_source_picker.dart';

import 'chain_proxy_test.dart' show ChainEngine, hostChain;
import 'congestion_control_test.dart' show codec, decodeProfile;
import 'ui_workflow_test.dart' show workflowHost;

void main() {
  test('Android capability map exposes Tor exits to the Flutter UI', () {
    final capabilities = EngineCapabilities.fromMap({'chain_tor': true});
    expect(capabilities.chainTor, isTrue);
    expect(ChainSourcePicker.available(capabilities, ChainSource.tor), isTrue);
    expect(
      ChainSourcePicker.available(const EngineCapabilities(), ChainSource.tor),
      isFalse,
    );
  });

  testWidgets('WARP region helper picker offers Tor once supported', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final app = AppController(ChainEngine())
      ..engineCapabilities = const EngineCapabilities(chainTor: true);
    addTearDown(app.dispose);
    ChainSource? chosen;
    await tester.pumpWidget(
      workflowHost(
        app,
        home: Scaffold(
          body: ChainSourcePicker(
            controller: app,
            source: ChainSource.vpnGate,
            regionHelper: true,
            onChanged: (source) => chosen = source,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chain-source-tor')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('chain-source-tor')));
    await tester.tap(find.byKey(const ValueKey('chain-source-tor')));
    await tester.pumpAndSettle();
    expect(chosen, ChainSource.tor);
  });

  test('Smart helper source round-trips through profile IPC', () {
    final profile = VoidlineProfile.defaultProfile().copyWith(
      exitRegion: const ExitRegionSettings(country: 'JP', helperSource: 'tor'),
    );
    final decoded = decodeProfile(codec.encodeProfile(profile));
    expect(decoded.exitRegion, profile.exitRegion);
    expect(decoded.exitRegion?.helperSource, 'tor');
    expect(
      () => ExitRegionSettings.fromMap({
        'country': 'JP',
        'helper_source': 'tor',
        'custom': const ChainExitSettings(
          enabled: true,
          source: ChainSource.tor,
        ).toMap(),
      }),
      throwsFormatException,
    );
  });

  test('Tor country and capability round-trip through appended fields', () {
    final profile = VoidlineProfile.defaultProfile().copyWith(
      chainExit: const ChainExitSettings(
        enabled: true,
        source: ChainSource.tor,
        torCountry: 'JP',
      ),
    );
    final decoded = decodeProfile(codec.encodeProfile(profile));
    expect(decoded.chainExit, profile.chainExit);
    expect(decoded.chainExit?.source, ChainSource.tor);
    expect(decoded.chainExit?.torCountry, 'JP');

    final body = ControlPayloadWriter()
      ..string(1, 'tor-cap')
      ..message(15, (ControlPayloadWriter()..boolean(75, true)).takeBytes());
    expect(
      codec
          .decodeResponse(codec.frame(body.takeBytes()), 'tor-cap')
          .capabilities!
          .chainTor,
      isTrue,
    );
  });

  testWidgets('choosing a Tor country saves the managed chain exit', (
    tester,
  ) async {
    final engine = ChainEngine();
    final app = await hostChain(
      tester,
      engine,
      source: ChainSource.tor,
      chainEnabled: true,
    );
    await tester.enterText(
      find.byKey(const ValueKey('tor-country-search')),
      'Japan',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tor-country-JP')));
    await tester.pumpAndSettle();
    expect(engine.saves, 1);
    expect(engine.fields, containsAll(['vpn_gate', 'chain_exit']));
    expect(app.activeProfile.chainExit?.source, ChainSource.tor);
    expect(app.activeProfile.chainExit?.enabled, isTrue);
    expect(app.activeProfile.chainExit?.torCountry, 'JP');
    expect(app.activeProfile.chainExit?.profileId, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tor contributes countries to the Smart helper inventory', (
    tester,
  ) async {
    final app = AppController(ChainEngine())
      ..engineCapabilities = const EngineCapabilities(chainTor: true);
    addTearDown(app.dispose);
    final sources = ExitRegionSources(app, app.activeProfile.id);
    addTearDown(sources.dispose);
    expect(sources.ready, isTrue);
    expect(sources.totals()['JP'], greaterThanOrEqualTo(1));
    expect(sources.sourcesFor('JP'), contains('Tor'));
  });
}
