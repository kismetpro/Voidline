import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/state/app_controller.dart';
import 'package:voidline/widgets/animated_index_stack.dart';
import 'package:voidline/widgets/tv_input_scope.dart';

import 'scenarios_test.dart' show SceneEngine;
import 'ui_workflow_test.dart' show workflowHost;

const _ok = LogicalKeyboardKey.select;
final _android = TargetPlatformVariant.only(TargetPlatform.android);

Future<AppController> _start(
  WidgetTester tester, {
  Size size = const Size(1280, 720),
  bool dark = false,
  double scale = 1,
  LocalePreference locale = LocalePreference.english,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final engine = SceneEngine();
  final app = AppController(engine)
    ..localePreference = locale
    ..engineCapabilities = await engine.getCapabilities()
    ..section = AppSection.home;
  final input = TvInputController(isTv: true);
  addTearDown(app.dispose);
  addTearDown(input.dispose);
  await tester.pumpWidget(
    TvInputHost(
      controller: input,
      child: workflowHost(app, dark: dark, scale: scale, reducedMotion: false),
    ),
  );
  await tester.pumpAndSettle();
  return app;
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void _expectPower(WidgetTester tester) {
  final halo = find.byKey(const ValueKey('power-focus-ring'));
  expect(tester.widget<AnimatedOpacity>(halo).opacity, 1);
  expect(
    (Offset.zero & tester.view.physicalSize).contains(tester.getCenter(halo)),
    isTrue,
  );
}

void main() {
  for (final size in [const Size(960, 540), const Size(1280, 720)]) {
    testWidgets('TV $size starts on power and opens Settings with Select', (
      tester,
    ) async {
      final app = await _start(tester, size: size, dark: size.width == 960);
      _expectPower(tester);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      expect(
        tester
            .widget<AnimatedIndexStack>(find.byType(AnimatedIndexStack))
            .duration,
        Duration.zero,
      );
      final label = find.descendant(
        of: find.byKey(const ValueKey('home-settings')),
        matching: find.byType(Text),
      );
      Focus.of(tester.element(label)).requestFocus();
      await tester.pumpAndSettle();
      await _press(tester, _ok);
      expect(app.section, AppSection.settings);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(app.section, AppSection.home);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: _android);
  }

  for (final locale in [
    LocalePreference.arabic,
    LocalePreference.simplifiedChinese,
  ]) {
    testWidgets('TV controls stay reachable with $locale and large text', (
      tester,
    ) async {
      final app = await _start(tester, locale: locale, scale: 2);
      final settings = find.byKey(const ValueKey('home-settings'));
      await tester.ensureVisible(settings);
      await tester.pumpAndSettle();
      await tester.tap(settings);
      await tester.pumpAndSettle();
      expect(app.section, AppSection.settings);
      await tester.tap(find.byKey(const ValueKey('section-home')));
      await tester.pumpAndSettle();
      expect(app.section, AppSection.home);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: _android);
  }
}
