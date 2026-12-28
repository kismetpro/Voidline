import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voidline/app.dart';
import 'package:voidline/screens/onboarding_screen.dart';
import 'package:voidline/screens/shell_screen.dart';
import 'package:voidline/state/app_controller.dart';
import 'package:voidline/ui/voidline_theme.dart';
import 'package:voidline/widgets/voidline_logo.dart';

import 'app_test.dart' show FakeEngineClient, advanceToOnboardingIdentity;

const Size _desktop = Size(1280, 900);

void _useSize(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _finishSetup(WidgetTester tester) async {
  await advanceToOnboardingIdentity(tester);
  final finish = find.widgetWithText(FilledButton, 'Finish setup');
  await tester.ensureVisible(finish);
  await tester.pumpAndSettle();
  await tester.tap(finish);
}

/// Pumps single frames until the shell has been added to the tree.
Future<void> _pumpUntilShell(WidgetTester tester) async {
  for (var frame = 0; frame < 50; frame++) {
    await tester.pump(const Duration(milliseconds: 1));
    if (find.byType(ShellScreen).evaluate().isNotEmpty) return;
  }
  fail('The shell never appeared after setup completed.');
}

Finder _setupLogo() => find.descendant(
  of: find.byType(OnboardingScreen),
  matching: find.byType(VoidlineLogo),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('completing setup hands over to the shell without input', (
    tester,
  ) async {
    _useSize(tester, _desktop);
    await tester.pumpWidget(VoidlineBootstrap(engine: FakeEngineClient()));
    await tester.pumpAndSettle();
    await _finishSetup(tester);
    await _pumpUntilShell(tester);

    // Both screens share the frame, and setup can no longer be reached.
    expect(find.byType(OnboardingScreen), findsOneWidget);
    for (final matcher in <bool Function(Widget)>[
      (widget) => widget is IgnorePointer && widget.ignoring,
      (widget) => widget is ExcludeFocus && widget.excluding,
      (widget) => widget is ExcludeSemantics && widget.excluding,
    ]) {
      expect(
        find.ancestor(
          of: find.byType(OnboardingScreen),
          matching: find.byWidgetPredicate(matcher),
        ),
        findsOneWidget,
      );
    }
    expect(find.text('Finish setup').hitTestable(), findsNothing);
    // Setup holds its last frame instead of showing the account it just
    // created.
    expect(find.text('Continue with saved account'), findsNothing);
    expect(find.text('Your saved WARP account is ready.'), findsNothing);

    await tester.pump(const Duration(milliseconds: 360));
    expect(find.byType(OnboardingScreen), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.byType(OnboardingScreen), findsNothing);
    expect(find.byType(ShellScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reduced motion opens the shell directly', (tester) async {
    _useSize(tester, _desktop);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(VoidlineBootstrap(engine: FakeEngineClient()));
    await tester.pumpAndSettle();
    await _finishSetup(tester);
    await _pumpUntilShell(tester);

    expect(find.byType(OnboardingScreen), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the setup brand pane folds away completely', (tester) async {
    _useSize(tester, _desktop);
    final app = AppController(FakeEngineClient());
    addTearDown(app.dispose);
    Future<Rect> setupLogoAt(double exit) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: VoidlineTheme.light(),
          home: OnboardingScreen(
            controller: app,
            exit: exit == 0 ? null : AlwaysStoppedAnimation<double>(exit),
          ),
        ),
      );
      await tester.pump();
      return tester.getRect(_setupLogo());
    }

    expect(await setupLogoAt(0), const Rect.fromLTWH(48, 48, 72, 72));
    await setupLogoAt(1);
    expect(
      find.ancestor(
        of: _setupLogo(),
        matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0),
      ),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
