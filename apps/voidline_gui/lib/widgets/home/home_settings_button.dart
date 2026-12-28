import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/app_controller.dart';
import '../../ui/voidline_theme.dart';
import '../controller_selector.dart';
import '../update_panel.dart';
import '../voidline_dialog.dart';

/// The same entry point above the connection status on every viewport.
class HomeSettingsButton extends StatelessWidget {
  const HomeSettingsButton({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = controller.strings.get('settings');
    final settings = TextButton.icon(
      key: const ValueKey('home-settings'),
      onPressed: controller.requestSettingsNavigation,
      style: TextButton.styleFrom(
        backgroundColor: theme.colorScheme.sheet,
        foregroundColor: theme.colorScheme.onSurface,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        minimumSize: const Size(48, 48),
        shape: const StadiumBorder(),
      ),
      icon: Icon(
        LucideIcons.settings,
        size: 19,
        color: theme.colorScheme.primary,
      ),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    return ControllerSelector<bool>(
      controller: controller,
      selector: (app) => app.updateResult?.available ?? false,
      builder: (context, available) {
        if (!available) return settings;
        final update = controller.strings.get('update_badge');
        return Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: VoidlineSpace.xs,
          children: [
            FilledButton.tonalIcon(
              key: const ValueKey('home-update'),
              onPressed: () => _openUpdate(context),
              icon: const Icon(LucideIcons.arrowDownToLine, size: 17),
              label: Text(update, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            settings,
          ],
        );
      },
    );
  }

  Future<void> _openUpdate(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => VoidlineDialog(
      title: controller.strings.get('updates'),
      icon: LucideIcons.packageCheck,
      width: 420,
      content: ListenableBuilder(
        listenable: controller,
        builder: (context, _) =>
            UpdatePanel(controller: controller, inDialog: true),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(controller.strings.get('close')),
        ),
      ],
    ),
  );
}
