import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voidline/core/app_strings.dart';
import 'package:voidline/core/connection_presentation.dart';
import 'package:voidline/core/user_facing_errors.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/screens/home_screen.dart';
import 'package:voidline/services/engine_client.dart';
import 'package:voidline/services/platform_shell_bridge.dart';
import 'package:voidline/state/app_controller.dart';
import 'package:voidline/ui/voidline_theme.dart';
import 'package:voidline/widgets/connection_ring.dart';

import 'app_test.dart' show FakeEngineClient;

class _RecoveryControlsEngine extends FakeEngineClient {
  final StreamController<EngineSnapshotEvent> events =
      StreamController<EngineSnapshotEvent>.broadcast();
  Completer<EngineSnapshot>? pendingRetry;
  Completer<EngineSnapshot>? pendingDisconnect;
  Completer<void>? saveBlocker;
  Object? disconnectError;
  Object? forcedRetryError;
  EngineSnapshot? snapshotReply;
  Completer<EngineSnapshot>? pendingSnapshot;
  int disconnectCalls = 0;
  int licenseWrites = 0;
  int retryCalls = 0;
  int statusReads = 0;

  @override
  bool get supportsSnapshotEvents => true;

  @override
  Stream<EngineSnapshotEvent> get snapshotEvents => events.stream;

  @override
  Future<void> updateLicenseKey(String profileId, String licenseKey) async {
    licenseWrites++;
  }

  @override
  Future<void> upsertProfile(VoidlineProfile profile) async {
    final blocker = saveBlocker;
    if (blocker != null) await blocker.future;
    await super.upsertProfile(profile);
  }

  @override
  Future<EngineSnapshot> snapshot() async {
    statusReads++;
    final pending = pendingSnapshot;
    if (pending != null) return pending.future;
    final reply = snapshotReply;
    if (reply != null) return reply;
    return super.snapshot();
  }

  @override
  Future<EngineSnapshot> disconnect() async {
    disconnectCalls += 1;
    final error = disconnectError;
    if (error != null) throw error;
    final pending = pendingDisconnect;
    if (pending != null) return pending.future;
    return const EngineSnapshot(phase: ConnectionPhase.disconnected);
  }

  @override
  Future<EngineSnapshot> retry() async {
    retryCalls += 1;
    final error = forcedRetryError;
    if (error != null) throw error;
    final pending = pendingRetry;
    if (pending != null) return pending.future;
    return super.retry();
  }

  void emit(EngineSnapshot snapshot) =>
      events.add(EngineSnapshotEvent(snapshot: snapshot));

  Future<AppController> openController() async {
    final app = AppController(this);
    addTearDown(() async {
      app.dispose();
      final save = saveBlocker;
      if (save != null && !save.isCompleted) save.complete();
      for (final pending in [
        pendingConnect,
        pendingRetry,
        pendingDisconnect,
        pendingSnapshot,
      ]) {
        if (pending != null && !pending.isCompleted) {
          pending.complete(
            const EngineSnapshot(phase: ConnectionPhase.disconnected),
          );
        }
      }
      await events.close();
    });
    await app.initialize();
    return app;
  }
}

Future<void> _pumpHome(WidgetTester tester, AppController app) =>
    tester.pumpWidget(
      MaterialApp(
        theme: VoidlineTheme.light(),
        home: HomeScreen(controller: app),
      ),
    );

const _trayChannel = MethodChannel('io.github.kismetpro.voidline/engine');

List<Map<Object?, Object?>> _attachTray(AppController app) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final updates = <Map<Object?, Object?>>[];
  messenger.setMockMethodCallHandler(_trayChannel, (call) async {
    if (call.method == 'updateTrayState') {
      updates.add(Map<Object?, Object?>.from(call.arguments as Map));
    }
    return null;
  });
  final bridge = PlatformShellBridge(app);
  addTearDown(() {
    bridge.dispose();
    messenger.setMockMethodCallHandler(_trayChannel, null);
  });
  return updates;
}

Future<void> _trayCommand(String command) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  return messenger.handlePlatformMessage(
    _trayChannel.name,
    const StandardMethodCodec().encodeMethodCall(
      MethodCall('trayCommand', command),
    ),
    (_) {},
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'onboarding_complete': true,
    });
  });

  testWidgets(
    'home exposes Disconnect when error retains active Kill Switch, except when recovery is blocked',
    (tester) async {
      final engine = _RecoveryControlsEngine();
      final controller = await engine.openController();

      await _pumpHome(tester, controller);

      engine.emit(
        const EngineSnapshot(
          phase: ConnectionPhase.error,
          killSwitchState: 'active',
          errorCode: 'ENDPOINT_UNREACHABLE',
          warning: 'network error',
        ),
      );
      await tester.pumpAndSettle();

      final disconnectButton = find.byKey(
        const ValueKey('home-error-disconnect'),
      );
      expect(disconnectButton, findsOneWidget);
      await tester.tap(disconnectButton);
      await tester.pumpAndSettle();
      expect(engine.disconnectCalls, 1);
      expect(controller.snapshot.phase, ConnectionPhase.disconnected);

      // Recovery-blocked state keeps the disconnect button hidden.
      engine.emit(
        const EngineSnapshot(
          phase: ConnectionPhase.error,
          killSwitchState: 'active',
          errorCode: 'WINDOWS_RECOVERY_BLOCKED',
          warning: 'blocked',
        ),
      );
      await tester.pumpAndSettle();
      expect(disconnectButton, findsNothing);
    },
  );

  test(
    'disconnect failure preserves Kill Switch, Lockdown and Always-on state',
    () async {
      final engine = _RecoveryControlsEngine()
        ..disconnectError = const EngineException(
          'DISCONNECT_CLEANUP_FAILED',
          'cleanup failed',
        );
      final controller = await engine.openController();

      controller.snapshot = const EngineSnapshot(
        phase: ConnectionPhase.connected,
        killSwitchState: 'active',
        platformLockdown: true,
        alwaysOn: true,
      );

      await controller.disconnect();
      expect(controller.snapshot.phase, ConnectionPhase.error);
      expect(controller.snapshot.killSwitchState, 'active');
      expect(controller.snapshot.platformLockdown, isTrue);
      expect(controller.snapshot.alwaysOn, isTrue);
      expect(controller.canDisconnectProtectedError, isTrue);
    },
  );

  testWidgets(
    'cancel while reconnecting disconnects directly without opening identity dialog',
    (tester) async {
      final engine = _RecoveryControlsEngine()
        ..storedIdentityStatuses = <String, ProfileIdentityStatus>{
          VoidlineProfile.defaultProfileId: const ProfileIdentityStatus(
            state: ProfileIdentityState.missing,
          ),
        };
      final controller = await engine.openController();

      controller.snapshot = const EngineSnapshot(
        phase: ConnectionPhase.reconnecting,
      );
      await _pumpHome(tester, controller);
      await tester.pump();

      await tester.tap(find.byType(ConnectionRing));
      await tester.pumpAndSettle();
      expect(engine.disconnectCalls, 1);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  test(
    'retry from error stays cancellable while waiting and preserves protection state',
    () async {
      final pending = Completer<EngineSnapshot>();
      final engine = _RecoveryControlsEngine()..pendingRetry = pending;
      final controller = await engine.openController();

      controller.snapshot = const EngineSnapshot(
        phase: ConnectionPhase.error,
        killSwitchState: 'active',
        platformLockdown: true,
        alwaysOn: true,
        errorCode: 'ENDPOINT_UNREACHABLE',
        warning: 'unreachable',
      );

      final retryFuture = controller.retry();
      await Future<void>.delayed(Duration.zero);

      expect(controller.snapshot.phase, ConnectionPhase.preparing);
      expect(controller.snapshot.killSwitchState, 'active');
      expect(controller.snapshot.platformLockdown, isTrue);
      expect(controller.snapshot.alwaysOn, isTrue);
      expect(controller.connectionActionEnabled, isTrue);

      await controller.connectOrDisconnect();
      expect(engine.disconnectCalls, 1);
      expect(controller.snapshot.phase, ConnectionPhase.disconnected);

      pending.complete(const EngineSnapshot(phase: ConnectionPhase.connected));
      await retryFuture;
      expect(controller.snapshot.phase, ConnectionPhase.disconnected);
    },
  );

  test(
    'dismissed connection error stays hidden across identical 1s snapshot events and returns on new errors',
    () async {
      final engine = _RecoveryControlsEngine();
      final controller = await engine.openController();

      const firstError = EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'ENDPOINT_UNREACHABLE',
        warning: 'endpoint unreachable',
      );
      engine.emit(firstError);
      await Future<void>.delayed(Duration.zero);
      expect(controller.lastError, isNotNull);

      controller.clearError();
      expect(controller.lastError, isNull);

      // Identical periodic event and an event with only a fresh quality sample
      // timestamp must not resurrect the dismissed banner.
      engine.emit(firstError);
      engine.emit(
        EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: 'ENDPOINT_UNREACHABLE',
          warning: 'endpoint unreachable',
          networkQuality: NetworkQualitySnapshot(
            sampledAt: DateTime.utc(2026, 11, 22, 12, 0, 1),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.lastError, isNull);

      // A different error surfaces again.
      engine.emit(
        const EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: 'AUTHENTICATION_FAILED',
          warning: 'auth failed',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        controller.lastError,
        controller.strings.get('diag_fix_refresh_or_replace_identity'),
      );
    },
  );

  test(
    'killSwitchStatusKey, error code mapping, and disconnecting presentation match contracts',
    () {
      final strings = AppStrings(LocalePreference.english);
      final expected = strings.get('diag_fix_refresh_or_replace_identity');
      for (final code in const <String>[
        'AUTHENTICATION_FAILED',
        'AUTHENTICATIONFAILED',
        'INVALID_STORED_IDENTITY',
        'MISSING_CREDENTIAL',
        'MISSINGCREDENTIAL',
      ]) {
        expect(userFacingFailure(strings, code: code), expected, reason: code);
      }

      final proxyOnly = VoidlineProfile.defaultProfile().copyWith(
        killSwitch: false,
        frontends: const FrontendSettings(
          tunnel: false,
          socks5: true,
          http: true,
        ),
      );
      expect(
        killSwitchStatusKey(
          profile: proxyOnly,
          snapshot: const EngineSnapshot(
            phase: ConnectionPhase.error,
            killSwitchState: 'active',
          ),
        ),
        'ks_active',
      );
      expect(
        killSwitchStatusKey(
          profile: proxyOnly,
          snapshot: const EngineSnapshot(
            phase: ConnectionPhase.error,
            killSwitchState: 'error',
          ),
        ),
        'ks_error',
      );
      expect(
        ConnectionPresentation.of(ConnectionPhase.disconnecting).actionKey,
        'disconnecting',
      );
    },
  );

  testWidgets(
    'retry stays cancellable when a stale error event arrives during pending profile save',
    (tester) async {
      final saveBlocker = Completer<void>();
      final engine = _RecoveryControlsEngine()..saveBlocker = saveBlocker;
      final controller = await engine.openController();

      await _pumpHome(tester, controller);
      const staleError = EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'ENDPOINT_UNREACHABLE',
        warning: 'stale error',
      );
      engine.emit(staleError);
      await tester.pumpAndSettle();

      // Queue a slow profile write, then start retry.
      controller.updateProfile(controller.activeProfile.copyWith(mtu: 1320));
      final retryFuture = controller.retry();
      await tester.pump();

      // A stale 1s error snapshot arrives before the write finishes.
      engine.emit(staleError);
      await tester.pump();
      expect(controller.connectionActionEnabled, isTrue);
      expect(find.text('Cancel'), findsOneWidget);

      await tester.tap(find.byType(ConnectionRing));
      await tester.pump();
      expect(engine.disconnectCalls, 1);

      saveBlocker.complete();
      await retryFuture;
      await tester.pumpAndSettle();
      expect(engine.retryCalls, 0);
    },
  );

  testWidgets(
    'home exposes Disconnect when error retains an Android TUN interface even with Kill Switch inactive',
    (tester) async {
      final engine = _RecoveryControlsEngine();
      final controller = await engine.openController();

      await _pumpHome(tester, controller);

      final retainedTunError = EngineSnapshot.fromMap(const <Object?, Object?>{
        'phase': 'error',
        'kill_switch_state': 'inactive',
        'tun_interface_present': true,
        'error_code': 'ENDPOINT_UNREACHABLE',
        'warning': 'error while holding tun',
      });
      engine.emit(retainedTunError);
      await tester.pumpAndSettle();

      expect(controller.canDisconnectProtectedError, isTrue);
      final disconnectButton = find.byKey(
        const ValueKey('home-error-disconnect'),
      );
      expect(disconnectButton, findsOneWidget);
      await tester.tap(disconnectButton);
      await tester.pumpAndSettle();
      expect(engine.disconnectCalls, 1);
    },
  );

  for (final error in const [
    EngineException('VPN_PERMISSION_DENIED', 'denied'),
    EngineException('PROFILE_STORE_FAILED', 'Could not read saved account'),
    EngineException('VPN_PERMISSION_LAUNCH_FAILED', 'permission precheck'),
    EngineException('VPN_PERMISSION_IN_PROGRESS', 'permission precheck'),
  ]) {
    test(
      'Android retry preserves the running proxy after ${error.code}',
      () async {
        const running = EngineSnapshot(
          phase: ConnectionPhase.connected,
          transport: 'h3',
        );
        final engine = _RecoveryControlsEngine()
          ..forcedRetryError = error
          ..snapshotReply = running;
        final app = await engine.openController();
        final denied = error.code == 'VPN_PERMISSION_DENIED';
        app.snapshot = denied
            ? const EngineSnapshot(
                phase: ConnectionPhase.degraded,
                transport: 'h3',
              )
            : running;

        await app.retry();
        await Future<void>.delayed(Duration.zero);
        expect(app.snapshot, running);
        expect(app.lastError, denied ? isNull : isNotNull);
      },
    );
  }
  test(
    'dismissing error A then receiving error B and returning to error A shows error A',
    () async {
      final engine = _RecoveryControlsEngine();
      final controller = await engine.openController();

      const errorA = EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'AUTHENTICATION_FAILED',
        warning: 'auth failed',
      );
      const errorB = EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'WINDOWS_RECOVERY_FAILED',
        warning: 'recovery failed',
      );
      engine.emit(errorA);
      await Future<void>.delayed(Duration.zero);
      final expectedA = controller.lastError;
      expect(expectedA, isNotNull);

      controller.clearError();
      expect(controller.lastError, isNull);

      engine.emit(errorB);
      await Future<void>.delayed(Duration.zero);
      expect(controller.lastError, isNot(expectedA));

      engine.emit(errorA);
      await Future<void>.delayed(Duration.zero);
      expect(controller.lastError, expectedA);
    },
  );

  for (final code in [
    'DISCONNECT_CLEANUP_UNCONFIRMED',
    'NATIVE_STOP_UNCONFIRMED',
  ]) {
    test('Android retries only disconnect after $code', () async {
      final engine = _RecoveryControlsEngine();
      final app = await engine.openController();
      engine.emit(
        EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: code,
          pendingCleanup: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(app.needsDisconnectCleanup, isTrue);
      expect(app.lastError, app.strings.get('disconnect_cleanup_failed'));
      await app.retry();
      expect(engine.disconnectCalls, 1);
      expect(engine.retryCalls, 0);
      expect(app.snapshot.phase, ConnectionPhase.disconnected);
    });
  }

  for (final (killSwitch, details) in const [
    ('error', 'cleanup failed'),
    ('not_applicable', 'system proxy restore failed'),
  ]) {
    testWidgets('Home retries failed cleanup with Kill Switch $killSwitch', (
      tester,
    ) async {
      final engine = _RecoveryControlsEngine();
      final app = await engine.openController();
      await _pumpHome(tester, app);
      engine.emit(
        EngineSnapshot(
          phase: ConnectionPhase.error,
          killSwitchState: killSwitch,
          errorCode: 'DISCONNECT_CLEANUP_FAILED',
          warning: details,
        ),
      );
      await tester.pumpAndSettle();

      final ring = find.byType(ConnectionRing);
      expect(app.canDisconnectProtectedError, isTrue);
      expect(app.connectionActionDisconnects, isTrue);
      expect(
        tester.widget<ConnectionRing>(ring).actionLabel,
        'Retry disconnecting',
      );
      expect(app.lastError, app.strings.get('disconnect_cleanup_failed'));
      expect(find.byKey(const ValueKey('home-error-disconnect')), findsNothing);
      await tester.tap(ring);
      await tester.pumpAndSettle();
      expect(engine.disconnectCalls, 1);
      expect(engine.retryCalls, 0);

      engine.emit(
        EngineSnapshot(
          phase: ConnectionPhase.error,
          killSwitchState: killSwitch,
          errorCode: 'WINDOWS_RECOVERY_BLOCKED',
          warning: 'recovery blocked',
        ),
      );
      await tester.pumpAndSettle();
      expect(app.canDisconnectProtectedError, isFalse);
      expect(tester.widget<ConnectionRing>(ring).onPressed, isNull);
    });
  }
  test(
    'Android PROFILE_STORE_FAILED during retry preserves an already-running proxy session and reports the error',
    () async {
      final engine = _RecoveryControlsEngine()
        ..forcedRetryError = const EngineException(
          'PROFILE_STORE_FAILED',
          'Could not read saved account',
        )
        ..snapshotReply = const EngineSnapshot(
          phase: ConnectionPhase.connected,
          transport: 'h3',
        );
      final controller = await engine.openController();

      controller.snapshot = const EngineSnapshot(
        phase: ConnectionPhase.connected,
        transport: 'h3',
      );
      await controller.retry();
      await Future<void>.delayed(Duration.zero);

      expect(controller.snapshot.phase, ConnectionPhase.connected);
      expect(controller.lastError, isNotNull);
    },
  );

  testWidgets('delayed tray commands cannot reverse a newer connection', (
    tester,
  ) async {
    final engine = _RecoveryControlsEngine();
    final app = await engine.openController();
    _attachTray(app);
    await _trayCommand('disconnect');
    await tester.pump();
    expect(engine.calls, isNot(contains('connect')));

    app.snapshot = const EngineSnapshot(phase: ConnectionPhase.connected);
    await _trayCommand('connect');
    expect(engine.disconnectCalls, 0);

    app.busy = true;
    await _trayCommand('disconnect');
    expect(engine.disconnectCalls, 0);
    app.busy = false;
    await _trayCommand('disconnect');
    await tester.pump();
    expect(engine.disconnectCalls, 1);
  });

  testWidgets('repeated tray output commands save each change once', (
    tester,
  ) async {
    final profile = VoidlineProfile.defaultProfile();
    final engine = _RecoveryControlsEngine()
      ..legacyProfilesImported = true
      ..storedProfiles = [
        profile.copyWith(
          frontends: profile.frontends.copyWith(tunnel: false, http: true),
          proxy: profile.proxy.copyWith(systemProxy: false),
        ),
      ];
    final app = await engine.openController();
    _attachTray(app);
    for (final command in [
      'enableTunnel',
      'enableSystemProxy',
      'disableSystemProxy',
      'disableTunnel',
    ]) {
      final before = engine.settingsSequence;
      await _trayCommand(command);
      await tester.pump();
      expect(engine.settingsSequence, before + 1);
      await _trayCommand(command);
      await tester.pump();
      expect(engine.settingsSequence, before + 1);
    }
    expect(app.activeProfile.frontends.tunnel, isFalse);
    expect(app.activeProfile.proxy.systemProxy, isFalse);
  });

  testWidgets(
    'tray state and disconnect agree during pending retry even if a stale Disconnected event arrives',
    (tester) async {
      final pending = Completer<EngineSnapshot>();
      final engine = _RecoveryControlsEngine()..pendingRetry = pending;
      final controller = await engine.openController();
      final trayUpdates = _attachTray(controller);

      controller.snapshot = const EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'ENDPOINT_UNREACHABLE',
        warning: 'error',
      );
      final retryFuture = controller.retry();
      await tester.pump();

      // Simulate a stale Disconnected event arriving while retry RPC is in flight.
      engine.emit(const EngineSnapshot(phase: ConnectionPhase.disconnected));
      await tester.pump();

      expect(controller.hasPendingConnectionStart, isTrue);
      expect(controller.connectionActionDisconnects, isTrue);
      expect(trayUpdates, isNotEmpty);
      expect(trayUpdates.last['connected'], isTrue);

      await _trayCommand('disconnect');
      await tester.pump();
      expect(engine.disconnectCalls, 1);

      pending.complete(const EngineSnapshot(phase: ConnectionPhase.preparing));
      await retryFuture;
    },
  );

  for (final reply in const [
    EngineSnapshot(phase: ConnectionPhase.preparing),
    EngineSnapshot(phase: ConnectionPhase.connected, transport: 'h3'),
  ]) {
    test(
      'a late ${reply.phase.name} retry reply preserves the newer terminal error',
      () async {
        final pending = Completer<EngineSnapshot>();
        final engine = _RecoveryControlsEngine()..pendingRetry = pending;
        final app = await engine.openController();
        app.snapshot = const EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: 'ENDPOINT_UNREACHABLE',
          warning: 'initial error',
        );

        final retry = app.retry();
        await Future<void>.delayed(Duration.zero);
        const failure = EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: 'AUTHENTICATION_FAILED',
          warning: 'retry failed',
        );
        engine.emit(failure);
        await Future<void>.delayed(Duration.zero);
        expect(app.snapshot, failure);
        expect(app.lastError, isNotNull);

        engine.snapshotReply = failure;
        pending.complete(reply);
        await retry;
        expect(app.snapshot, failure);
        expect(app.lastError, isNotNull);
      },
    );
  }
  testWidgets(
    'home exposes Disconnect after pure-proxy cleanup failure with killSwitchState=not_applicable',
    (tester) async {
      final engine = _RecoveryControlsEngine();
      final controller = await engine.openController();

      await _pumpHome(tester, controller);

      engine.emit(
        const EngineSnapshot(
          phase: ConnectionPhase.error,
          killSwitchState: 'not_applicable',
          errorCode: 'DISCONNECT_CLEANUP_FAILED',
          warning: 'system proxy restore failed',
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.canDisconnectProtectedError, isTrue);
      expect(controller.connectionActionDisconnects, isTrue);
      final ring = find.byType(ConnectionRing);
      expect(
        tester.widget<ConnectionRing>(ring).actionLabel,
        'Retry disconnecting',
      );
      expect(
        controller.lastError,
        controller.strings.get('disconnect_cleanup_failed'),
      );
      expect(find.byKey(const ValueKey('home-error-disconnect')), findsNothing);
      await tester.tap(ring);
      await tester.pumpAndSettle();
      expect(engine.disconnectCalls, 1);
      expect(engine.retryCalls, 0);
    },
  );

  test(
    'stale Disconnected event during retry does not discard a valid Preparing RPC reply',
    () async {
      final pending = Completer<EngineSnapshot>();
      final engine = _RecoveryControlsEngine()..pendingRetry = pending;
      final controller = await engine.openController();

      controller.snapshot = const EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'ENDPOINT_UNREACHABLE',
        warning: 'error',
      );
      final retryFuture = controller.retry();
      await Future<void>.delayed(Duration.zero);

      engine.emit(const EngineSnapshot(phase: ConnectionPhase.disconnected));
      await Future<void>.delayed(Duration.zero);
      expect(controller.snapshot.phase, ConnectionPhase.preparing);

      engine.snapshotReply = const EngineSnapshot(
        phase: ConnectionPhase.preparing,
      );
      pending.complete(const EngineSnapshot(phase: ConnectionPhase.preparing));
      await retryFuture;
      expect(controller.snapshot.phase, ConnectionPhase.preparing);
      expect(controller.connectionActionDisconnects, isTrue);
    },
  );

  test(
    'late Connected RPC reply does not overwrite a newer terminal Error event',
    () async {
      final pending = Completer<EngineSnapshot>();
      final engine = _RecoveryControlsEngine()..pendingRetry = pending;
      final controller = await engine.openController();

      controller.snapshot = const EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'ENDPOINT_UNREACHABLE',
        warning: 'initial error',
      );
      final retryFuture = controller.retry();
      await Future<void>.delayed(Duration.zero);

      engine.emit(
        const EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: 'AUTHENTICATION_FAILED',
          warning: 'auth failed',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.snapshot.phase, ConnectionPhase.error);
      expect(controller.lastError, isNotNull);

      engine.snapshotReply = controller.snapshot;
      pending.complete(
        const EngineSnapshot(phase: ConnectionPhase.connected, transport: 'h3'),
      );
      await retryFuture;
      expect(controller.snapshot.phase, ConnectionPhase.error);
      expect(controller.snapshot.errorCode, 'AUTHENTICATION_FAILED');
      expect(controller.lastError, isNotNull);
    },
  );

  for (final retry in [false, true]) {
    test(
      'a repeated previous error keeps an accepted ${retry ? 'Retry' : 'Connect'} cancellable',
      () async {
        const previous = EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: 'ENDPOINT_UNREACHABLE',
        );
        const preparing = EngineSnapshot(phase: ConnectionPhase.preparing);
        final pending = Completer<EngineSnapshot>();
        final engine = _RecoveryControlsEngine()..snapshotReply = previous;
        if (retry) {
          engine.pendingRetry = pending;
        } else {
          engine.pendingConnect = pending;
        }
        final app = await engine.openController();
        final start = retry ? app.retry() : app.connectOrDisconnect();
        await Future<void>.delayed(Duration.zero);
        engine.emit(previous);
        await Future<void>.delayed(Duration.zero);
        expect(app.snapshot.phase, ConnectionPhase.preparing);
        engine.snapshotReply = preparing;
        pending.complete(preparing);
        await start;
        expect(app.snapshot.phase, ConnectionPhase.preparing);
        await app.connectOrDisconnect();
        expect(engine.disconnectCalls, 1);
      },
    );
  }

  test(
    'an external stop after handshake progress survives the delayed acknowledgement',
    () async {
      const stopped = EngineSnapshot(phase: ConnectionPhase.disconnected);
      final engine = _RecoveryControlsEngine()
        ..pendingRetry = Completer<EngineSnapshot>();
      final app = await engine.openController();
      final start = app.retry();
      await Future<void>.delayed(Duration.zero);
      engine.emit(const EngineSnapshot(phase: ConnectionPhase.connectingH3));
      engine.emit(stopped);
      await Future<void>.delayed(Duration.zero);
      expect(app.snapshot.phase, ConnectionPhase.disconnected);
      expect(app.hasPendingConnectionStart, isFalse);
      expect(app.connectionActionDisconnects, isFalse);
      expect(app.connectionActionEnabled, isTrue);
      engine.snapshotReply = stopped;
      engine.pendingRetry!.complete(
        const EngineSnapshot(phase: ConnectionPhase.preparing),
      );
      await start;
      expect(app.snapshot.phase, ConnectionPhase.disconnected);
      expect(app.connectionActionDisconnects, isFalse);
    },
  );

  test(
    'an authoritative status read takes part in command reconciliation',
    () async {
      const failure = EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'AUTHENTICATION_FAILED',
      );
      final engine = _RecoveryControlsEngine()
        ..pendingRetry = Completer<EngineSnapshot>();
      final app = await engine.openController();
      final start = app.retry();
      await Future<void>.delayed(Duration.zero);
      engine.snapshotReply = failure;
      await app.refreshSnapshot(silent: true);
      expect(app.snapshot.errorCode, failure.errorCode);
      engine.pendingRetry!.complete(
        const EngineSnapshot(phase: ConnectionPhase.connected),
      );
      await start;
      expect(app.snapshot.errorCode, failure.errorCode);
      expect(app.lastError, isNotNull);
    },
  );

  test(
    'a permission error preserves the latest native observation during readback',
    () async {
      const failure = EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'AUTHENTICATION_FAILED',
      );
      final engine = _RecoveryControlsEngine()
        ..snapshotReply = const EngineSnapshot(phase: ConnectionPhase.connected)
        ..pendingRetry = Completer<EngineSnapshot>();
      final app = await engine.openController();
      final start = app.retry();
      await Future<void>.delayed(Duration.zero);
      engine.emit(failure);
      await Future<void>.delayed(Duration.zero);
      engine.pendingSnapshot = Completer<EngineSnapshot>();
      engine.pendingRetry!.completeError(
        const EngineException('VPN_PERMISSION_LAUNCH_FAILED', 'preflight'),
      );
      await start;
      expect(app.snapshot.errorCode, failure.errorCode);
      expect(
        app.lastError,
        userFacingFailure(app.strings, code: 'VPN_PERMISSION_LAUNCH_FAILED'),
      );
      engine.pendingSnapshot!.complete(failure);
      await Future<void>.delayed(Duration.zero);
      final permissionMessage = userFacingFailure(
        app.strings,
        code: 'VPN_PERMISSION_LAUNCH_FAILED',
      );
      expect(app.lastError, permissionMessage);
      engine.emit(failure);
      await Future<void>.delayed(Duration.zero);
      expect(app.lastError, permissionMessage);
      engine.emit(
        const EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: 'TLS_FINGERPRINT_UNSUPPORTED',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        app.lastError,
        userFacingFailure(app.strings, code: 'TLS_FINGERPRINT_UNSUPPORTED'),
      );
    },
  );

  for (final viaPoll in [false, true]) {
    test(
      'cancelling startup rejects stale failures from ${viaPoll ? 'GetStatus' : 'events'}',
      () async {
        const connecting = EngineSnapshot(phase: ConnectionPhase.connectingH3);
        const failure = EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: 'INVALID_CONNECTION_STATE',
        );
        const disconnected = EngineSnapshot();
        final connectReply = Completer<EngineSnapshot>();
        final disconnectReply = Completer<EngineSnapshot>();
        final engine = _RecoveryControlsEngine()
          ..pendingConnect = connectReply
          ..pendingDisconnect = disconnectReply;
        final app = await engine.openController();
        final start = app.connectOrDisconnect();
        await Future<void>.delayed(Duration.zero);
        expect(engine.calls, contains('connect'));
        engine.emit(connecting);
        await Future<void>.delayed(Duration.zero);
        expect(app.snapshot.phase, ConnectionPhase.connectingH3);

        final stop = app.connectOrDisconnect();
        if (viaPoll) {
          engine.snapshotReply = failure;
          await app.refreshSnapshot(silent: true);
        } else {
          engine.emit(failure);
          await Future<void>.delayed(Duration.zero);
        }
        expect(app.snapshot.phase, ConnectionPhase.disconnecting);
        expect(app.lastError, isNull);
        connectReply.completeError(
          const EngineException('ENGINE_REQUEST_CANCELLED', 'cancelled'),
        );
        engine.snapshotReply = disconnected;
        disconnectReply.complete(disconnected);
        await Future.wait([start, stop]);
        expect(app.snapshot.phase, ConnectionPhase.disconnected);
        expect(app.lastError, isNull);

        engine.pendingConnect = null;
        await app.connectOrDisconnect();
        final connected = app.snapshot;
        expect(connected.isConnected, isTrue);
        engine.pendingSnapshot = Completer<EngineSnapshot>();
        engine.emit(failure);
        await Future<void>.delayed(Duration.zero);
        expect(app.snapshot, connected);
        expect(app.lastError, isNull);
        engine.pendingSnapshot!.complete(connected);
        await Future<void>.delayed(Duration.zero);
        expect(app.snapshot, connected);
        expect(app.lastError, isNull);

        engine.pendingSnapshot = null;
        engine.snapshotReply = failure;
        engine.emit(failure);
        await Future<void>.delayed(Duration.zero);
        expect(app.snapshot, failure);
        expect(app.lastError, app.strings.get('operation_failed'));
      },
    );
  }

  for (final (initialPhase, observedConnected) in [
    (ConnectionPhase.disconnected, false),
    (ConnectionPhase.disconnected, true),
    (ConnectionPhase.error, false),
    (ConnectionPhase.error, true),
  ]) {
    test(
      'a lost reply starting from ${initialPhase.name} clears when Connected is observed ${observedConnected ? 'before' : 'after'} it',
      () async {
        const connected = EngineSnapshot(phase: ConnectionPhase.connected);
        const connecting = EngineSnapshot(phase: ConnectionPhase.connectingH3);
        final reply = Completer<EngineSnapshot>();
        final retrying = initialPhase == ConnectionPhase.error;
        final engine = _RecoveryControlsEngine()
          ..snapshotReply = EngineSnapshot(
            phase: initialPhase,
            errorCode: retrying ? 'AUTHENTICATION_FAILED' : null,
          );
        if (retrying) {
          engine.pendingRetry = reply;
        } else {
          engine.pendingConnect = reply;
        }
        final app = await engine.openController();
        final start = retrying ? app.retry() : app.connectOrDisconnect();
        await Future<void>.delayed(Duration.zero);
        expect(engine.retryCalls, retrying ? 1 : 0);
        expect(engine.calls.contains('connect'), !retrying);
        final observed = observedConnected ? connected : connecting;
        engine.snapshotReply = observed;
        engine.emit(observed);
        await Future<void>.delayed(Duration.zero);
        expect(app.snapshot, observed);

        reply.completeError(
          const EngineException('ENGINE_IPC_TIMEOUT', 'lost reply'),
        );
        await start;
        await Future<void>.delayed(Duration.zero);
        expect(
          app.lastError,
          observedConnected ? isNull : app.strings.get('operation_failed'),
        );

        engine.emit(connected);
        await Future<void>.delayed(Duration.zero);
        expect(app.snapshot, connected);
        expect(app.lastError, isNull);
      },
    );
  }

  for (final (viaPoll, priorPhase) in [
    (false, ConnectionPhase.connected),
    (true, ConnectionPhase.connected),
    (false, ConnectionPhase.connectingH3),
    (true, ConnectionPhase.connectingH3),
  ]) {
    test(
      'Disconnect from ${priorPhase.name} reconciles a late clean receipt with a cleanup failure from ${viaPoll ? 'GetStatus' : 'events'}',
      () async {
        const failure = EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: 'DISCONNECT_CLEANUP_FAILED',
          killSwitchState: 'not_applicable',
        );
        const stopped = EngineSnapshot(phase: ConnectionPhase.disconnected);
        final engine = _RecoveryControlsEngine()
          ..snapshotReply = EngineSnapshot(phase: priorPhase)
          ..pendingDisconnect = Completer<EngineSnapshot>();
        final app = await engine.openController();
        final stop = app.disconnect();
        if (viaPoll) {
          engine.snapshotReply = failure;
          await app.refreshSnapshot(silent: true);
        } else {
          engine.emit(failure);
          await Future<void>.delayed(Duration.zero);
        }
        expect(app.needsDisconnectCleanup, isTrue);
        engine.pendingSnapshot = Completer<EngineSnapshot>();
        engine.pendingDisconnect!.complete(stopped);
        await Future<void>.delayed(Duration.zero);
        expect(app.snapshot.errorCode, failure.errorCode);
        engine.pendingSnapshot!.complete(failure);
        await stop;
        expect(app.needsDisconnectCleanup, isTrue);
        engine.pendingDisconnect = null;
        await app.retry();
        expect(engine.disconnectCalls, 2);
        expect(engine.retryCalls, 0);
        expect(app.snapshot.phase, ConnectionPhase.disconnected);
      },
    );
  }

  testWidgets(
    'a local Stop is rechecked when the final event is missing',
    (tester) async {
      const stopping = EngineSnapshot(phase: ConnectionPhase.disconnecting);
      final engine = _RecoveryControlsEngine()
        ..snapshotReply = const EngineSnapshot(phase: ConnectionPhase.connected)
        ..pendingDisconnect = Completer<EngineSnapshot>();
      final app = await engine.openController();
      final stop = app.disconnect();
      engine.pendingDisconnect!.complete(stopping);
      await stop;
      engine.snapshotReply = stopping;
      engine.events.add(const EngineSnapshotEvent(activeTunnelHosts: 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(app.stoppingLocally, isTrue);
      expect(app.snapshot.phase, ConnectionPhase.disconnecting);

      engine.snapshotReply = const EngineSnapshot();
      await tester.pump(const Duration(milliseconds: 350));
      expect(app.snapshot.phase, ConnectionPhase.disconnected);
      expect(app.stoppingLocally, isFalse);
      expect(engine.disconnectCalls, 1);

      engine.snapshotReply = stopping;
      final reads = engine.statusReads;
      await tester.pump(const Duration(seconds: 1));
      expect(app.snapshot.phase, ConnectionPhase.disconnected);
      expect(engine.statusReads, reads);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
      TargetPlatform.windows,
    }),
  );

  for (final finish in ['clean', 'cancel', 'failure']) {
    testWidgets(
      'a disconnected Stop with cleanup pending retains the restart until $finish',
      (tester) async {
        const pending = EngineSnapshot(pendingCleanup: true);
        final engine = _RecoveryControlsEngine()
          ..snapshotReply = const EngineSnapshot(
            phase: ConnectionPhase.connected,
          )
          ..pendingDisconnect = Completer<EngineSnapshot>();
        final app = await engine.openController();
        final stop = app.disconnect();
        await app.connectOrDisconnect();
        engine.pendingDisconnect!.complete(pending);
        await stop;
        engine.snapshotReply = pending;
        await tester.pump(const Duration(milliseconds: 350));
        expect(app.stoppingLocally, isTrue);
        expect(app.restartQueued, isTrue);
        await app.retry();
        expect(engine.retryCalls, 0);
        expect(engine.calls, isNot(contains('connect')));
        if (finish == 'cancel') await app.connectOrDisconnect();

        engine.snapshotReply = finish == 'failure'
            ? const EngineSnapshot(
                phase: ConnectionPhase.error,
                errorCode: 'DISCONNECT_CLEANUP_FAILED',
              )
            : const EngineSnapshot();
        await tester.pump(const Duration(milliseconds: 350));
        expect(app.stoppingLocally, isFalse);
        expect(app.restartQueued, isFalse);
        expect(app.needsDisconnectCleanup, finish == 'failure');
        expect(engine.disconnectCalls, 1);
        expect(
          engine.calls.where((e) => e == 'connect'),
          hasLength(finish == 'clean' ? 1 : 0),
        );
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.linux,
        TargetPlatform.windows,
      }),
    );
  }

  for (final outcome in ['clean', 'failure', 'read lost', 'newer failure']) {
    testWidgets('identity change waits for Stop cleanup ($outcome)', (
      tester,
    ) async {
      const pending = EngineSnapshot(pendingCleanup: true);
      const failed = EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'DISCONNECT_CLEANUP_FAILED',
      );
      final engine = _RecoveryControlsEngine()
        ..snapshotReply = const EngineSnapshot(phase: ConnectionPhase.connected)
        ..pendingDisconnect = Completer<EngineSnapshot>();
      final app = await engine.openController();
      final save = app.updateLicenseKey(app.activeProfileId, 'test-license');
      engine.pendingDisconnect!.complete(
        const EngineSnapshot(phase: ConnectionPhase.disconnecting),
      );
      await tester.pump();
      expect(app.snapshot.phase, ConnectionPhase.disconnecting);
      engine.snapshotReply = pending;
      await tester.pump(const Duration(milliseconds: 150));
      expect(app.snapshot.pendingCleanup, isTrue);
      expect(engine.licenseWrites, 0);
      expect(engine.calls, isNot(contains('connect')));
      engine.pendingSnapshot = Completer<EngineSnapshot>();
      await tester.pump(const Duration(milliseconds: 150));
      if (outcome == 'newer failure') {
        engine.emit(failed);
        await tester.pump();
      }
      if (outcome == 'read lost') {
        engine.pendingSnapshot!.completeError(TimeoutException('lost status'));
      } else {
        engine.pendingSnapshot!.complete(
          outcome == 'failure' ? failed : const EngineSnapshot(),
        );
      }
      await tester.pump();
      final clean = outcome == 'clean';
      expect(await save, clean);
      expect(engine.licenseWrites, clean ? 1 : 0);
      expect(engine.disconnectCalls, 1);
      expect(
        engine.calls.where((e) => e == 'connect'),
        hasLength(clean ? 1 : 0),
      );
      expect(app.needsDisconnectCleanup, !clean);
      expect(app.snapshot.isConnected, clean);
    });
  }

  testWidgets('identity reconnect keeps a newer session over a late reply', (
    tester,
  ) async {
    const connected = EngineSnapshot(
      phase: ConnectionPhase.connected,
      transport: 'HTTP/3',
    );
    final engine = _RecoveryControlsEngine()
      ..snapshotReply = connected
      ..pendingConnect = Completer<EngineSnapshot>();
    final app = await engine.openController();
    final save = app.updateLicenseKey(app.activeProfileId, 'test-license');
    await tester.pump();
    expect(app.hasPendingConnectionStart, isTrue);
    expect(app.connectionActionDisconnects, isTrue);
    engine.emit(connected);
    await tester.pump();
    final reads = engine.statusReads;
    engine.pendingConnect!.complete(
      const EngineSnapshot(phase: ConnectionPhase.preparing),
    );
    await tester.pump();
    expect(await save, isTrue);
    expect(app.snapshot, connected);
    expect(engine.statusReads, reads + 1);
    expect(engine.calls.where((e) => e == 'connect'), hasLength(1));
    expect(app.hasPendingConnectionStart, isFalse);
  });

  testWidgets('Stop supersedes a pending identity reconnect', (tester) async {
    const connected = EngineSnapshot(phase: ConnectionPhase.connected);
    final engine = _RecoveryControlsEngine()
      ..snapshotReply = connected
      ..pendingConnect = Completer<EngineSnapshot>();
    final app = await engine.openController();
    final save = app.updateLicenseKey(app.activeProfileId, 'test-license');
    await tester.pump();
    expect(app.connectionActionEnabled, isTrue);
    await app.connectOrDisconnect();
    engine.pendingConnect!.complete(connected);
    await tester.pump();
    expect(await save, isTrue);
    expect(engine.licenseWrites, 1);
    expect(engine.disconnectCalls, 2);
    expect(engine.calls.where((e) => e == 'connect'), hasLength(1));
    expect(app.snapshot.phase, ConnectionPhase.disconnected);
    expect(app.hasPendingConnectionStart, isFalse);
  });

  testWidgets('closing identity setup reconciles a lost Stop reply', (
    tester,
  ) async {
    const connected = EngineSnapshot(phase: ConnectionPhase.connected);
    final engine = _RecoveryControlsEngine()
      ..snapshotReply = connected
      ..pendingConnect = Completer<EngineSnapshot>();
    final app = await engine.openController();
    final save = app.updateLicenseKey(app.activeProfileId, 'test-license');
    await tester.pump();
    expect(app.hasPendingConnectionStart, isTrue);
    final reads = engine.statusReads;
    engine.disconnectError = TimeoutException('lost Stop');
    engine.snapshotReply = const EngineSnapshot();
    app.cancelIdentityFlow(app.activeProfileId);
    await tester.pump();
    expect(engine.disconnectCalls, 2);
    expect(engine.statusReads, reads + 1);
    expect(app.snapshot.phase, ConnectionPhase.disconnected);
    engine.pendingConnect!.complete(connected);
    await tester.pump();
    expect(await save, isTrue);
    expect(app.snapshot.phase, ConnectionPhase.disconnected);
    expect(app.lastError, isNull);
  });

  testWidgets('identity reconnect resumes polling without events', (
    tester,
  ) async {
    const connected = EngineSnapshot(phase: ConnectionPhase.connected);
    final engine = FakeEngineClient()
      ..current = connected
      ..pendingConnect = Completer<EngineSnapshot>();
    final app = AppController(engine);
    addTearDown(app.dispose);
    await app.initialize();
    final save = app.updateLicenseKey(app.activeProfileId, 'test-license');
    await tester.pump();
    engine.pendingConnect!.complete(
      const EngineSnapshot(phase: ConnectionPhase.preparing),
    );
    await tester.pump();
    expect(await save, isTrue);
    expect(app.snapshot.phase, ConnectionPhase.preparing);
    engine.current = connected;
    await tester.pump(const Duration(seconds: 1));
    expect(app.snapshot.isConnected, isTrue);
    await app.disconnect();
  });

  test('an idle event cannot hide a failed identity Stop receipt', () async {
    final engine = _RecoveryControlsEngine()
      ..snapshotReply = const EngineSnapshot(phase: ConnectionPhase.connected)
      ..pendingDisconnect = Completer<EngineSnapshot>();
    final app = await engine.openController();
    final save = app.updateLicenseKey(app.activeProfileId, 'test-license');
    engine.emit(const EngineSnapshot());
    await Future<void>.delayed(Duration.zero);
    engine.pendingDisconnect!.complete(
      const EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'DISCONNECT_CLEANUP_FAILED',
      ),
    );
    expect(await save, isFalse);
    expect(app.needsDisconnectCleanup, isTrue);
    expect(engine.disconnectCalls, 1);
    expect(engine.licenseWrites, 0);
    expect(engine.calls, isNot(contains('connect')));
  });

  test('external cleanup blocks new connections and retries', () async {
    final engine = _RecoveryControlsEngine()
      ..snapshotReply = const EngineSnapshot(pendingCleanup: true);
    final app = await engine.openController();
    expect(app.connectionActionEnabled, isFalse);
    await app.connectOrDisconnect();
    await app.retry();
    expect(await app.updateLicenseKey(app.activeProfileId, 'test'), isFalse);
    expect(engine.licenseWrites, 0);
    engine.emit(const EngineSnapshot());
    await Future<void>.delayed(Duration.zero);
    expect(app.connectionActionEnabled, isTrue);
    expect(engine.calls, isNot(contains('connect')));
    expect(engine.retryCalls, 0);
  });

  for (final finish in ['clean', 'cancel', 'failure']) {
    test('Stop leaves Connect usable during cleanup: $finish', () async {
      final engine = _RecoveryControlsEngine()
        ..snapshotReply = const EngineSnapshot(phase: ConnectionPhase.connected)
        ..pendingDisconnect = Completer<EngineSnapshot>();
      final app = await engine.openController();
      final stop = app.connectOrDisconnect();
      expect(engine.disconnectCalls, 1);
      expect(app.connectionActionEnabled, isTrue);
      expect(app.connectionActionDisconnects, isFalse);
      await app.connectOrDisconnect();
      expect(app.restartQueued, isTrue);
      engine.pendingDisconnect!.complete(
        const EngineSnapshot(phase: ConnectionPhase.disconnecting),
      );
      await stop;
      expect(engine.calls, isNot(contains('connect')));
      if (finish == 'cancel') await app.connectOrDisconnect();
      engine.emit(
        finish == 'failure'
            ? const EngineSnapshot(
                phase: ConnectionPhase.error,
                errorCode: 'DISCONNECT_CLEANUP_FAILED',
              )
            : const EngineSnapshot(),
      );
      await Future<void>.delayed(Duration.zero);
      expect(engine.disconnectCalls, 1);
      expect(
        engine.calls.where((e) => e == 'connect'),
        hasLength(finish == 'clean' ? 1 : 0),
      );
      expect(app.restartQueued, isFalse);
      expect(app.needsDisconnectCleanup, finish == 'failure');
    });
  }

  test(
    'a newer status event wins over a pending Disconnect confirmation read',
    () async {
      const stopped = EngineSnapshot(phase: ConnectionPhase.disconnected);
      const failure = EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'DISCONNECT_CLEANUP_FAILED',
      );
      final engine = _RecoveryControlsEngine()
        ..snapshotReply = const EngineSnapshot(phase: ConnectionPhase.connected)
        ..pendingDisconnect = Completer<EngineSnapshot>();
      final app = await engine.openController();
      final stop = app.disconnect();
      engine.emit(failure);
      await Future<void>.delayed(Duration.zero);
      engine.pendingSnapshot = Completer<EngineSnapshot>();
      engine.pendingDisconnect!.complete(stopped);
      await Future<void>.delayed(Duration.zero);
      engine.emit(stopped);
      await Future<void>.delayed(Duration.zero);
      engine.pendingSnapshot!.complete(failure);
      await stop;
      expect(app.snapshot.phase, ConnectionPhase.disconnected);
      expect(app.needsDisconnectCleanup, isFalse);
      expect(app.lastError, isNull);
    },
  );

  for (final outcome in ['idle', 'active', 'timeout', 'newer failure']) {
    test('lost Stop receipt checks status once ($outcome)', () async {
      const active = EngineSnapshot(phase: ConnectionPhase.connected);
      const failure = EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'DISCONNECT_CLEANUP_FAILED',
      );
      final engine = _RecoveryControlsEngine()
        ..snapshotReply = active
        ..disconnectError = const EngineException('ENGINE_IPC_TIMEOUT', 'lost');
      final app = await engine.openController();
      final pending = engine.pendingSnapshot = Completer<EngineSnapshot>();
      final reads = engine.statusReads;
      final stop = app.disconnect();
      await Future<void>.delayed(Duration.zero);
      if (outcome == 'newer failure') {
        engine.emit(failure);
        await Future<void>.delayed(Duration.zero);
      }
      if (outcome == 'timeout') {
        pending.completeError(TimeoutException('status unavailable'));
      } else {
        pending.complete(outcome == 'active' ? active : const EngineSnapshot());
      }
      await stop;
      expect(engine.statusReads, reads + 1);
      expect(engine.disconnectCalls, 1);
      expect(engine.retryCalls, 0);
      if (outcome == 'idle') {
        expect(app.snapshot.phase, ConnectionPhase.disconnected);
        expect(app.lastError, isNull);
        return;
      }
      expect(
        app.snapshot.errorCode,
        outcome == 'newer failure'
            ? 'DISCONNECT_CLEANUP_FAILED'
            : 'DISCONNECT_CLEANUP_UNCONFIRMED',
      );
      expect(app.connectionActionDisconnects, isTrue);
      engine.disconnectError = null;
      await app.retry();
      expect(engine.disconnectCalls, 2);
      expect(engine.retryCalls, 0);
      expect(engine.calls, isNot(contains('connect')));
    });
  }

  for (final observed in [
    const EngineSnapshot(),
    const EngineSnapshot(phase: ConnectionPhase.disconnecting),
    const EngineSnapshot(
      phase: ConnectionPhase.error,
      errorCode: 'WINDOWS_RECOVERY_BLOCKED',
    ),
  ]) {
    test(
      'lost Stop and failed read preserve the earlier ${observed.phase.name} event',
      () async {
        final engine = _RecoveryControlsEngine()
          ..snapshotReply = const EngineSnapshot(
            phase: ConnectionPhase.connected,
          )
          ..pendingDisconnect = Completer<EngineSnapshot>();
        final app = await engine.openController();
        final stop = app.disconnect();
        engine.emit(observed);
        await Future<void>.delayed(Duration.zero);
        expect(app.snapshot, observed);
        final reads = engine.statusReads;
        engine.pendingSnapshot = Completer<EngineSnapshot>();
        engine.pendingDisconnect!.completeError(TimeoutException('lost Stop'));
        await Future<void>.delayed(Duration.zero);
        engine.pendingSnapshot!.completeError(TimeoutException('lost status'));
        await stop;
        expect(app.snapshot, observed);
        expect(app.stoppingLocally, observed.awaitingDisconnectCleanup);
        expect(engine.statusReads, reads + 1);
        expect(engine.disconnectCalls, 1);
        expect(engine.calls, isNot(contains('connect')));
        if (observed.errorCode != null) {
          expect(app.connectionActionEnabled, isFalse);
        }
      },
    );
  }

  test(
    'a lost Stop reply without any new event keeps retrying proxy cleanup',
    () async {
      const cleanup = EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'DISCONNECT_CLEANUP_FAILED',
      );
      final engine = _RecoveryControlsEngine()
        ..snapshotReply = cleanup
        ..disconnectError = const EngineException(
          'ENGINE_REQUEST_TIMEOUT',
          'No reply',
        );
      final app = await engine.openController();

      await app.disconnect();
      expect(app.snapshot.errorCode, cleanup.errorCode);
      expect(app.needsDisconnectCleanup, isTrue);
      engine.disconnectError = null;
      await app.retry();
      expect(engine.disconnectCalls, 2);
      expect(engine.retryCalls, 0);
      expect(app.snapshot.phase, ConnectionPhase.disconnected);
    },
  );

  for (final viaPoll in [false, true]) {
    test(
      'same-protocol Tor exit from ${viaPoll ? 'GetStatus' : 'events'} survives a stale Retry reply',
      () async {
        EngineSnapshot connected(String country) => EngineSnapshot(
          phase: ConnectionPhase.connected,
          transport: 'http2',
          region: RegionStatus(
            targetCountry: country,
            verifiedCountry: country,
            source: 'tor',
            attempts: 1,
            maxAttempts: 5,
          ),
        );
        final previous = connected('JP');
        final replacement = connected('DE');
        final engine = _RecoveryControlsEngine()
          ..snapshotReply = previous
          ..pendingRetry = Completer<EngineSnapshot>();
        final app = await engine.openController();
        final retry = app.retry();
        await Future<void>.delayed(Duration.zero);
        expect(engine.retryCalls, 1);
        if (viaPoll) {
          engine.snapshotReply = replacement;
          await app.refreshSnapshot(silent: true);
        } else {
          engine.emit(replacement);
          await Future<void>.delayed(Duration.zero);
        }
        expect(app.snapshot, replacement);
        engine.pendingSnapshot = Completer<EngineSnapshot>();
        engine.pendingRetry!.complete(previous);
        await Future<void>.delayed(Duration.zero);
        engine.pendingSnapshot!.completeError(TimeoutException('lost status'));
        await retry;
        expect(app.snapshot, replacement);
        expect(app.lastError, isNull);
      },
    );
  }

  test('only a changed path retires probes between connected frames', () async {
    final engine = _RecoveryControlsEngine();
    final app = await engine.openController();
    final probes = app.endpointSubscriptions;
    probes.setCapabilities(
      const EngineCapabilities(endpointSubscriptions: true),
    );
    EngineSnapshot connected(String id, int bytes) => EngineSnapshot(
      phase: ConnectionPhase.connected,
      downloadedBytes: bytes,
      connectedAt: DateTime.fromMillisecondsSinceEpoch(bytes),
      networkQuality: NetworkQualitySnapshot(connectionInstanceId: id),
    );
    app.snapshot = connected('first', 10);
    final progress = <String, Object?>{
      'probe_id': 'probe',
      'subscription_id': 'sub',
      'state': 'running',
      'completed': 1,
      'total': 2,
      'results': [
        {'endpoint_id': 'ep-1', 'status': 'reachable', 'rtt_ms': 23},
      ],
    };
    probes.acceptProbeProgress(progress);
    app.snapshot = connected('first', 20);
    expect(probes.probeRunning, isTrue);
    expect(probes.probeResultsFor('sub')['ep-1']?.rttMs, 23);
    app.snapshot = connected('second', 20);
    probes.acceptProbeProgress({...progress, 'state': 'completed'});
    expect(probes.probeRunning, isFalse);
    expect(probes.probeResultsFor('sub'), isEmpty);
  });

  test(
    'same-phase retry replies reconcile changed transport and listeners',
    () async {
      const previous = EngineSnapshot(
        phase: ConnectionPhase.connected,
        transport: 'http3',
        activeListeners: ['127.0.0.1:1080'],
      );
      const replacement = EngineSnapshot(
        phase: ConnectionPhase.connected,
        transport: 'http2',
        activeListeners: ['127.0.0.1:2080'],
      );
      final engine = _RecoveryControlsEngine()
        ..snapshotReply = previous
        ..pendingRetry = Completer<EngineSnapshot>();
      final app = await engine.openController();

      final retry = app.retry();
      await Future<void>.delayed(Duration.zero);
      expect(engine.retryCalls, 1);
      engine.emit(previous);
      await Future<void>.delayed(Duration.zero);
      engine.snapshotReply = replacement;
      engine.pendingRetry!.complete(replacement);
      await retry;
      expect(app.snapshot, replacement);

      // With the opposite delivery order, a failed read must preserve the
      // changed listeners that the event stream already delivered.
      engine.pendingRetry = Completer<EngineSnapshot>();
      final again = app.retry();
      await Future<void>.delayed(Duration.zero);
      engine.emit(previous);
      await Future<void>.delayed(Duration.zero);
      engine.pendingSnapshot = Completer<EngineSnapshot>();
      engine.pendingRetry!.complete(replacement);
      await Future<void>.delayed(Duration.zero);
      engine.pendingSnapshot!.completeError(
        const EngineException('ENGINE_REQUEST_TIMEOUT', 'Read failed'),
      );
      await again;
      expect(app.snapshot, previous);
    },
  );

  test(
    'an unavailable status read after Stop retains an outstanding cleanup error only',
    () async {
      for (final code in [
        'DISCONNECT_CLEANUP_FAILED',
        'AUTHENTICATION_FAILED',
      ]) {
        final previous = EngineSnapshot(
          phase: ConnectionPhase.error,
          errorCode: code,
          killSwitchState: 'active',
        );
        final engine = _RecoveryControlsEngine()
          ..snapshotReply = previous
          ..pendingDisconnect = Completer<EngineSnapshot>();
        final app = await engine.openController();
        final stop = app.disconnect();
        engine.emit(previous);
        await Future<void>.delayed(Duration.zero);
        engine.pendingSnapshot = Completer<EngineSnapshot>();
        engine.pendingDisconnect!.complete(
          const EngineSnapshot(phase: ConnectionPhase.disconnected),
        );
        await Future<void>.delayed(Duration.zero);
        engine.pendingSnapshot!.completeError(
          const EngineException('ENGINE_REQUEST_TIMEOUT', 'read unavailable'),
        );
        await stop;
        expect(app.needsDisconnectCleanup, previous.needsDisconnectCleanup);
        expect(
          app.snapshot.phase,
          previous.needsDisconnectCleanup
              ? ConnectionPhase.error
              : ConnectionPhase.disconnected,
        );
      }
    },
  );

  for (final (observed, rejected, expectedCode) in [
    (
      const EngineSnapshot(phase: ConnectionPhase.disconnected),
      const EngineException('DISCONNECT_CLEANUP_FAILED', 'restore failed'),
      'DISCONNECT_CLEANUP_FAILED',
    ),
    (
      const EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'DISCONNECT_CLEANUP_FAILED',
      ),
      const EngineException('ENGINE_REQUEST_TIMEOUT', 'lost reply'),
      'DISCONNECT_CLEANUP_FAILED',
    ),
    (
      const EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'DISCONNECT_CLEANUP_FAILED',
      ),
      const EngineException('WINDOWS_RECOVERY_BLOCKED', 'recovery blocked'),
      'WINDOWS_RECOVERY_BLOCKED',
    ),
  ]) {
    test(
      'Stop reports $expectedCode when ${rejected.code} follows ${observed.phase.name}',
      () async {
        final engine = _RecoveryControlsEngine()
          ..snapshotReply = const EngineSnapshot(
            phase: ConnectionPhase.connected,
          )
          ..pendingDisconnect = Completer<EngineSnapshot>();
        final app = await engine.openController();
        final stop = app.disconnect();
        engine.emit(observed);
        await Future<void>.delayed(Duration.zero);
        engine.pendingDisconnect!.completeError(rejected);
        await stop;
        expect(app.snapshot.errorCode, expectedCode);
        expect(
          app.needsDisconnectCleanup,
          expectedCode == 'DISCONNECT_CLEANUP_FAILED',
        );
        expect(
          app.connectionActionEnabled,
          expectedCode != 'WINDOWS_RECOVERY_BLOCKED',
        );
      },
    );
  }

  for (final useTray in [false, true]) {
    testWidgets(
      'an external stop clears its connection banner and ${useTray ? 'tray' : 'Home'} starts a new connection before the old reply',
      (tester) async {
        final engine = _RecoveryControlsEngine()
          ..pendingRetry = Completer<EngineSnapshot>();
        final app = await engine.openController();
        final trayUpdates = _attachTray(app);
        await _pumpHome(tester, app);
        final old = app.retry();
        await tester.pump();
        engine.emit(const EngineSnapshot(phase: ConnectionPhase.connectingH3));
        engine.emit(
          const EngineSnapshot(
            phase: ConnectionPhase.error,
            errorCode: 'AUTHENTICATION_FAILED',
          ),
        );
        await tester.pump();
        expect(app.lastError, isNotNull);
        engine.emit(const EngineSnapshot(phase: ConnectionPhase.disconnected));
        await tester.pump();
        final ring = find.byType(ConnectionRing);
        expect(tester.widget<ConnectionRing>(ring).actionLabel, 'Connect');
        expect(app.lastError, isNull);
        expect(app.connectionActionDisconnects, isFalse);
        expect(trayUpdates.last['connected'], isFalse);
        expect(trayUpdates.last['connection_enabled'], isTrue);
        if (useTray) {
          await _trayCommand('connect');
        } else {
          await tester.tap(ring);
        }
        await tester.pump();
        engine.pendingRetry!.complete(
          const EngineSnapshot(phase: ConnectionPhase.preparing),
        );
        await old;
        expect(engine.calls.where((call) => call == 'connect'), hasLength(1));
        expect(engine.disconnectCalls, 0);
        expect(app.snapshot.isConnected, isTrue);
      },
    );
  }

  testWidgets(
    'cancelled macOS proxy restoration retains the Stop action through a legacy status poll',
    (tester) async {
      const permission = EngineException(
        'SYSTEM_PROXY_PERMISSION_CANCELLED',
        'restore permission cancelled',
      );
      final engine = _RecoveryControlsEngine()
        ..snapshotReply = const EngineSnapshot(phase: ConnectionPhase.connected)
        ..disconnectError = permission;
      final app = await engine.openController();
      await _pumpHome(tester, app);
      final ring = find.byType(ConnectionRing);
      await app.disconnect();
      await tester.pump();
      expect(app.lastError, app.strings.get('macos_proxy_permission'));
      expect(
        tester.widget<ConnectionRing>(ring).actionLabel,
        'Retry disconnecting',
      );
      engine.snapshotReply = const EngineSnapshot(
        phase: ConnectionPhase.error,
        errorCode: 'PLATFORMSETUPFAILED',
      );
      await app.refreshSnapshot(silent: true);
      await tester.pump();
      expect(
        tester.widget<ConnectionRing>(ring).actionLabel,
        'Retry disconnecting',
      );
      engine.disconnectError = null;
      await tester.tap(ring);
      await tester.pumpAndSettle();
      expect(engine.disconnectCalls, 2);
      expect(engine.retryCalls, 0);
      expect(app.snapshot.phase, ConnectionPhase.disconnected);
      engine.connectError = permission;
      await app.connectOrDisconnect();
      await tester.pumpAndSettle();
      expect(tester.widget<ConnectionRing>(ring).actionLabel, 'Retry');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
