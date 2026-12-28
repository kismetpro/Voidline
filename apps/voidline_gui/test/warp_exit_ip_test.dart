import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/models/network_settings.dart';
import 'package:voidline/screens/advanced_settings_screen.dart';
import 'package:voidline/services/control_codec.dart';
import 'package:voidline/state/app_controller.dart';
import 'package:voidline/widgets/save_changes_bar.dart';

import 'audit_forms_test.dart' show FormEngine, decode;
import 'congestion_control_test.dart' show response;
import 'ui_workflow_test.dart' show workflowHost;
import 'warp_dns_editor_test.dart' show applyAdvanced, resetAdvanced;

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'update_checks_enabled': false,
    }),
  );

  test(
    'WARP exit is independent of the endpoint and defaults to dual stack',
    () {
      const codec = ControlCodec();
      final dual = VoidlineProfile.defaultProfile().copyWith(
        ipPolicy: IpPolicy.ipv6Only,
      );
      final v4 = dual.copyWith(warpIpv4Only: true);
      expect(networkSettingsChangedFields(dual, v4), ['warp_ipv4_only']);
      expect(decode(codec.encodeProfile(dual)).warpIpv4Only, isFalse);
      final bytes = codec.encodeProfile(v4);
      expect(bytes.sublist(bytes.length - 3), [0xf8, 1, 1]);
      expect(decode(bytes).warpIpv4Only, isTrue);
      expect(decode(bytes).ipPolicy, IpPolicy.ipv6Only);
      expect(VoidlineProfile.fromMap(v4.toMap()).warpIpv4Only, isTrue);
      expect(
        VoidlineProfile.fromMap(
          v4.toMap()..remove('warp_ipv4_only'),
        ).warpIpv4Only,
        isFalse,
      );
      expect(
        () => VoidlineProfile.fromMap(v4.toMap()..['warp_ipv4_only'] = 'true'),
        throwsFormatException,
      );
      expect(v4.resetAdvancedDefaults().warpIpv4Only, isFalse);
      final wire = (ControlPayloadWriter()..boolean(73, true)).takeBytes();
      expect(wire, [0xc8, 4, 1]);
      expect(
        codec
            .decodeResponse(response(15, wire), 'cc')
            .capabilities!
            .warpIpv4Only,
        isTrue,
      );
      expect(
        EngineCapabilities.fromMap({'warp_ipv4_only': true}).warpIpv4Only,
        isTrue,
      );
      expect(EngineCapabilities.fromMap({}).warpIpv4Only, isFalse);
    },
  );

  for (final supported in [false, true]) {
    testWidgets('WARP exit draft, apply and reset with support=$supported', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 920));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final engine = FormEngine();
      final app = AppController(engine)
        ..localePreference = LocalePreference.simplifiedChinese
        ..engineCapabilities = EngineCapabilities(
          tlsFingerprints: TlsFingerprint.values,
          automaticEndpoints: true,
          networkSettingsApplication: true,
          warpIpv4Only: supported,
        );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        workflowHost(
          app,
          scale: 2,
          home: AdvancedSettingsScreen(controller: app),
        ),
      );
      await tester.pumpAndSettle();
      final picker = find.byKey(const ValueKey('warp-exit-ip'));
      if (!supported) {
        expect(picker, findsNothing);
        return;
      }
      Set<bool> selected() =>
          tester.widget<SegmentedButton<bool>>(picker).selected;
      expect(selected(), {false});
      final ipv4 = find.descendant(of: picker, matching: find.text('仅 IPv4'));
      await tester.ensureVisible(ipv4);
      await tester.pumpAndSettle();
      await tester.tap(ipv4);
      await tester.pumpAndSettle();
      expect(selected(), {true});
      expect(app.activeProfile.warpIpv4Only, isFalse);
      expect(
        tester.widget<SaveChangesBar>(find.byType(SaveChangesBar)).dirty,
        isTrue,
      );
      await applyAdvanced(tester);
      expect(engine.savedFields, ['warp_ipv4_only']);
      expect(app.activeProfile.warpIpv4Only, isTrue);
      await resetAdvanced(tester, app, confirm: true);
      expect(selected(), {false});
      expect(app.activeProfile.warpIpv4Only, isTrue);
      await applyAdvanced(tester);
      expect(app.activeProfile.warpIpv4Only, isFalse);
      expect(tester.takeException(), isNull);
    });
  }
}
