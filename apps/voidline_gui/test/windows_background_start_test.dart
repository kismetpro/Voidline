import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voidline/app.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/screens/shell_screen.dart';

import 'app_test.dart' show EventEngineClient;

void main() {
  testWidgets(
    'a tray launch defers the shell and keeps the first Settings request',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'onboarding_complete': true,
        'update_checks_enabled': false,
      });
      const channel = MethodChannel('io.github.kismetpro.voidline/engine');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getWindowVisibility') return false;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> nativeCall(String method, Object? value) async {
        final delivered = Completer<void>();
        tester.binding.channelBuffers.push(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, value),
          ),
          (_) => delivered.complete(),
        );
        await delivered.future;
        await tester.pumpAndSettle();
      }

      final engine = EventEngineClient();
      await tester.pumpWidget(VoidlineBootstrap(engine: engine));
      await tester.pumpAndSettle();
      final shell = find.byType(ShellScreen, skipOffstage: false);
      expect(shell, findsNothing);
      expect(engine.eventControllers.single.hasListener, isTrue);
      await nativeCall('openSettings', null);
      expect(shell, findsNothing);
      await nativeCall('windowVisibilityChanged', true);
      final first = tester.state(shell);
      final controller = tester.widget<ShellScreen>(shell).controller;
      expect(controller.section, AppSection.settings);
      controller.selectSection(AppSection.home);
      await tester.pumpAndSettle();
      await nativeCall('windowVisibilityChanged', false);
      expect(tester.state(shell), same(first));
      await nativeCall('windowVisibilityChanged', true);
      expect(tester.state(shell), same(first));
      expect(controller.section, AppSection.home);
      expect(engine.eventControllers, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }),
  );
}
