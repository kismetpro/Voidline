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

import 'app_test.dart' show FakeEngineClient;
import 'ui_workflow_test.dart' show workflowHost;

class _Engine extends FakeEngineClient implements TorWarmupClient {
  final changes = <bool>[];

  @override
  Future<EngineCapabilities> getCapabilities() async =>
      const EngineCapabilities(
        chainTor: true,
        networkSettingsApplication: true,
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

  test('startup warms once and disconnect leaves the helper running', () async {
    final engine = _Engine();
    final app = AppController(engine);
    addTearDown(app.dispose);
    await app.initialize();
    expect(app.torWarmupEnabled, isTrue);
    expect(engine.changes, [true]);
    expect(engine.calls, isNot(contains('connect')));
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

  test('first launch waits for onboarding', () async {
    SharedPreferences.setMockInitialValues({'update_checks_enabled': false});
    final engine = _Engine();
    final app = AppController(engine);
    addTearDown(app.dispose);
    await app.initialize();
    expect(engine.changes, isEmpty);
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

  testWidgets('settings toggle stops Tor and saves the preference', (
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
    final toggle = find.byKey(const ValueKey('settings-tor-warmup'));
    await tester.ensureVisible(toggle);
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
