import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/models/scenarios.dart';
import 'package:voidline/screens/profiles_screen.dart' show AccountsScreen;
import 'package:voidline/services/control_codec.dart';
import 'package:voidline/services/desktop_engine_client.dart';
import 'package:voidline/services/desktop_engine_transport.dart';
import 'package:voidline/services/engine_client.dart';
import 'package:voidline/services/platform_shell_bridge.dart';
import 'package:voidline/state/app_controller.dart';

import 'app_test.dart' show FakeEngineClient;
import 'scenarios_test.dart' show SceneEngine;
import 'ui_workflow_test.dart' show workflowHost;

class _CleanupEngine extends FakeEngineClient {
  final attempts = <Completer<EngineSnapshot>>[];

  @override
  Future<EngineSnapshot> disconnect() {
    final pending = Completer<EngineSnapshot>();
    attempts.add(pending);
    return pending.future;
  }
}

class _HostingEngine extends _CleanupEngine implements TunnelHostClient {
  final start = Completer<Map<String, Object?>>();
  final stops = <Completer<Map<String, Object?>>>[];

  @override
  Future<Map<String, Object?>> tunnelHostCommand(
    Map<String, Object?> command, {
    String token = '',
    String apiToken = '',
  }) {
    switch (command['action']) {
      case 'start':
        return start.future;
      case 'stop_all':
        final stop = Completer<Map<String, Object?>>();
        stops.add(stop);
        return stop.future;
      default:
        throw StateError('Unexpected host command');
    }
  }
}

class _QueuedWritesEngine extends _CleanupEngine {
  final renames = <Completer<void>>[];
  final operations = <String>[];

  @override
  Future<void> renameProfile(String profileId, String name) async {
    operations.add('rename:$name');
    final pending = Completer<void>();
    renames.add(pending);
    await pending.future;
    await super.renameProfile(profileId, name);
  }

  @override
  Future<EngineSnapshot> disconnect() {
    operations.add('disconnect');
    return super.disconnect();
  }

  @override
  Future<void> updateProxyAuth(
    String profileId, {
    required String username,
    required String password,
    bool confirmed = true,
  }) async {
    operations.add('proxy-auth');
  }
}

class _IdentityWriteEngine extends _CleanupEngine {
  final saved = Completer<void>();

  @override
  Future<void> updateLicenseKey(String profileId, String licenseKey) =>
      saved.future;
}

class _QuitSceneEngine extends SceneEngine {
  final disconnected = Completer<EngineSnapshot>();

  @override
  Future<EngineSnapshot> disconnect() => disconnected.future;
}

const _channel = MethodChannel('io.github.kismetpro.voidline/engine');

Future<Object?> _requestQuit(WidgetTester tester) {
  final reply = Completer<Object?>();
  tester.binding.channelBuffers.push(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(
      const MethodCall('trayCommand', 'disconnectAndExit'),
    ),
    (bytes) {
      try {
        reply.complete(const StandardMethodCodec().decodeEnvelope(bytes!));
      } on Object catch (error, stack) {
        reply.completeError(error, stack);
      }
    },
  );
  return reply.future;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'onboarding_complete': true,
      'update_checks_enabled': false,
    });
  });

  testWidgets(
    'Quit identifies unconfirmed Agent cleanup without acknowledging success',
    (tester) async {
      final engine = _CleanupEngine();
      final app = AppController(engine);
      await app.initialize();
      final bridge = PlatformShellBridge(app);
      addTearDown(() {
        bridge.dispose();
        app.dispose();
      });
      final quitting = _requestQuit(tester);
      await tester.pump();
      engine.attempts.single.completeError(
        const EngineException(
          'MACOS_AGENT_RECOVERY_UNCONFIRMED',
          'private detail',
        ),
      );
      expect(await quitting, {
        'cleanup_complete': false,
        'service_recovery_message': app.strings.get('macos_agent_quit_failed'),
      });
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'Quit waits for cleanup even with a disconnected cached snapshot',
    (tester) async {
      final engine = _CleanupEngine();
      final app = AppController(engine);
      await app.initialize();
      final bridge = PlatformShellBridge(app);
      addTearDown(() {
        bridge.dispose();
        app.dispose();
      });
      expect(app.snapshot.phase, ConnectionPhase.disconnected);
      var completed = false;
      final quitting = _requestQuit(tester).then((value) {
        completed = true;
        return value;
      });
      await tester.pump();
      expect(engine.attempts, hasLength(1));
      expect(completed, isFalse);
      expect(app.connectionActionEnabled, isFalse);
      expect(app.nativeNetworkActionsAllowed, isFalse);
      expect(app.networkShortcutsLocked, isTrue);
      expect(app.busy, isTrue);
      await app.connectOrDisconnect();
      await app.retry();
      expect(engine.calls, isNot(contains('connect')));
      expect(engine.calls, isNot(contains('retry')));
      engine.attempts.single.complete(
        const EngineSnapshot(phase: ConnectionPhase.disconnected),
      );
      expect(await quitting, {'cleanup_complete': true});
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('Quit drains queued account saves before requesting cleanup', (
    tester,
  ) async {
    final engine = _QueuedWritesEngine();
    final app = AppController(engine);
    await app.initialize();
    addTearDown(app.dispose);
    app.renameProfile(app.activeProfileId, 'first');
    app.renameProfile(app.activeProfileId, 'second');
    final quitting = app.disconnectForExit();
    await tester.pump();
    expect(engine.renames, hasLength(1));
    engine.renames.first.complete();
    await tester.pump();
    expect(engine.renames, hasLength(2));
    engine.renames.last.complete();
    await tester.pump();
    expect(engine.attempts, hasLength(1));
    engine.attempts.single.complete(
      const EngineSnapshot(phase: ConnectionPhase.disconnected),
    );
    await quitting;
    expect(engine.operations, ['rename:first', 'rename:second', 'disconnect']);
    expect(engine.storedProfiles.single.name, 'second');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Quit drains proxy credentials queued behind an account save', (
    tester,
  ) async {
    final engine = _QueuedWritesEngine();
    final app = AppController(engine);
    await app.initialize();
    addTearDown(app.dispose);
    app.renameProfile(app.activeProfileId, 'Before Quit');
    final credentials = app.updateProxyAuth(username: 'test', password: 'test');
    final quitting = app.disconnectForExit();
    await tester.pump();
    expect(engine.operations, ['rename:Before Quit']);
    expect(engine.attempts, isEmpty);
    engine.renames.single.complete();
    await tester.pump();
    expect(await credentials, isTrue);
    expect(engine.operations, [
      'rename:Before Quit',
      'proxy-auth',
      'disconnect',
    ]);
    engine.attempts.single.complete(
      const EngineSnapshot(phase: ConnectionPhase.disconnected),
    );
    await quitting;
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Quit fences Save from an already-open account rename dialog', (
    tester,
  ) async {
    final engine = _QueuedWritesEngine();
    final app = AppController(engine);
    await app.initialize();
    final bridge = PlatformShellBridge(app);
    addTearDown(() {
      bridge.dispose();
      app.dispose();
    });
    final originalName = app.activeProfile.name;
    await tester.pumpWidget(
      workflowHost(
        app,
        home: Scaffold(body: AccountsScreen(controller: app)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('profile-menu-${app.activeProfileId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Late rename');

    var quitCompleted = false;
    final quitting = _requestQuit(tester).then((value) {
      quitCompleted = true;
      return value;
    });
    await tester.pump();
    expect(engine.attempts, hasLength(1));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    engine.attempts.single.complete(
      const EngineSnapshot(phase: ConnectionPhase.disconnected),
    );
    await tester.pump();
    try {
      expect(
        quitCompleted && engine.renames.any((save) => !save.isCompleted),
        isFalse,
        reason: 'Native Quit must not acknowledge an outstanding Save.',
      );
      expect(engine.renames, isEmpty);
      expect(app.activeProfile.name, originalName);
      expect(await quitting, {'cleanup_complete': true});
    } finally {
      for (final save in engine.renames) {
        if (!save.isCompleted) save.complete();
      }
      await app.flushProfileWrites();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('failed Quit restores Save in the already-open account dialog', (
    tester,
  ) async {
    final engine = _CleanupEngine();
    final app = AppController(engine);
    await app.initialize();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      workflowHost(
        app,
        home: Scaffold(body: AccountsScreen(controller: app)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('profile-menu-${app.activeProfileId}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Keep my edit');
    final quitting = app.disconnectForExit();
    final denied = expectLater(quitting, throwsA(isA<EngineException>()));
    await tester.pump();
    final saveButton = find.widgetWithText(FilledButton, 'Save');
    expect(tester.widget<FilledButton>(saveButton).onPressed, isNull);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    engine.attempts.single.completeError(
      const EngineException('DISCONNECT_CLEANUP_FAILED', 'Permission denied.'),
    );
    await denied;
    await tester.pump();
    expect(tester.widget<FilledButton>(saveButton).onPressed, isNotNull);
    await tester.tap(saveButton);
    await tester.pumpAndSettle();
    await app.flushProfileWrites();
    expect(engine.storedProfiles.single.name, 'Keep my edit');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'Quit rejects direct account network and scene writes during cleanup',
    (tester) async {
      final engine = _QuitSceneEngine();
      final app = AppController(engine);
      await app.initialize();
      app.setUiVisible(false);
      addTearDown(app.dispose);
      app.addProfile('Other account');
      await app.flushProfileWrites();
      final profiles = app.profiles;
      final active = app.activeProfileId;
      final savedSettings = engine.settingsSequence;
      final quitting = app.disconnectForExit();
      await tester.pump();

      app.renameProfile(active, 'Late rename');
      app.addProfile('Late account');
      app.setActiveProfile(profiles.last.id);
      final deleted = app.deleteProfile(active);
      final networkSaved = await app.saveNetwork(
        profiles.first.copyWith(masqueConnections: 7),
        changedFields: ['masque_connections'],
      );
      final scene = await app.scenarios.save(
        name: 'Late scene',
        boundAccountId: null,
        settings: ScenarioSettings.fromProfile(profiles.first),
      );
      await tester.pump();
      try {
        expect(app.profiles, profiles);
        expect(app.activeProfileId, active);
        expect(deleted, isFalse);
        expect(networkSaved, isFalse);
        expect(engine.settingsSequence, savedSettings);
        expect(scene, isNull);
        expect(engine.sceneCalls.where((c) => c['action'] == 'save'), isEmpty);
      } finally {
        engine.disconnected.complete(
          const EngineSnapshot(phase: ConnectionPhase.disconnected),
        );
        await quitting;
        await app.flushProfileWrites();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'Quit waits for an admitted identity write before final cleanup',
    (tester) async {
      final engine = _IdentityWriteEngine();
      final app = AppController(engine);
      await app.initialize();
      addTearDown(app.dispose);
      final saving = app.updateLicenseKey(app.activeProfileId, 'test-key');
      final quitting = app.disconnectForExit();
      await tester.pump();
      try {
        expect(engine.attempts, isEmpty);
      } finally {
        engine.saved.complete();
        await saving;
        await tester.pump();
        engine.attempts.single.complete(
          const EngineSnapshot(phase: ConnectionPhase.disconnected),
        );
        await quitting;
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'failed cleanup denies Quit and the next Quit retries the Engine',
    (tester) async {
      final engine = _CleanupEngine();
      final app = AppController(engine);
      await app.initialize();
      final bridge = PlatformShellBridge(app);
      addTearDown(() {
        bridge.dispose();
        app.dispose();
      });
      final first = _requestQuit(tester);
      final denied = expectLater(first, throwsA(isA<PlatformException>()));
      await tester.pump();
      engine.attempts.single.completeError(
        const EngineException(
          'DISCONNECT_CLEANUP_FAILED',
          'Permission denied.',
        ),
      );
      await denied;
      expect(app.connectionActionEnabled, isTrue);
      app.renameProfile(app.activeProfileId, 'After failed Quit');
      await app.flushProfileWrites();
      expect(engine.storedProfiles.single.name, 'After failed Quit');
      final second = _requestQuit(tester);
      await tester.pump();
      expect(engine.attempts, hasLength(2));
      engine.attempts.last.complete(
        const EngineSnapshot(phase: ConnectionPhase.disconnected),
      );
      expect(await second, {'cleanup_complete': true});
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'an accepted Disconnect without completed state cannot acknowledge Quit',
    (tester) async {
      final engine = _CleanupEngine();
      final app = AppController(engine);
      await app.initialize();
      final quitting = app.disconnectForExit();
      final denied = expectLater(
        quitting,
        throwsA(
          isA<EngineException>().having(
            (error) => error.code,
            'code',
            'DISCONNECT_CLEANUP_FAILED',
          ),
        ),
      );
      await tester.pump();
      engine.attempts.single.complete(
        const EngineSnapshot(phase: ConnectionPhase.disconnecting),
      );
      await denied;
      app.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  const asyncCleanupPlatforms = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.linux,
  });

  testWidgets(
    'Quit stops an unreported host start before acknowledging idle VPN',
    (tester) async {
      final engine = _HostingEngine();
      final app = AppController(engine);
      addTearDown(app.dispose);
      await app.initialize();
      final bridge = PlatformShellBridge(app);
      addTearDown(bridge.dispose);
      final starting = app.tunnelHostCommand({'action': 'start'});
      expect(app.activeTunnelHosts, 0);
      final quit = _requestQuit(tester);
      await tester.pump();
      expect(engine.stops, hasLength(1));
      expect(app.nativeNetworkActionsAllowed, isFalse);
      await expectLater(
        app.tunnelHostCommand({'action': 'start'}),
        throwsA(isA<EngineException>()),
      );
      engine.stops.single.complete({});
      expect(await quit, {'cleanup_complete': true});
      engine.start.complete({'active': 1});
      await starting;
      expect(app.activeTunnelHosts, 0);
      await app.disconnectForExit();
      expect(engine.stops, hasLength(1));
      expect(engine.attempts, isEmpty);
    },
    variant: asyncCleanupPlatforms,
  );

  testWidgets(
    'a failed Stop All keeps Quit retryable after a lost host Start reply',
    (tester) async {
      final engine = _HostingEngine();
      final app = AppController(engine);
      addTearDown(app.dispose);
      await app.initialize();
      final start = expectLater(
        app.tunnelHostCommand({'action': 'start'}),
        throwsA(isA<EngineException>()),
      );
      engine.start.completeError(const EngineException('TIMEOUT', 'lost'));
      await start;
      final denied = expectLater(
        app.disconnectForExit(),
        throwsA(isA<EngineException>()),
      );
      await tester.pump();
      engine.stops.single.complete({'error': 'TUNNEL_BUSY'});
      await denied;
      expect(app.nativeNetworkActionsAllowed, isTrue);
      final retry = app.disconnectForExit();
      await tester.pump();
      expect(engine.stops, hasLength(2));
      engine.stops.last.complete({});
      await retry;
    },
    variant: asyncCleanupPlatforms,
  );

  const desktopPlatforms = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.macOS,
  });

  for (final retry in [false, true]) {
    final action = retry ? 'retry' : 'connect';
    testWidgets(
      'Quit sends Stop before waiting for a pending $action',
      (tester) async {
        final pending = Completer<EngineSnapshot>();
        final engine = _CleanupEngine()..pendingConnect = pending;
        final app = AppController(engine);
        addTearDown(app.dispose);
        await app.initialize();
        final starting = retry ? app.retry() : app.connectOrDisconnect();
        await tester.pump();
        expect(engine.calls, contains(action));
        final quit = app.disconnectForExit();
        await tester.pump();
        expect(engine.attempts, hasLength(1));
        engine.attempts.single.complete(const EngineSnapshot());
        await tester.pump();
        expect(app.nativeNetworkActionsAllowed, isFalse);
        const connected = EngineSnapshot(phase: ConnectionPhase.connected);
        pending.complete(connected);
        await starting;
        await quit;
        expect(app.snapshot.cleanlyStopped, isTrue);
        expect(engine.attempts, hasLength(1));
      },
      variant: desktopPlatforms,
    );
  }

  testWidgets(
    'Quit rejects a live connection observed after Stop overtook Start',
    (tester) async {
      final pending = Completer<EngineSnapshot>();
      final engine = _CleanupEngine()..pendingConnect = pending;
      final app = AppController(engine);
      addTearDown(app.dispose);
      await app.initialize();
      final starting = app.connectOrDisconnect();
      await tester.pump();
      final denied = expectLater(
        app.disconnectForExit(),
        throwsA(isA<EngineException>()),
      );
      await tester.pump();
      engine.attempts.single.complete(const EngineSnapshot());
      await tester.pump();
      engine.current = const EngineSnapshot(phase: ConnectionPhase.connected);
      pending.complete(engine.current);
      await starting;
      await denied;
      expect(app.snapshot.isConnected, isTrue);
      expect(engine.attempts, hasLength(1));
    },
    variant: desktopPlatforms,
  );

  testWidgets(
    'Quit joins an in-flight Stop and cancels its queued restart',
    (tester) async {
      final engine = _CleanupEngine()
        ..current = const EngineSnapshot(phase: ConnectionPhase.connected);
      final app = AppController(engine);
      addTearDown(app.dispose);
      await app.initialize();
      final stop = app.disconnect();
      await app.connectOrDisconnect();
      expect(app.restartQueued, isTrue);
      final quit = app.disconnectForExit();
      expect(app.restartQueued, isFalse);
      engine.attempts.single.complete(
        const EngineSnapshot(pendingCleanup: true),
      );
      await stop;
      await tester.pump();
      expect(engine.attempts, hasLength(1));
      expect(app.snapshot.pendingCleanup, isTrue);
      engine.current = const EngineSnapshot();
      await tester.pump(const Duration(milliseconds: 150));
      await quit;
      expect(app.snapshot.cleanlyStopped, isTrue);
      expect(engine.calls, isNot(contains('connect')));
    },
    variant: asyncCleanupPlatforms,
  );

  testWidgets(
    'Quit preserves a failed Stop until the user explicitly retries',
    (tester) async {
      final engine = _CleanupEngine()
        ..current = const EngineSnapshot(phase: ConnectionPhase.connected);
      final app = AppController(engine);
      addTearDown(app.dispose);
      await app.initialize();
      final stop = app.disconnect();
      final denied = expectLater(
        app.disconnectForExit(),
        throwsA(isA<EngineException>()),
      );
      engine.attempts.single.complete(
        const EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: 'DISCONNECT_CLEANUP_FAILED',
        ),
      );
      await stop;
      await tester.pump();
      expect(engine.attempts, hasLength(1));
      await denied;
      expect(app.needsDisconnectCleanup, isTrue);
      final retry = app.disconnectForExit();
      await tester.pump();
      expect(engine.attempts, hasLength(2));
      engine.attempts.last.complete(const EngineSnapshot());
      await retry;
    },
    variant: asyncCleanupPlatforms,
  );

  testWidgets(
    'Quit retries idle receipts that still report TUN or protection',
    (tester) async {
      final engine = _CleanupEngine()
        ..current = const EngineSnapshot(tunnelInterfacePresent: true);
      final app = AppController(engine);
      addTearDown(app.dispose);
      await app.initialize();
      for (final retained in const [
        EngineSnapshot(tunnelInterfacePresent: true),
        EngineSnapshot(killSwitchState: 'active'),
        EngineSnapshot(killSwitchState: 'error'),
        EngineSnapshot(errorCode: 'DISCONNECT_CLEANUP_FAILED'),
      ]) {
        final denied = expectLater(
          app.disconnectForExit(),
          throwsA(isA<EngineException>()),
        );
        await tester.pump();
        engine.attempts.last.complete(retained);
        await denied;
        expect(app.snapshot, retained);
      }
      final retry = app.disconnectForExit();
      await tester.pump();
      expect(engine.attempts, hasLength(5));
      engine.attempts.last.complete(
        const EngineSnapshot(killSwitchState: 'inactive'),
      );
      await retry;
      await app.disconnectForExit();
      expect(engine.attempts, hasLength(5));
    },
    variant: asyncCleanupPlatforms,
  );

  testWidgets(
    'a delayed idle Stop reply cannot erase a newer cleanup failure',
    (tester) async {
      final engine = _CleanupEngine()
        ..current = const EngineSnapshot(phase: ConnectionPhase.connected);
      final app = AppController(engine);
      addTearDown(app.dispose);
      await app.initialize();
      final denied = expectLater(
        app.disconnectForExit(),
        throwsA(isA<EngineException>()),
      );
      await tester.pump();
      app.snapshot = const EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'DISCONNECT_CLEANUP_FAILED',
        killSwitchState: 'active',
      );
      engine.attempts.single.complete(const EngineSnapshot());
      await denied;
      expect(app.needsDisconnectCleanup, isTrue);
      expect(app.snapshot.killSwitchState, 'active');
      expect(engine.attempts, hasLength(1));
    },
    variant: asyncCleanupPlatforms,
  );

  testWidgets(
    'Quit waits for asynchronous restoration without replaying Stop',
    (tester) async {
      final engine = _CleanupEngine()
        ..current = const EngineSnapshot(phase: ConnectionPhase.connected);
      final app = AppController(engine);
      addTearDown(app.dispose);
      await app.initialize();
      final bridge = PlatformShellBridge(app);
      addTearDown(bridge.dispose);
      var acknowledged = false;
      final quit = _requestQuit(tester).then((reply) {
        acknowledged = true;
        return reply;
      });
      await tester.pump();
      engine.current = const EngineSnapshot(pendingCleanup: true);
      engine.attempts.single.complete(
        const EngineSnapshot(phase: ConnectionPhase.disconnecting),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(acknowledged, isFalse);
      expect(app.snapshot.pendingCleanup, isTrue);
      engine.current = const EngineSnapshot();
      await tester.pump(const Duration(milliseconds: 150));
      expect(await quit, {'cleanup_complete': true});
      expect(engine.attempts, hasLength(1));
    },
    variant: asyncCleanupPlatforms,
  );

  testWidgets(
    'Quit does not acknowledge a failed or unconfirmed desktop Stop',
    (tester) async {
      final engine = _CleanupEngine()
        ..current = const EngineSnapshot(phase: ConnectionPhase.connected);
      final app = AppController(engine);
      addTearDown(app.dispose);
      await app.initialize();
      final failure = expectLater(
        app.disconnectForExit(),
        throwsA(isA<EngineException>()),
      );
      await tester.pump();
      engine.attempts.single.completeError(
        const EngineException('DISCONNECT_CLEANUP_UNCONFIRMED', 'private'),
      );
      await failure;
      expect(app.lastError, app.strings.get('disconnect_cleanup_failed'));
      final denied = expectLater(
        app.disconnectForExit(),
        throwsA(isA<EngineException>()),
      );
      await tester.pump();
      engine.attempts.last.complete(
        const EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: 'DISCONNECT_CLEANUP_FAILED',
        ),
      );
      await denied;
      expect(app.needsDisconnectCleanup, isTrue);
      expect(app.connectionActionEnabled, isTrue);
    },
    variant: asyncCleanupPlatforms,
  );

  testWidgets('an empty RPC reply cannot manufacture a cleanup confirmation', (
    tester,
  ) async {
    final client = DesktopEngineClient.forTest(
      transport: DesktopEngineTransport.forTest(
        requestIdFactory: () => 'quit',
        exchange: (_) async => const ControlCodec().frame(
          (ControlPayloadWriter()..string(1, 'quit')).takeBytes(),
        ),
      ),
    );
    addTearDown(client.dispose);
    await expectLater(
      client.snapshot(),
      throwsA(
        isA<EngineException>().having(
          (error) => error.code,
          'code',
          'ENGINE_IPC_INVALID_RESPONSE',
        ),
      ),
    );
    await expectLater(
      client.disconnect(),
      throwsA(
        isA<EngineException>().having(
          (error) => error.code,
          'code',
          'DISCONNECT_CLEANUP_UNCONFIRMED',
        ),
      ),
    );
  });

  testWidgets(
    'menu connection actions respect busy state and retain startup cancellation',
    (tester) async {
      final engine = _CleanupEngine();
      final app = AppController(engine);
      await app.initialize();
      app.busy = true;
      expect(app.connectionActionEnabled, isFalse);
      await app.connectOrDisconnect();
      expect(engine.attempts, isEmpty);
      expect(engine.calls, isNot(contains('connect')));

      app.snapshot = const EngineSnapshot(phase: ConnectionPhase.preparing);
      expect(app.connectionActionEnabled, isTrue);
      final cancelling = app.connectOrDisconnect();
      await tester.pump();
      expect(engine.attempts, hasLength(1));
      // The menu is immediately available again, but neither toggling the
      // desired state nor cancelling it may race the native stop receipt.
      expect(app.connectionActionEnabled, isTrue);
      expect(app.connectionActionDisconnects, isFalse);
      await app.connectOrDisconnect();
      expect(app.connectionActionDisconnects, isTrue);
      await app.disconnect();
      expect(app.restartQueued, isFalse);
      expect(engine.attempts, hasLength(1));
      expect(engine.calls, isNot(contains('connect')));
      engine.attempts.single.complete(
        const EngineSnapshot(phase: ConnectionPhase.disconnected),
      );
      await cancelling;
      expect(engine.calls, isNot(contains('connect')));
      app.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
