import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voidline/core/app_strings.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/screens/home_screen.dart';
import 'package:voidline/state/app_controller.dart';
import 'package:voidline/ui/components.dart';
import 'package:voidline/ui/voidline_theme.dart';
import 'package:voidline/widgets/animated_index_stack.dart';
import 'package:voidline/widgets/connection_ring.dart';
import 'package:voidline/widgets/country_flag.dart';
import 'package:voidline/widgets/window_titlebar.dart';
import 'app_test.dart' show FakeEngineClient;
import 'ui_workflow_test.dart' show workflowHost;

Widget shell(Widget child) => MaterialApp(
  theme: VoidlineTheme.light(),
  home: Scaffold(body: child),
);

void main() {
  for (final duration in [Duration.zero, const Duration(milliseconds: 300)]) {
    testWidgets(
      'inactive section releases focus before fade completes: $duration',
      (tester) async {
        final oldFocus = FocusNode(), newFocus = FocusNode();
        var oldCalls = 0, newCalls = 0;
        Widget page(int index) => shell(
          AnimatedIndexStack(
            index: index,
            duration: duration,
            children: [
              TextButton(
                focusNode: oldFocus,
                onPressed: () => oldCalls++,
                child: const Text('Old action'),
              ),
              TextButton(
                focusNode: newFocus,
                onPressed: () => newCalls++,
                child: const Text('New action'),
              ),
            ],
          ),
        );
        await tester.pumpWidget(page(0));
        oldFocus.requestFocus();
        await tester.pump();
        expect(oldFocus.hasFocus, isTrue);
        await tester.pumpWidget(page(1));
        await tester.pump();
        expect(oldFocus.hasFocus, isFalse);
        newFocus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(oldCalls, 0);
        expect(newCalls, 1);
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
        oldFocus.dispose();
        newFocus.dispose();
      },
    );
  }

  testWidgets('RTL body keeps native caption buttons at the physical right', (
    tester,
  ) async {
    final strings = AppStrings(LocalePreference.english);
    await tester.pumpWidget(
      shell(
        Directionality(
          textDirection: TextDirection.rtl,
          child: Column(
            children: [
              WindowTitleBar(
                strings: strings,
                phase: ConnectionPhase.disconnected,
              ),
              const Text('Body', key: ValueKey('body-direction')),
            ],
          ),
        ),
      ),
    );
    final title = tester.getRect(find.byType(WindowTitleBar));
    Rect button(String key) => tester.getRect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == strings.get(key),
      ),
    );
    expect(button('window_close').right, title.right);
    expect(button('window_close').width, kWindowCaptionButtonWidth);
    expect(
      button('window_maximize').right,
      title.right - kWindowCaptionButtonWidth,
    );
    expect(
      button('window_minimize').right,
      title.right - 2 * kWindowCaptionButtonWidth,
    );
    expect(
      Directionality.of(
        tester.element(find.byKey(const ValueKey('body-direction'))),
      ),
      TextDirection.rtl,
    );
  });

  testWidgets(
    'reduced motion stops an active scan and lock transition immediately',
    (tester) async {
      Widget page(bool reduced, ConnectionPhase phase) => shell(
        MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: ConnectionRing(
            phase: phase,
            busy: false,
            actionLabel: 'Connect',
            onPressed: () {},
          ),
        ),
      );
      await tester.pumpWidget(page(false, ConnectionPhase.connectingH3));
      final animation = tester
          .widgetList<AnimatedBuilder>(
            find.descendant(
              of: find.byType(ConnectionRing),
              matching: find.byType(AnimatedBuilder),
            ),
          )
          .map((widget) => widget.animation)
          .whereType<AnimationController>()
          .first;
      expect(animation.isAnimating, isTrue);
      await tester.pumpWidget(page(true, ConnectionPhase.connectingH3));
      expect(animation.isAnimating, isFalse);
      expect(animation.value, 1);
      await tester.pumpWidget(page(false, ConnectionPhase.connectingH3));
      expect(animation.isAnimating, isTrue);
      await tester.pumpWidget(page(false, ConnectionPhase.connected));
      expect(animation.isAnimating, isTrue);
      await tester.pumpWidget(page(true, ConnectionPhase.connected));
      expect(animation.isAnimating, isFalse);
      expect(animation.value, 1);
      await tester.pumpWidget(page(false, ConnectionPhase.connected));
      expect(animation.isAnimating, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Home information centre shows the exit IP and protocol without interface noise',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final app = AppController(FakeEngineClient())
        ..localePreference = LocalePreference.english;
      addTearDown(app.dispose);
      app.sharedNetwork = app.sharedNetwork.copyWith(
        frontends: const FrontendSettings(
          tunnel: false,
          socks5: false,
          http: false,
        ),
      );
      app.snapshot = const EngineSnapshot(
        phase: ConnectionPhase.connected,
        transport: 'HTTP/3',
        addressFamily: 'IPv4',
        downloadedBytes: 3072,
        uploadedBytes: 1024,
        exit: ExitInfo(
          country: 'Singapore',
          countryCode: 'SG',
          ipv4: '198.51.100.10',
          ipv6: '2001:db8::10',
        ),
        frontends: [
          FrontendRuntimeStatus(
            kind: FrontendKind.http,
            phase: FrontendPhase.active,
            listeners: ['127.0.0.1:8080'],
          ),
          FrontendRuntimeStatus(
            kind: FrontendKind.socks5,
            phase: FrontendPhase.active,
            listeners: ['127.0.0.1:1080'],
          ),
          FrontendRuntimeStatus(
            kind: FrontendKind.systemProxy,
            phase: FrontendPhase.active,
          ),
        ],
      );
      Widget page() => workflowHost(app, home: HomeScreen(controller: app));
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(find.text('Traffic'), findsNothing);
      expect(find.text('Connection details'), findsNothing);
      expect(find.byKey(const ValueKey('home-status')), findsNothing);
      final info = find.byKey(const ValueKey('home-traffic'));
      Finder infoText(String value) =>
          find.descendant(of: info, matching: find.text(value));
      expect(
        find.widgetWithText(SelectableText, '198.51.100.10'),
        findsOneWidget,
      );
      expect(find.widgetWithText(SelectableText, '2001:db8::10'), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('home-desktop-protocol')))
            .data,
        'HTTP/3 · IPv4',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('home-desktop-total-traffic')),
            )
            .data,
        formatBytes(4096),
      );
      expect(find.textContaining('Singapore'), findsOneWidget);
      expect(find.text('ip.sb'), findsNothing);
      expect(
        find.descendant(of: info, matching: find.byType(CountryFlag)),
        findsNothing,
      );
      expect(
        find.descendant(of: info, matching: find.byType(InlineStatus)),
        findsNothing,
      );
      for (final name in ['HTTP', 'SOCKS5', 'System proxy']) {
        expect(infoText(name), findsNothing);
      }
      expect(
        find.byKey(const ValueKey('home-enabled-interfaces')),
        findsNothing,
      );
      for (final exit in const [
        ExitInfo(ipv4: '198.51.100.10'),
        ExitInfo(ipv6: '2001:db8::10'),
        ExitInfo(ipv4: '198.51.100.10', ipv6: '  '),
      ]) {
        app.snapshot = EngineSnapshot(
          phase: ConnectionPhase.connected,
          exit: exit,
        );
        await tester.pumpWidget(page());
        await tester.pumpAndSettle();
        expect(find.byType(MonoValue), findsOneWidget);
        expect(
          find.descendant(of: info, matching: find.byType(EmptyValue)),
          findsNothing,
        );
      }
      app.snapshot = const EngineSnapshot(
        phase: ConnectionPhase.disconnected,
        exit: ExitInfo(ipv4: '198.51.100.10', ipv6: '2001:db8::10'),
      );
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(find.byType(MonoValue), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('home-desktop-exit-ip')))
            .data,
        '—',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('desktop Location keeps its icon and shows flag before country', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1020, 728));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final app = AppController(FakeEngineClient())
      ..localePreference = LocalePreference.english;
    addTearDown(app.dispose);
    // Cloudflare reports only the code; its name comes from the catalogue.
    for (final (country, code, label) in [
      ('United States', 'US', 'United States'),
      (null, 'US', 'United States'),
      ('  ', null, app.strings.get('home_exit_unknown')),
    ]) {
      app.snapshot = EngineSnapshot(
        phase: ConnectionPhase.connected,
        transport: 'HTTP/3',
        addressFamily: 'IPv4',
        connectedAt: DateTime.now().subtract(const Duration(minutes: 2)),
        exit: ExitInfo(city: 'New York', country: country, countryCode: code),
      );
      await tester.pumpWidget(workflowHost(app));
      await tester.pumpAndSettle();
      final location = find.byKey(const ValueKey('home-exit-location'));
      final icon = find.descendant(
        of: location,
        matching: find.byIcon(LucideIcons.mapPin),
      );
      final flag = find.descendant(
        of: location,
        matching: find.byType(CountryFlag),
      );
      final value = find.descendant(
        of: location,
        matching: find.textContaining(label),
      );
      expect(icon, findsOneWidget);
      expect(flag, findsOneWidget);
      expect(value, findsOneWidget);
      expect(find.textContaining('New York'), findsNothing);
      expect(tester.getRect(icon).right, lessThan(tester.getRect(flag).left));
      // The flag leads the line that names the country.
      expect(
        tester.getRect(flag).left,
        closeTo(tester.getRect(value).left, 0.5),
      );
      expect(find.text('Duration'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('home-desktop-protocol')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
