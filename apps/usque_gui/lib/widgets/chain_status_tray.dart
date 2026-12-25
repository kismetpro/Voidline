import 'package:material_ui/material_ui.dart';

import '../ui/voidline_theme.dart';

/// A compact, persistent tray for transient chain feedback: progress, mode
/// conflicts and save failures.
///
/// The live chain page applies every change as soon as it is chosen, so this
/// tray never offers a save or confirmation action. It only keeps an ongoing
/// operation, its cancel action or a recoverable error in view no matter how
/// far the directory or configuration list has been scrolled.
class ChainStatusTray extends StatelessWidget {
  const ChainStatusTray({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final VoidlineTokens tokens = VoidlineTokens.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: tokens.hairline)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: MediaQuery.sizeOf(context).width < 600 ? 16 : 32,
              vertical: 12,
            ),
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (var i = 0; i < children.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(height: 12),
                      children[i],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
