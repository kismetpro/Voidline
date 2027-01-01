import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voidline/models/app_models.dart';
import 'package:voidline/screens/about_screen.dart';
import 'package:voidline/ui/components.dart';

import 'settings_navigation.dart';
import 'ui_workflow_test.dart' show WorkflowEngine, pumpWorkflow, workflowHost;

void main() {
  final search = find.byKey(const ValueKey('settings-search'));
  final about = find.byKey(const ValueKey('settings-about'));
  final accounts = find.byKey(const ValueKey('settings-accounts'));

  testWidgets(
    'filtered rows open the same page and retain the query on return',
    (tester) async {
      final engine = WorkflowEngine();
      final app = await pumpWorkflow(
        tester,
        engine,
        section: AppSection.settings,
        size: const Size(375, 812),
      );
      await tester.enterText(search, '  aBout   voidline ');
      await tester.pumpAndSettle();
      expect(about.hitTestable(), findsOneWidget);
      expect(accounts, findsNothing);
      await tester.tap(about);
      await tester.pumpAndSettle();
      expect(find.byType(AboutScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(about.hitTestable(), findsOneWidget);
      expect(accounts, findsNothing);
      await tester.enterText(search, 'xxxyyyzzz');
      await tester.pumpAndSettle();
      expect(find.text(app.strings.get('settings_no_results')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('settings-search-clear')));
      await tester.pumpAndSettle();
      expect(accounts, findsOneWidget);
      expect(engine.writes, 0);
    },
  );

  testWidgets(
    'localized filters open the matching category and hide empty groups at 200%',
    (tester) async {
      final app = await pumpWorkflow(
        tester,
        WorkflowEngine(),
        section: AppSection.settings,
        size: const Size(320, 568),
      );
      app.localePreference = LocalePreference.simplifiedChinese;
      await tester.pumpWidget(workflowHost(app, scale: 2, dark: true));
      await tester.pumpAndSettle();
      await tester.enterText(search, app.strings.get('language'));
      await tester.pumpAndSettle();
      expect(find.byType(VoidlineDropdown<LocalePreference>), findsNothing);
      expect(about, findsNothing);
      expect(find.text(app.strings.get('tools_group')), findsNothing);
      await openCategory(tester, 'appearance');
      expect(find.byType(VoidlineDropdown<LocalePreference>), findsOneWidget);
      await backToCategories(tester);
      expect(
        tester.widget<TextField>(search).controller!.text,
        app.strings.get('language'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop Find reaches the search field from the bottom and Escape clears it',
    (tester) async {
      await pumpWorkflow(
        tester,
        WorkflowEngine(),
        section: AppSection.settings,
      );
      await tester.ensureVisible(about);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(search.hitTestable(), findsOneWidget);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      await tester.enterText(search, 'LANGUAGE');
      await tester.pumpAndSettle();
      expect(accounts, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(accounts, findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
