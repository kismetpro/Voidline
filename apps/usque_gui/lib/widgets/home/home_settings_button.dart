import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/app_controller.dart';
import '../../ui/voidline_theme.dart';

/// The same entry point above the connection status on every viewport.
class HomeSettingsButton extends StatelessWidget {
  const HomeSettingsButton({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = controller.strings.get('settings');
    return TextButton.icon(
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
  }
}
