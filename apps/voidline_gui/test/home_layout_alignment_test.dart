import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/screens/home_screen.dart';
import 'package:voidline/state/app_controller.dart';
import 'package:voidline/ui/components.dart';
import 'package:voidline/widgets/connection_ring.dart';
import 'package:voidline/widgets/home_desktop_controls.dart';

import 'ui_workflow_test.dart' show WorkflowEngine, pumpWorkflow, workflowHost;

Future<AppController> _home(WidgetTester tester, Size size) async {
  final app = await pumpWorkflow(
    tester,
    WorkflowEngine(),
    section: AppSection.home,
    size: size,
  );
  await tester.pumpWidget(workflowHost(app, home: HomeScreen(controller: app)));
  await tester.pumpAndSettle();
  return app;
}

void main() {
  testWidgets(
    'desktop home omits its redundant page heading',
    (tester) async {
      final app = await _home(tester, const Size(1040, 760));
      expect(find.text(app.strings.get('home')), findsNothing);
      expect(
        tester.widget<PageFrame>(find.byType(PageFrame)).showHeading,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'desktop quick controls share the session row only on wide windows',
    (tester) async {
      for (final size in const [Size(1020, 688), Size(1280, 900)]) {
        final app = await _home(tester, size);
        Rect card(Finder child) => tester.getRect(
          find.ancestor(of: child, matching: find.byType(Panel)).first,
        );
        expect(find.text(app.strings.get('auto_connect')), findsNothing);
        final session = card(find.byType(ConnectionRing));
        final outputs = card(find.byType(HomeDesktopControls));
        final traffic = tester.getRect(
          find.byKey(const ValueKey('home-traffic')),
        );
        if (size.width >= 1044) {
          expect(outputs.left, greaterThan(session.right));
          expect(outputs.top, closeTo(session.top, .5));
          expect(outputs.bottom, closeTo(session.bottom, .5));
        } else {
          expect(outputs.top, greaterThan(session.bottom));
          expect(outputs.left, closeTo(session.left, .5));
          expect(outputs.right, closeTo(session.right, .5));
        }
        expect(traffic.top, greaterThan(outputs.bottom));
        expect(traffic.left, moreOrLessEquals(session.left, epsilon: 0.5));
        expect(traffic.right, moreOrLessEquals(outputs.right, epsilon: 0.5));
        for (final (title, hint) in [
          ('TUN', 'home_tun_hint'),
          ('System proxy', 'home_system_proxy_hint'),
        ]) {
          expect(
            tester.getTopLeft(find.text(app.strings.get(hint))).dx,
            tester.getTopLeft(find.text(title)).dx,
            reason: title,
          );
        }
        // Switches sit at one size on every page.
        for (final key in ['tun', 'system-proxy']) {
          expect(
            find.ancestor(
              of: find.byKey(ValueKey('home-$key-switch')),
              matching: find.byType(Transform),
            ),
            findsNothing,
          );
        }
        expect(tester.takeException(), isNull);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('a narrow Windows window stacks the desktop sections', (
    tester,
  ) async {
    for (final width in const [520.0, 600.0, 759.0]) {
      await _home(tester, Size(width, 900));
      for (final key in [
        'home-tun-switch',
        'home-system-proxy-switch',
        'home-exit-location',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      expect(
        find.byKey(const ValueKey('mobile-connection-section')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('narrow Android keeps the phone layout', (tester) async {
    await _home(tester, const Size(390, 900));
    expect(
      find.byKey(const ValueKey('mobile-connection-section')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('home-tun-switch')), findsNothing);
  });
}
