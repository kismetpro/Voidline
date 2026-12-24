import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:usque/ui/voidline_theme.dart';
import 'package:usque/widgets/usque_logo.dart';

void main() {
  testWidgets('logo is vector, themed and keeps its requested size', (
    tester,
  ) async {
    Future<void> host(ThemeMode mode) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: VoidlineTheme.light(),
          darkTheme: VoidlineTheme.dark(),
          themeMode: mode,
          home: const Scaffold(body: UsqueLogo(size: 17)),
        ),
      );
      await tester.pumpAndSettle();
    }

    void expectVector(ColorScheme scheme) {
      expect(find.byType(Image), findsNothing);
      final customPaint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(UsqueLogo),
          matching: find.byType(CustomPaint),
        ),
      );
      expect(customPaint.painter, isNotNull);
      expect(tester.getSize(find.byType(UsqueLogo)), const Size(17, 17));
      final painter = customPaint.painter as dynamic;
      expect(
        (painter.badgeStart as Color).toARGB32(),
        scheme.primary.toARGB32(),
      );
      expect((painter.glyph as Color).toARGB32(), scheme.onPrimary.toARGB32());
      final excluded = tester.widget<ExcludeSemantics>(
        find
            .descendant(
              of: find.byType(UsqueLogo),
              matching: find.byType(ExcludeSemantics),
            )
            .last,
      );
      expect(excluded.excluding, isTrue);
    }

    await host(ThemeMode.light);
    expectVector(VoidlineTheme.light().colorScheme);
    await host(ThemeMode.dark);
    expectVector(VoidlineTheme.dark().colorScheme);
    await host(ThemeMode.system);
    expectVector(VoidlineTheme.light().colorScheme);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpAndSettle();
    expectVector(VoidlineTheme.dark().colorScheme);
  });

  testWidgets('logo follows a dynamic Monet colour scheme', (tester) async {
    final dynamicScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF2E7D32),
      dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: VoidlineTheme.light(scheme: dynamicScheme),
        home: const Scaffold(body: UsqueLogo(size: 32)),
      ),
    );
    final customPaint = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(UsqueLogo),
        matching: find.byType(CustomPaint),
      ),
    );
    final painter = customPaint.painter as dynamic;
    expect(
      (painter.badgeStart as Color).toARGB32(),
      dynamicScheme.primary.toARGB32(),
    );
  });

  testWidgets('standalone logo supplies exactly one accessible label', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: VoidlineTheme.light(),
          home: const UsqueLogo(size: 40, semanticLabel: 'Voidline'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Voidline'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });

  test('vector mark path stays inside its 64-unit design box', () {
    final bounds = VoidlineLogoMark.buildPath().getBounds();
    expect(bounds.left, greaterThanOrEqualTo(0));
    expect(bounds.top, greaterThanOrEqualTo(0));
    expect(bounds.right, lessThanOrEqualTo(64));
    expect(bounds.bottom, lessThanOrEqualTo(64));
    expect(VoidlineLogoMark.svgAsset, endsWith('voidline-logo.svg'));
    expect(VoidlineLogoMark.glyphAsset, endsWith('voidline-mark.svg'));
  });
}
