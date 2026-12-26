import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:usque/models/app_models.dart';
import 'package:usque/screens/proxy_section.dart';
import 'package:usque/screens/shell_screen.dart';
import 'package:usque/screens/vpn_gate_chain_editor.dart';
import 'package:usque/state/app_controller.dart';
import 'package:usque/ui/components.dart';

import 'ui_workflow_test.dart' show workflowHost;
import 'vpngate_test.dart' show GateEngine, server, showGateControl;

Future<AppController> openGate(
  WidgetTester tester,
  GateEngine engine, {
  Size size = const Size(1220, 1000),
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  engine.legacyProfilesImported = true;
  engine.storedProfiles[0] = engine.storedProfiles[0].copyWith(
    chainExit: const ChainExitSettings(source: ChainSource.vpnGate),
  );
  final app = AppController(engine);
  await app.initialize();
  addTearDown(app.dispose);
  app.selectSection(AppSection.proxy);
  await tester.pumpWidget(
    workflowHost(app, home: ShellScreen(controller: app)),
  );
  await tester.pumpAndSettle();
  if (find.byType(VpnGateChainEditor).evaluate().isEmpty) {
    await tester.tap(find.byKey(const ValueKey('chain-source-vpn_gate')));
  }
  await tester.pumpAndSettle();
  return app;
}

void main() {
  testWidgets(
    'the exit picker on Home opens the shared subpage by pointer and D-pad',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      for (final (width, keyboard, stage) in [
        (1220.0, false, 'disabled'),
        (390.0, false, 'connected'),
        (1220.0, true, 'error'),
      ]) {
        tester.view.physicalSize = Size(width, 1000);
        final engine = GateEngine()..legacyProfilesImported = true;
        engine.storedProfiles[0] = engine.storedProfiles[0].copyWith(
          vpnGate: const VpnGateSettings(enabled: true),
        );
        engine.current = EngineSnapshot(
          vpnGate: VpnGateStatus(
            stage: stage,
            server: stage == 'disabled' ? null : server,
          ),
        );
        final app = AppController(engine);
        await app.initialize();
        final snapshot = engine.current;
        final settings = engine.storedProfiles[0].vpnGate;
        try {
          await tester.pumpWidget(
            workflowHost(
              app,
              scale: keyboard ? 2 : 1,
              home: ShellScreen(controller: app),
            ),
          );
          await tester.pumpAndSettle();
          // The picker must also work before Proxy has ever mounted.
          expect(find.byType(ProxySection, skipOffstage: false), findsNothing);
          await tester.tap(find.byKey(const ValueKey('home-exit-location')));
          await tester.pumpAndSettle();
          final entry = find.byKey(const ValueKey('exit-chain-manage'));
          expect(entry, findsOneWidget);
          await tester.ensureVisible(entry);
          await tester.pumpAndSettle();
          expect(
            find.textContaining('Proxied traffic is blocked until'),
            findsNothing,
          );
          if (keyboard) {
            Focus.of(
              tester.element(
                find.descendant(of: entry, matching: find.byType(Text)).first,
              ),
            ).requestFocus();
            await tester.pump();
            await tester.sendKeyEvent(LogicalKeyboardKey.select);
          } else {
            await tester.tap(entry);
          }
          await tester.pumpAndSettle();
          expect(find.byType(VpnGateChainEditor), findsOneWidget);
          expect(app.section, AppSection.home);
          expect(app.activeProfile.vpnGate, settings);
          expect(app.snapshot, snapshot);
          expect(engine.saves, 0);
          expect(find.byType(NavigationRail), findsNothing);
          expect(find.byType(NavigationBar), findsNothing);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('exit-chain-manage')),
            findsOneWidget,
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('home-settings')), findsOneWidget);
          expect(engine.saves, 0);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          app.dispose();
        }
      }
    },
  );

  testWidgets('system back closes the country popup inside the chain page', (
    tester,
  ) async {
    await openGate(tester, GateEngine(), size: const Size(390, 1000));
    final country = find.byType(VoidlineDropdownFormField<String>);
    await Scrollable.ensureVisible(tester.element(country), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(country);
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsWidgets);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsNothing);
    expect(find.byType(VpnGateChainEditor), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets(
    'wide Gate keeps the return action visible when scrolled to the end',
    (tester) async {
      final engine = GateEngine()
        ..nodes = List.generate(
          30,
          (i) => VpnGateServer(
            id: 'node-$i',
            ip: '203.0.113.${i + 1}',
            hostname: 'node-$i.example',
            configSha256: 'config-$i',
            countryCode: 'JP',
          ),
        );
      final app = await openGate(tester, engine);
      expect(find.byType(NavigationRail), findsNothing);
      final scroll = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(VpnGateChainEditor),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final back = find.byKey(const ValueKey('section-home'));
      expect(back.hitTestable(), findsOneWidget);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(app.section, AppSection.home);
    },
  );

  testWidgets('Back preserves the applied Gate selection', (tester) async {
    final engine = GateEngine();
    final app = await openGate(tester, engine);
    final node = find.byKey(ValueKey('vpn-gate-node-${server.id}'));
    await showGateControl(tester, node);
    await tester.pumpAndSettle();
    await tester.tap(node);
    await tester.pumpAndSettle();
    expect(engine.saves, 1);
    await tester.tap(find.byKey(const ValueKey('section-home')));
    await tester.pumpAndSettle();
    expect(app.section, AppSection.home);
    expect(
      find.byType(VpnGateChainEditor, skipOffstage: false),
      findsOneWidget,
    );
    app.selectSection(AppSection.proxy);
    await tester.pumpAndSettle();
    expect(app.section, AppSection.proxy);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('vpn-gate-toggle')))
          .value,
      isTrue,
    );
    expect(app.activeProfile.vpnGate.configSha256, server.configSha256);
    expect(engine.saves, 1);
  });

  testWidgets('system Back preserves the applied Gate selection', (
    tester,
  ) async {
    final engine = GateEngine();
    final app = await openGate(tester, engine);
    final node = find.byKey(ValueKey('vpn-gate-node-${server.id}'));
    await showGateControl(tester, node);
    await tester.pumpAndSettle();
    await tester.tap(node);
    await tester.pumpAndSettle();
    expect(engine.saves, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(app.section, AppSection.home);
    app.selectSection(AppSection.proxy);
    await tester.pumpAndSettle();
    expect(find.byType(VpnGateChainEditor), findsOneWidget);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('vpn-gate-toggle')))
          .value,
      isTrue,
    );
  });

  testWidgets('window resizes keep the same applied Gate selection', (
    tester,
  ) async {
    final engine = GateEngine();
    final app = await openGate(tester, engine);
    final node = find.byKey(ValueKey('vpn-gate-node-${server.id}'));
    await showGateControl(tester, node);
    await tester.pumpAndSettle();
    await tester.tap(node);
    await tester.pumpAndSettle();
    expect(engine.saves, 1);
    final state = tester.state(find.byType(VpnGateChainEditor));
    final scrollable = find
        .descendant(
          of: find.byType(VpnGateChainEditor),
          matching: find.byType(Scrollable),
        )
        .first;
    for (final width in [900.0, 700.0, 390.0, 1200.0, 390.0]) {
      tester.view.physicalSize = Size(width, 1000);
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(VpnGateChainEditor)), same(state));
      // The taller phone layout can lay the row out beyond the viewport;
      // the selection must survive regardless of where the row ends up.
      if (node.evaluate().isEmpty) {
        await tester.dragUntilVisible(node, scrollable, const Offset(0, -160));
        await tester.pumpAndSettle();
      }
      expect(
        tester.widget<RadioListTile<(String, String)>>(node).selected,
        isTrue,
      );
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);
    }
    expect(app.section, AppSection.proxy);
    expect(engine.saves, 1);
  });

  testWidgets('leaving cancels an unfinished favorite without saving it', (
    tester,
  ) async {
    final engine = GateEngine()..holdPreparation = true;
    final app = await openGate(tester, engine);
    await tester.tap(find.byKey(ValueKey('vpn-gate-favorite-${server.id}')));
    await tester.pump(const Duration(milliseconds: 20));
    expect(
      engine.nodeRequests.any((request) => request.action == 'favorite'),
      isTrue,
    );
    app.requestSettingsNavigation();
    await tester.pumpAndSettle();
    // Allow the pending node poll to observe cancellation.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(app.section, AppSection.settings);
    expect(
      find.byType(VpnGateChainEditor, skipOffstage: false),
      findsOneWidget,
    );
    expect(
      engine.nodeRequests.any((request) => request.action == 'cancel'),
      isTrue,
    );
    expect(engine.favorites, isEmpty);
    expect(engine.saves, 0);
  });
}
