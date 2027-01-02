import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voidline/core/app_strings.dart';
import 'package:voidline/dev/preview_app.dart';
import 'package:voidline/dev/preview_engine.dart';
import 'package:voidline/dev/preview_update_downloader.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/screens/shell_screen.dart';
import 'package:voidline/services/desktop_engine_client.dart';
import 'package:voidline/services/engine_client.dart';
import 'package:voidline/services/engine_client_factory.dart';

void main() {
  testWidgets('disconnect cancels a pending simulated connection', (
    tester,
  ) async {
    final engine = PreviewEngine();
    addTearDown(engine.dispose);
    final pending = engine.connect(VoidlineProfile.defaultProfile());
    expect((await engine.snapshot()).phase, ConnectionPhase.connectingH3);
    await engine.disconnect();
    await tester.pump(const Duration(milliseconds: 400));
    expect((await pending).phase, ConnectionPhase.disconnected);
    engine.dispose();
    await tester.pump();
  });

  testWidgets('a simulated Smart round reports progress, then verifies', (
    tester,
  ) async {
    final engine = PreviewEngine();
    addTearDown(engine.dispose);
    final profile = VoidlineProfile.defaultProfile();
    await engine.saveNetworkSettings(
      'preview-region',
      profile.id,
      profile.copyWith(exitRegion: const ExitRegionSettings(country: 'KR')),
      const ['exit_region'],
    );
    final directory = await engine.listVpnGate();
    expect(directory.countries.map((c) => c.code), contains('KR'));
    final pending = engine.connect(profile);
    await tester.pump();
    final searching = await engine.snapshot();
    expect(searching.phase, ConnectionPhase.connectingH3);
    expect(searching.region?.searching, isTrue);
    expect(searching.region?.targetCountry, 'KR');
    expect(searching.region?.attempts, 1);
    await tester.pump(const Duration(milliseconds: 1500));
    expect((await engine.snapshot()).region?.attempts, 2);
    await tester.pump(const Duration(milliseconds: 1500));
    final connected = await pending;
    expect(connected.isConnected, isTrue);
    expect(connected.region?.verifiedCountry, 'KR');
    expect(connected.region?.source, 'vpngate');
    expect(connected.exit.countryCode, 'KR');
    expect((await engine.disconnect()).region, isNull);
    engine.dispose();
    await tester.pump();
  });

  testWidgets('Tor can open a simulated WARP region without a target', (
    tester,
  ) async {
    final engine = PreviewEngine();
    addTearDown(engine.dispose);
    expect((await engine.getCapabilities())?.chainTor, isTrue);
    final profile = VoidlineProfile.defaultProfile().copyWith(
      exitRegion: ExitRegionSettings.torAutomatic,
    );
    await engine.saveNetworkSettings('tor', profile.id, profile, const [
      'exit_region',
    ]);
    final pending = engine.connect(profile);
    final searching = (await engine.snapshot()).region!;
    expect(searching.sources, ['tor']);
    expect(searching.targetCountry, isEmpty);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 1500));
    final connected = await pending;
    expect(connected.region?.source, 'tor');
    expect(connected.region?.targetCountry, isEmpty);
    expect(connected.region?.countryFor(profile.exitRegion), 'JP');
    await engine.disconnect();
    engine.dispose();
    await tester.pump();
  });

  testWidgets('disposal stops traffic and prevents late reconnection', (
    tester,
  ) async {
    final engine = PreviewEngine();
    addTearDown(engine.dispose);
    final frames = <EngineSnapshotEvent>[];
    var streamClosed = false;
    engine.snapshotEvents.listen(frames.add, onDone: () => streamClosed = true);
    engine.showPhase(ConnectionPhase.connected);
    await tester.pump(const Duration(milliseconds: 1100));
    expect((await engine.snapshot()).downloadedBytes, greaterThan(0));
    final pending = engine.connect(VoidlineProfile.defaultProfile());
    engine.dispose();
    await tester.pump(const Duration(milliseconds: 400));
    expect(streamClosed, isTrue);
    expect((await pending).isConnected, isFalse);
    final count = frames.length;
    await tester.pump(const Duration(minutes: 2));
    expect(frames.length, count);
  });

  testWidgets('preview only samples traffic while connected', (tester) async {
    final engine = PreviewEngine();
    addTearDown(engine.dispose);
    final frames = <EngineSnapshotEvent>[];
    var streamClosed = false;
    engine.snapshotEvents.listen(frames.add, onDone: () => streamClosed = true);
    await tester.pump(const Duration(minutes: 2));
    expect(frames, isEmpty);

    engine.showPhase(ConnectionPhase.connected);
    await tester.pump(const Duration(seconds: 1));
    expect((await engine.snapshot()).downloadedBytes, greaterThan(0));
    await engine.disconnect();
    await tester.pump();
    final count = frames.length;
    await tester.pump(const Duration(minutes: 2));
    expect(frames.length, count);

    engine.showPhase(ConnectionPhase.connected);
    await tester.pump(const Duration(seconds: 1));
    expect((await engine.snapshot()).downloadedBytes, greaterThan(0));
    engine.showPhase(ConnectionPhase.error);
    await tester.pump();
    final failedCount = frames.length;
    await tester.pump(const Duration(minutes: 2));
    expect(frames.length, failedCount);
    engine.dispose();
    await tester.pump();
    expect(streamClosed, isTrue);
  });

  test('update cleanup cannot inspect or delete files', () async {
    final engine = PreviewEngine();
    final directory = await Directory.systemTemp.createTemp(
      'voidline-preview-test-',
    );
    final existing = File('${directory.path}/voidline-v1.msi');
    try {
      await existing.writeAsString('sentinel');
      final downloader = PreviewUpdateDownloader(engine);
      await downloader.cleanupStale(directory: directory);
      await downloader.discard(existing.path);
      expect(await existing.readAsString(), 'sentinel');
      await expectLater(
        engine.getUpdateCacheDirectory(),
        throwsA(isA<EngineException>()),
      );
    } finally {
      engine.dispose();
      await directory.delete(recursive: true);
    }
  });

  test('Linux production entry uses the real desktop engine', () {
    if (Platform.isLinux && Platform.environment['XDG_RUNTIME_DIR'] != null) {
      final engine = createDefaultEngineClient();
      addTearDown(engine.dispose);
      expect(engine, isA<DesktopEngineClient>());
    }
  });

  testWidgets(
    'preview resets accounts and preferences before simulating first launch',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const PreviewApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('UI preview · simulated data · no VPN'), findsOneWidget);
      expect(find.byType(ShellScreen), findsOneWidget);
      final controller = tester
          .widget<ShellScreen>(find.byType(ShellScreen))
          .controller;
      controller.renameProfile(controller.activeProfileId, 'Changed account');
      await controller.flushProfileWrites();
      expect(controller.activeProfile.name, 'Changed account');
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString('theme', 'dark');
      await tester.tap(find.text('Simulate first launch'));
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(ShellScreen), findsOneWidget);
      expect(
        tester
            .widget<ShellScreen>(find.byType(ShellScreen))
            .controller
            .onboardingComplete,
        isTrue,
      );
      expect(preferences.getString('theme'), isNull);
      await tester.tap(find.text('Reset preview'));
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(ShellScreen), findsOneWidget);
      expect(
        tester
            .widget<ShellScreen>(find.byType(ShellScreen))
            .controller
            .activeProfile
            .name,
        'Preview account',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('preview controls fit a narrow window at large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(const PreviewApp());
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('preview toolbar follows the app language and RTL direction', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const PreviewApp());
    for (var frame = 0; frame < 5; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final controller = tester
        .widget<ShellScreen>(find.byType(ShellScreen))
        .controller;
    for (final locale in [
      LocalePreference.simplifiedChinese,
      LocalePreference.arabic,
    ]) {
      await controller.setLocale(locale);
      await tester.pumpAndSettle();
      final strings = AppStrings(locale);
      expect(find.text(strings.get('preview_banner')), findsOneWidget);
      expect(find.text(strings.get('preview_reset')), findsOneWidget);
      expect(find.text(strings.get('preview_first_launch')), findsOneWidget);
      expect(find.text('UI preview · simulated data · no VPN'), findsNothing);
      expect(
        Directionality.of(
          tester.element(find.byKey(const ValueKey('preview-reset'))),
        ),
        locale == LocalePreference.arabic
            ? TextDirection.rtl
            : TextDirection.ltr,
      );
    }
    await tester.tap(find.byKey(const ValueKey('preview-first-launch')));
    for (var frame = 0; frame < 5; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(ShellScreen), findsOneWidget);
    expect(
      tester
          .widget<ShellScreen>(find.byType(ShellScreen))
          .controller
          .onboardingComplete,
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });
}
