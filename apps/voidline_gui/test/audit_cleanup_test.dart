import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/models/diagnostics_models.dart';
import 'package:voidline/services/engine_client.dart';
import 'package:voidline/services/update_downloader.dart';
import 'package:voidline/state/app_controller.dart';

import 'app_test.dart' show FakeEngineClient;

const package = UpdatePackage(
  name: 'voidline-v0.4.2-windows-x64-v2.msi',
  downloadUrl:
      'https://github.com/kismetpro/Voidline/releases/download/v0.4.2/voidline-v0.4.2-windows-x64-v2.msi',
  size: 1,
  sha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  platform: 'windows',
  variant: 'x64-v2',
);
const available = UpdateCheckResult(
  available: true,
  version: '0.4.2',
  package: package,
);

class HeldCleanupEngine extends FakeEngineClient {
  Completer<NetworkSettingsState>? settingsReply;
  Completer<DiagnosticSession?>? diagnosticReply;
  Completer<EngineCapabilities?>? capabilitiesReply;
  @override
  Future<EngineCapabilities?> getCapabilities() =>
      capabilitiesReply?.future ?? super.getCapabilities();
  @override
  Future<NetworkSettingsState> getNetworkSettingsState() =>
      settingsReply?.future ?? super.getNetworkSettingsState();
  @override
  Future<DiagnosticSession?> getDiagnostics() =>
      diagnosticReply?.future ?? super.getDiagnostics();
}

class HeldPublisher extends UpdateDownloader {
  HeldPublisher(super.engine);
  final entered = Completer<void>();
  final release = Completer<void>();
  final actions = <String>[];
  int downloads = 0;
  @override
  Future<String> download(
    UpdatePackage package, {
    required UpdateProgressCallback onProgress,
    required UpdateDownloadCancellation cancellation,
  }) async {
    actions.add('download-${++downloads}');
    return 'test-update.msi.part';
  }

  @override
  Future<String> publish(String path, UpdatePackage package) async {
    actions.add('publish-$downloads');
    if (downloads == 1) {
      entered.complete();
      await release.future;
    }
    return 'test-update.msi';
  }

  @override
  Future<void> discard(String? path) async {
    if (path != null) actions.add('discard');
  }
}

class FailingVerify extends FakeEngineClient {
  @override
  Future<void> verifyUpdatePackage({
    required String path,
    required String version,
    required UpdatePackage package,
  }) async {
    throw const EngineException('ENGINE_REQUEST_TIMEOUT', 'primary');
  }
}

class FailingDiscard extends HeldPublisher {
  FailingDiscard(super.engine);
  @override
  Future<void> discard(String? path) async =>
      throw StateError('secondary cleanup');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'update_checks_enabled': false,
    }),
  );

  test(
    'clear resets shared settings and diagnostics and rejects old replies',
    () async {
      final engine = HeldCleanupEngine();
      final app = AppController(engine);
      addTearDown(app.dispose);
      await app.initialize();
      await Future<void>.delayed(Duration.zero);
      await app.saveNetwork(app.activeProfile.copyWith(mtu: 1400));
      final oldSettings = app.networkSettings.state!;
      engine.settingsReply = Completer<NetworkSettingsState>();
      engine.diagnosticReply = Completer<DiagnosticSession?>();
      final settings = app.networkSettings.refresh();
      final diagnostic = app.diagnostics.restore();
      expect(await app.clearAllData(), true);
      engine.settingsReply!.complete(oldSettings);
      engine.diagnosticReply!.complete(
        DiagnosticSession(
          sessionId: 'old',
          state: DiagnosticSessionState.completed,
          startedAt: DateTime.utc(2026),
          mode: DiagnosticMode.standard,
        ),
      );
      await Future.wait([settings, diagnostic]);
      expect(app.sharedNetwork.mtu, VoidlineProfile.defaultProfile().mtu);
      expect(app.networkSettings.state, isNull);
      expect(app.diagnostics.session, isNull);
      expect(app.diagnostics.timeline.events, isEmpty);
      expect(app.quality.history, isEmpty);
      engine.settingsReply = null;
      engine.diagnosticReply = null;
      expect(
        await app.saveNetwork(app.activeProfile.copyWith(mtu: 1420)),
        true,
      );
      expect(app.sharedNetwork.mtu, 1420);
    },
  );

  for (final reset in [false, true]) {
    test(
      'pending save is retired by ${reset ? 'reset' : 'account switch'}',
      () async {
        final a = VoidlineProfile.defaultProfile();
        final engine = HeldCleanupEngine()
          ..legacyProfilesImported = true
          ..storedProfiles = [a, a.copyWith(id: 'b', name: 'B')];
        final app = AppController(engine);
        addTearDown(app.dispose);
        await app.initialize();
        final capabilities = app.engineCapabilities!;
        app.engineCapabilities = null;
        engine.capabilitiesReply = Completer<EngineCapabilities?>();
        final save = app.saveNetwork(app.activeProfile.copyWith(mtu: 1400));
        if (reset) {
          expect(await app.clearAllData(), isTrue);
          // A new session can report support for the same default account ID.
          app.engineCapabilities = capabilities;
        } else {
          app.setActiveProfile('b');
          await app.flushProfileWrites();
        }
        engine.capabilitiesReply!.complete(capabilities);
        expect(await save, isFalse);
        expect(engine.settingsState, isNull);
        expect(app.sharedNetwork.mtu, a.mtu);
        expect(app.lastError, isNull);
      },
    );
  }

  test('capability checks preserve the original field selection', () async {
    final engine = HeldCleanupEngine();
    final app = AppController(engine);
    addTearDown(app.dispose);
    await app.initialize();
    final capabilities = app.engineCapabilities!;
    app.engineCapabilities = null;
    engine.capabilitiesReply = Completer<EngineCapabilities?>();
    final draft = app.activeProfile.copyWith(mtu: 1400);
    final save = app.saveNetwork(draft);
    final concurrent = NetworkSettingsState(
      sourceEpoch: engine.settingsEpoch,
      sequence: ++engine.settingsSequence,
      sharedNetwork: app.sharedNetwork.copyWith(allowLan: !draft.allowLan),
    );
    engine.settingsState = concurrent;
    app.networkSettings.accept(concurrent);
    expect(app.activeProfile.allowLan, !draft.allowLan);
    engine.capabilitiesReply!.complete(capabilities);
    expect(await save, isTrue);
    expect(engine.settingsState!.deferredFields, ['mtu']);
  });

  test('failed update recheck keeps the verified installer ready', () async {
    final engine = FakeEngineClient()
      ..updateCheckError = const EngineException('UPDATE_CHECK_FAILED', 'test');
    final downloader = HeldPublisher(engine);
    final app = AppController(engine, updateDownloader: downloader)
      ..updateResult = available
      ..downloadedUpdatePath = package.name
      ..updatePhase = UpdateOperationPhase.ready;
    addTearDown(app.dispose);

    await app.checkForUpdates();
    expect(app.updateError, isNotNull);
    expect(app.updatePhase, UpdateOperationPhase.ready);
    expect(app.downloadedUpdatePath, package.name);
    expect(downloader.actions, isEmpty);
  });

  test('a same-name release must still match the verified bytes', () async {
    final engine = FakeEngineClient()..updateCheckResult = available;
    final downloader = HeldPublisher(engine);
    final app = AppController(engine, updateDownloader: downloader)
      ..updateResult = available
      ..downloadedUpdatePath = package.name
      ..updateDownloadedBytes = package.size
      ..updatePhase = UpdateOperationPhase.ready;
    addTearDown(app.dispose);

    await app.checkForUpdates();
    expect(app.updatePhase, UpdateOperationPhase.ready);
    expect(downloader.actions, isEmpty);

    engine.updateCheckResult = UpdateCheckResult(
      available: true,
      version: available.version,
      package: UpdatePackage.fromMap({...package.toMap(), 'sha256': 'b' * 64}),
    );
    await app.checkForUpdates();
    expect(app.updatePhase, UpdateOperationPhase.available);
    expect(app.downloadedUpdatePath, isNull);
    expect(app.updateDownloadedBytes, 0);
    expect(downloader.actions, ['discard']);
  });

  test('publish finishing after clear cannot revive ready state', () async {
    final engine = FakeEngineClient();
    final downloader = HeldPublisher(engine);
    final app = AppController(engine, updateDownloader: downloader)
      ..updateResult = available;
    addTearDown(app.dispose);
    final downloading = app.downloadUpdate();
    await downloader.entered.future;
    expect(await app.clearAllData(), true);
    downloader.release.complete();
    await downloading;
    expect(app.updatePhase, UpdateOperationPhase.idle);
    expect(app.downloadedUpdatePath, isNull);
    expect(downloader.actions.last, 'discard');
  });

  test(
    'new download waits until old publication and cleanup release ownership',
    () async {
      final engine = FakeEngineClient();
      final downloader = HeldPublisher(engine);
      final app = AppController(engine, updateDownloader: downloader)
        ..updateResult = available;
      addTearDown(app.dispose);
      final old = app.downloadUpdate();
      await downloader.entered.future;
      await app.clearAllData();
      app.updateResult = available;
      final fresh = app.downloadUpdate();
      await Future<void>.delayed(Duration.zero);
      expect(downloader.downloads, 1);
      downloader.release.complete();
      await Future.wait([old, fresh]);
      expect(downloader.actions, [
        'download-1',
        'publish-1',
        'discard',
        'download-2',
        'publish-2',
      ]);
      expect(app.updatePhase, UpdateOperationPhase.ready);
    },
  );

  test(
    'cleanup error cannot mask the primary error or retain busy phase',
    () async {
      final engine = FailingVerify();
      final app = AppController(
        engine,
        updateDownloader: FailingDiscard(engine),
      )..updateResult = available;
      addTearDown(app.dispose);
      await app.downloadUpdate();
      expect(app.updatePhase, UpdateOperationPhase.failed);
      expect(app.updateOperationActive, false);
      expect(app.updateError, app.strings.get('operation_timeout'));
    },
  );
}
