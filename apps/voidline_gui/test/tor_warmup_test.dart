import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/services/control_codec.dart';
import 'package:voidline/services/desktop_engine_client.dart';
import 'package:voidline/services/desktop_engine_transport.dart';
import 'package:voidline/services/engine_client.dart';
import 'package:voidline/state/app_controller.dart';

import 'settings_navigation.dart';
import 'app_test.dart' show FakeEngineClient;
import 'endpoint_subscriptions_test.dart' show SubscriptionTestEngine;
import 'ui_workflow_test.dart' show workflowHost;

class _Engine extends FakeEngineClient implements TorWarmupClient {
  final changes = <bool>[];
  bool failStop = false;

  @override
  Future<EngineCapabilities> getCapabilities() async =>
      const EngineCapabilities(
        chainTor: true,
        networkSettingsApplication: true,
      );

  @override
  Future<void> setTorWarmup(bool enabled) async {
    changes.add(enabled);
    if (!enabled && failStop) {
      throw const EngineException('ENGINE_UNAVAILABLE', 'fixture');
    }
  }
}

class _SubscriptionEngine extends SubscriptionTestEngine
    implements TorWarmupClient {
  final changes = <bool>[];

  @override
  Future<EngineCapabilities> getCapabilities() async =>
      const EngineCapabilities(
        chainTor: true,
        networkSettingsApplication: true,
        endpointSubscriptions: true,
      );

  @override
  Future<void> setTorWarmup(bool enabled) async {
    changes.add(enabled);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'onboarding_complete': true,
      'update_checks_enabled': false,
    });
  });

  test('startup leaves warmup disabled until it is enabled', () async {
    final engine = _Engine();
    final app = AppController(engine);
    addTearDown(app.dispose);
    await app.initialize();
    expect(app.torWarmupEnabled, isFalse);
    expect(engine.changes, isEmpty);
    expect(engine.calls, isNot(contains('connect')));
    expect(await app.setTorWarmup(true), isTrue);
    expect(engine.changes, [true]);
    await app.disconnect();
    expect(engine.changes, [true]);
    expect(await app.setTorWarmup(false), isTrue);
    expect(engine.changes, [true, false]);

    final next = _Engine();
    final reopened = AppController(next);
    addTearDown(reopened.dispose);
    await reopened.initialize();
    expect(reopened.torWarmupEnabled, isFalse);
    expect(next.changes, isNot(contains(true)));
    expect(await reopened.setTorWarmup(true), isTrue);
    expect(next.changes.last, isTrue);
  });

  test('returning to the window retries an unconfirmed Tor stop', () async {
    final engine = _Engine();
    final app = AppController(engine);
    addTearDown(app.dispose);
    await app.initialize();
    await app.setTorWarmup(true);
    engine.failStop = true;
    await app.setTorWarmup(false);
    await Future<void>.delayed(Duration.zero);
    expect(app.torWarmupEnabled, isFalse);
    expect(engine.changes, [true, false]);
    engine.failStop = false;
    app.setUiVisible(false);
    app.setUiVisible(true);
    await Future<void>.delayed(Duration.zero);
    expect(engine.changes, [true, false, false]);
    app.setUiVisible(false);
    app.setUiVisible(true);
    expect(engine.changes, [true, false, false]);
  });

  test('clearing data restores the disabled default', () async {
    SharedPreferences.setMockInitialValues({
      'onboarding_complete': true,
      'tor_warmup_enabled': true,
      'update_checks_enabled': false,
    });
    final app = AppController(_Engine());
    addTearDown(app.dispose);
    await app.initialize();
    expect(app.torWarmupEnabled, isTrue);

    expect(await app.clearAllData(), isTrue);
    expect(app.torWarmupEnabled, isFalse);
    expect(
      (await SharedPreferences.getInstance()).getBool('tor_warmup_enabled'),
      isNull,
    );
  });

  test('first launch does not warm Tor before free account setup', () async {
    SharedPreferences.setMockInitialValues({'update_checks_enabled': false});
    final engine = _Engine();
    final app = AppController(engine);
    addTearDown(app.dispose);
    await app.initialize();
    expect(engine.changes, isEmpty);
  });

  test('catalogue changes track only the active subscription target', () async {
    final engine = _SubscriptionEngine();
    addTearDown(engine.closeEvents);
    engine.activeSubByTier['free'] = 'sub-free-a';
    final app = AppController(engine);
    addTearDown(app.dispose);
    await app.initialize();
    await app.setTorWarmup(true);
    engine.changes.clear();
    final subscriptions = app.endpointSubscriptions;
    await subscriptions.refresh();
    expect(app.activeProfile.endpointSubscriptionId, 'sub-free-a');
    engine.changes.clear();

    // A passive refresh can arrive without a profile or settings readback.
    engine.subscriptions.first['selected_endpoint_id'] = 'ep-2';
    await subscriptions.refresh();
    expect(engine.changes, [true]);
    engine.subscriptions.first['revision'] = 'rev-2';
    engine.subscriptions.last['selected_endpoint_id'] = 'ep-zt-2';
    await subscriptions.refresh();
    expect(engine.changes, [true]);

    final result = await subscriptions.selectEndpoint(
      subscriptionId: 'sub-free-a',
      endpointId: 'ep-dom',
    );
    expect(result.applied, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(engine.changes, [true, true]);
  });

  test('warmup follows WARP DNS and congestion control changes', () async {
    final engine = _Engine();
    final app = AppController(engine);
    addTearDown(app.dispose);
    await app.initialize();
    await app.setTorWarmup(true);
    var sequence = 0;
    void observe(VoidlineProfile profile) {
      app.networkSettings.accept(
        NetworkSettingsState(
          sourceEpoch: 'warmup',
          sequence: ++sequence,
          sharedNetwork: profile,
        ),
      );
    }

    observe(app.activeProfile.copyWith(mtu: 1400, masqueConnections: 1));
    expect(engine.changes, [true]);
    observe(app.activeProfile.copyWith(dnsIpv4: '1.0.0.1'));
    observe(app.activeProfile.copyWith(dnsIpv6: '2606:4700:4700::1001'));
    observe(
      app.activeProfile.copyWith(
        warpDns: const WarpDnsSettings(
          mode: WarpDnsMode.dot,
          serverName: 'dns.example.com',
        ),
      ),
    );
    observe(
      app.activeProfile.copyWith(
        congestionControl: CongestionControlAlgorithm.cubic,
      ),
    );
    expect(engine.changes, [true, true, true, true, true]);
    final sameDns = app.activeProfile.warpDns.copyWith();
    observe(app.activeProfile.copyWith(warpDns: sameDns));
    expect(engine.changes, hasLength(5));
  });

  test('desktop sends both warmup commands without account data', () async {
    final frames = <Uint8List>[];
    final client = DesktopEngineClient.forTest(
      transport: DesktopEngineTransport.forTest(
        requestIdFactory: () => 'r',
        exchange: (frame) async {
          frames.add(frame.sublist(4));
          final reply = ControlPayloadWriter()
            ..string(1, 'r')
            ..message(10, Uint8List(0));
          return const ControlCodec().frame(reply.takeBytes());
        },
      ),
    );
    addTearDown(client.dispose);
    await client.setTorWarmup(true);
    await client.setTorWarmup(false);
    // Request field 63 must be present even for the default false value.
    expect(frames, [
      [10, 1, 114, 250, 3, 2, 8, 1],
      [10, 1, 114, 250, 3, 0],
    ]);
  });

  testWidgets('settings toggle starts and stops Tor and saves the preference', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final engine = _Engine();
    final app = AppController(engine);
    addTearDown(app.dispose);
    await app.initialize();
    app.section = AppSection.settings;
    await tester.pumpWidget(workflowHost(app));
    await tester.pumpAndSettle();
    await openCategory(tester, 'protection');
    final toggle = find.byKey(const ValueKey('settings-tor-warmup'));
    await tester.ensureVisible(toggle);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(engine.changes, [true]);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(engine.changes, [true, false]);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(
      (await SharedPreferences.getInstance()).getBool('tor_warmup_enabled'),
      isFalse,
    );
  });
}
