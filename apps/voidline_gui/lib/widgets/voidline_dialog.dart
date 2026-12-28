import 'package:material_ui/material_ui.dart';

import '../ui/voidline_theme.dart';

/// The confirm button of a destructive [VoidlineDialog].
ButtonStyle dangerButtonStyle(BuildContext context) => FilledButton.styleFrom(
  backgroundColor: VoidlineTokens.of(context).danger,
  foregroundColor: Theme.of(context).colorScheme.onError,
);

/// The Material 3 Expressive dialog surface used across the app.
///
/// A tonal icon plate, an emphasized title and generous surface insets keep
/// the content primary. Destructive operations keep their semantic colour and
/// explicit confirmation.
class VoidlineDialog extends StatelessWidget {
  const VoidlineDialog({
    required this.icon,
    required this.title,
    required this.content,
    required this.actions,
    this.subtitle,
    this.width = 480,
    this.danger = false,
    this.scrollable = true,
    this.scrollTitle = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget content;
  final List<Widget> actions;
  final double width;
  final bool danger;
  final bool scrollable;

  /// Keep tall headings in the scroll area when the keyboard reduces space.
  final bool scrollTitle;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final VoidlineTokens tokens = VoidlineTokens.of(context);
    final Color accent = danger ? tokens.danger : scheme.primary;
    final Color plate = danger
        ? scheme.errorContainer
        : scheme.primaryContainer;
    final Color onPlate = danger
        ? scheme.onErrorContainer
        : scheme.onPrimaryContainer;

    return AlertDialog(
      scrollable: scrollTitle,
      iconPadding: const EdgeInsets.fromLTRB(28, 28, 24, 0),
      titlePadding: const EdgeInsets.fromLTRB(28, 16, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(28, 20, 28, 0),
      actionsPadding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
      icon: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: plate,
            borderRadius: BorderRadius.circular(VoidlineRadii.control + 2),
          ),
          child: Icon(icon, size: 26, color: onPlate),
        ),
      ),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
              color: danger ? accent : scheme.onSurface,
            ),
          ),
          if (subtitle case final subtitle?) ...<Widget>[
            const SizedBox(height: 5),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
      content: SizedBox(
        width: width,
        child: scrollable && !scrollTitle
            ? SingleChildScrollView(child: content)
            : content,
      ),
      actions: actions,
    );
  }
}

/// Related dialog fields use spacing, not a nested card surface.
class DialogGroup extends StatelessWidget {
  const DialogGroup({
    required this.child,
    this.padding = const EdgeInsets.symmetric(vertical: 16),
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(padding: padding, child: child);
}
