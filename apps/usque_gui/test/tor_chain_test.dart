import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usque/models/app_models.dart';
import 'package:usque/services/control_codec.dart';
import 'package:usque/state/app_controller.dart';
import 'package:usque/state/exit_region_sources.dart';

import 'chain_proxy_test.dart' show ChainEngine, hostChain;
import 'congestion_control_test.dart' show codec, decodeProfile;

void main() {
  test('Tor country and capability round-trip through appended fields', () {
    final profile = UsqueProfile.defaultProfile().copyWith(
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
    await tester.tap(find.byKey(const ValueKey('tor-country')));
    await tester.pumpAndSettle();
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
