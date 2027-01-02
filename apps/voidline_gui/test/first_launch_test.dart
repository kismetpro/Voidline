import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voidline/app.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/screens/shell_screen.dart';
import 'package:voidline/services/engine_client.dart';

import 'app_test.dart' show FakeEngineClient;

class _FreshEngine extends FakeEngineClient {
  int prompts = 0;
  bool homeVisible = false;

  @override
  Future<ProfileCatalog> importLegacyProfiles(
    List<VoidlineProfile> profiles,
    String activeProfileId,
  ) async {
    final catalog = await super.importLegacyProfiles(profiles, activeProfileId);
    if (provisioned) return catalog;
    return ProfileCatalog(
      profiles: catalog.profiles,
      activeProfileId: catalog.activeProfileId,
      identityStates: {activeProfileId: ProfileIdentityState.missing},
    );
  }

  @override
  Future<OnboardingPermissionState> prepareOnboardingPermissions() async {
    prompts++;
    homeVisible = find.byType(ShellScreen).evaluate().isNotEmpty;
    calls.add('notification');
    return const OnboardingPermissionState(
      notification: OnboardingNotificationPermission.notGranted,
    );
  }
}

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'update_checks_enabled': false,
    }),
  );

  testWidgets('Home registers once then prompts only for notifications', (
    tester,
  ) async {
    final engine = _FreshEngine()
      ..permissionState = const OnboardingPermissionState(
        notification: OnboardingNotificationPermission.notRequested,
      );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpWidget(VoidlineBootstrap(engine: engine));
    await tester.pumpAndSettle();
    expect(find.byType(ShellScreen), findsOneWidget);
    expect(find.text('Welcome to Voidline'), findsNothing);
    expect(engine.calls, isNot(contains('provision')));
    expect(engine.prompts, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(engine.lastProvisioningMethod, IdentityProvisioningMethod.register);
    expect(engine.calls, containsAllInOrder(['provision', 'notification']));
    expect(engine.homeVisible, isTrue);
    expect(engine.lastConnectedProfile, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('onboarding_complete'), isTrue);
    expect(prefs.containsKey('onboarding_terms_accepted'), isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(engine.prompts, 1);
    expect(engine.calls.where((c) => c == 'provision'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'a tray launch waits for the first window show and registers only once',
    (tester) async {
      const channel = MethodChannel('io.github.kismetpro.voidline/engine');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getWindowVisibility') return false;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final engine = _FreshEngine();
      await tester.pumpWidget(VoidlineBootstrap(engine: engine));
      await tester.pumpAndSettle();
      expect(find.byType(ShellScreen), findsNothing);
      expect(engine.calls, isNot(contains('provision')));
      for (final visible in [true, false, true]) {
        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('windowVisibilityChanged', visible),
          ),
          null,
        );
        await tester.pumpAndSettle();
        expect(engine.calls.where((c) => c == 'provision'), hasLength(1));
      }
      expect(engine.prompts, 0);
      expect(engine.lastConnectedProfile, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('restored accounts never trigger a second registration', (
    tester,
  ) async {
    final engine = _FreshEngine()..provisioned = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(VoidlineBootstrap(engine: engine));
    await tester.pumpAndSettle();
    expect(find.byType(ShellScreen), findsOneWidget);
    expect(engine.calls, isNot(contains('provision')));
    expect(engine.prompts, 0);
    expect(
      (await SharedPreferences.getInstance()).getBool('onboarding_complete'),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pending registration resolves without a second submission', (
    tester,
  ) async {
    final engine = _FreshEngine()
      ..initialSetupState = InitialIdentityState(
        profileId: VoidlineProfile.defaultProfileId,
        phase: InitialIdentityPhase.pending,
      );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(VoidlineBootstrap(engine: engine));
    await tester.pumpAndSettle();
    expect(find.byType(ShellScreen), findsOneWidget);
    engine
      ..initialSetupState = null
      ..provisioned = true;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(engine.calls, isNot(contains('provision')));
    expect(
      (await SharedPreferences.getInstance()).getBool('onboarding_complete'),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('setup completed while paused is confirmed on resume', (
    tester,
  ) async {
    final engine = _FreshEngine()
      ..permissionState = const OnboardingPermissionState(
        notification: OnboardingNotificationPermission.notRequested,
      )
      ..initialSetupState = InitialIdentityState(
        profileId: VoidlineProfile.defaultProfileId,
        phase: InitialIdentityPhase.pending,
      );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(VoidlineBootstrap(engine: engine));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    engine
      ..initialSetupState = null
      ..provisioned = true;
    await tester.pump(const Duration(seconds: 3));
    expect(engine.prompts, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(engine.calls, isNot(contains('provision')));
    expect(engine.prompts, 1);
    expect(find.byKey(const ValueKey('home-setup-retry')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('offline failure keeps Home available for explicit retry', (
    tester,
  ) async {
    final engine = _FreshEngine()..failProfileIdentityCreation = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(VoidlineBootstrap(engine: engine));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-settings')), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(engine.calls.where((c) => c == 'provision'), hasLength(1));
    engine.failProfileIdentityCreation = false;
    final retry = find.byKey(const ValueKey('home-setup-retry'));
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(engine.provisioned, isTrue);
    expect(retry, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
