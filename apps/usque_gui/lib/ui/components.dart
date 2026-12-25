import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_expressive/components.dart';
import 'package:material_ui/material_ui.dart';

import 'voidline_motion.dart';
import 'voidline_theme.dart';

/// Scrolling frame shared by every section: a large Material 3 expressive
/// title, an optional header slot, and a width-limited content column.
class PageFrame extends StatelessWidget {
  const PageFrame({
    required this.title,
    this.child,
    this.slivers,
    this.subtitle,
    this.header,
    this.titleWidget,
    this.showHeading = true,
    this.fillViewport = false,
    this.contentWidth = maxContentWidth,
    this.actions = const <Widget>[],
    this.backLabel,
    super.key,
  }) : assert((child == null) != (slivers == null)),
       assert(!fillViewport || child != null);

  final String title;
  final Widget? child;
  final List<Widget>? slivers;
  final String? subtitle;
  final Widget? header;
  final Widget? titleWidget;
  final bool showHeading;
  final bool fillViewport;
  final double contentWidth;
  final List<Widget> actions;

  /// When set, renders a back action above the title for subpages embedded in
  /// a section navigator.
  final String? backLabel;

  static const double maxContentWidth = 1120;
  static const double _bottomMargin = 34;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final double gutter = MediaQuery.sizeOf(context).width < 600 ? 16 : 32;
    Widget content(double minHeight) => SliverToBoxAdapter(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: contentWidth,
            minHeight: minHeight,
          ),
          child: child,
        ),
      ),
    );
    return Material(
      color: VoidlineTokens.of(context).canvas,
      child: CustomScrollView(
        key: PageStorageKey<String>(title),
        slivers: <Widget>[
          if (showHeading)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(gutter, gutter, gutter, 18),
              sliver: SliverToBoxAdapter(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: contentWidth),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final Widget heading = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            if (backLabel != null) ...<Widget>[
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: TextButton.icon(
                                  onPressed: () =>
                                      Navigator.of(context).maybePop(),
                                  icon: const Icon(
                                    LucideIcons.arrowLeftDir,
                                    size: 18,
                                  ),
                                  label: Text(backLabel!),
                                  style: TextButton.styleFrom(
                                    alignment: AlignmentDirectional.centerStart,
                                    padding:
                                        const EdgeInsetsDirectional.fromSTEB(
                                          4,
                                          10,
                                          16,
                                          10,
                                        ),
                                    foregroundColor: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                            ],
                            if (header != null) ...<Widget>[
                              header!,
                              const SizedBox(height: 18),
                            ],
                            titleWidget ??
                                Text(
                                  title,
                                  style: theme.textTheme.headlineMedium
                                      ?.copyWith(letterSpacing: -0.5),
                                ),
                            if (subtitle != null) ...<Widget>[
                              const SizedBox(height: 8),
                              Text(
                                subtitle!,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ],
                        );
                        if (actions.isEmpty) {
                          return SizedBox(
                            width: double.infinity,
                            child: heading,
                          );
                        }
                        if (constraints.maxWidth < 560 ||
                            MediaQuery.textScalerOf(context).scale(14) > 21) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              heading,
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: actions,
                              ),
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: <Widget>[
                            Expanded(child: heading),
                            const SizedBox(width: 16),
                            Wrap(spacing: 8, runSpacing: 8, children: actions),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              showHeading ? 0 : gutter,
              gutter,
              _bottomMargin,
            ),
            sliver: slivers != null
                ? SliverLayoutBuilder(
                    builder: (context, constraints) => SliverPadding(
                      padding: EdgeInsets.symmetric(
                        horizontal:
                            (constraints.crossAxisExtent - contentWidth).clamp(
                              0,
                              double.infinity,
                            ) /
                            2,
                      ),
                      sliver: SliverMainAxisGroup(slivers: slivers!),
                    ),
                  )
                : fillViewport
                ? SliverLayoutBuilder(
                    builder: (context, constraints) => content(
                      math.max(
                        0,
                        constraints.viewportMainAxisExtent -
                            constraints.precedingScrollExtent -
                            _bottomMargin,
                      ),
                    ),
                  )
                : content(0),
          ),
        ],
      ),
    );
  }
}

/// A full-screen route pushed over the shell, using a Material 3 back action
/// above the page's large title.
class SubPage extends StatelessWidget {
  const SubPage({
    required this.title,
    required this.backLabel,
    this.child,
    this.slivers,
    this.subtitle,
    this.actions = const <Widget>[],
    this.bottomBar,
    this.contentWidth = PageFrame.maxContentWidth,
    super.key,
  }) : assert((child == null) != (slivers == null));

  final String title;
  final String backLabel;
  final Widget? child;
  final List<Widget>? slivers;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? bottomBar;
  final double contentWidth;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      bottomNavigationBar: bottomBar,
      body: SafeArea(
        child: PageFrame(
          contentWidth: contentWidth,
          title: title,
          subtitle: subtitle,
          actions: actions,
          header: Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(LucideIcons.arrowLeftDir, size: 18),
              label: Text(backLabel),
              style: TextButton.styleFrom(
                alignment: AlignmentDirectional.centerStart,
                padding: const EdgeInsetsDirectional.fromSTEB(4, 10, 16, 10),
                foregroundColor: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
          slivers: slivers,
          child: child,
        ),
      ),
    );
  }
}

/// A vertical run of panels under one gap value.
class PanelStack extends StatelessWidget {
  const PanelStack({required this.children, this.spacing = 16, super.key});

  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int index = 0; index < children.length; index++) ...<Widget>[
          if (index != 0) SizedBox(height: spacing),
          children[index],
        ],
      ],
    );
  }
}

/// A stretched column whose last child is offered the height its siblings
/// leave under the column's minimum, up to [maxLastExtent].
class FillColumn extends MultiChildRenderObjectWidget {
  const FillColumn({
    required super.children,
    this.maxLastExtent = double.infinity,
    super.key,
  });

  final double maxLastExtent;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFillColumn(maxLastExtent);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderFillColumn).maxLastExtent = maxLastExtent;
  }
}

class _FillColumnParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderFillColumn extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FillColumnParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FillColumnParentData> {
  _RenderFillColumn(this._maxLastExtent);

  double _maxLastExtent;
  set maxLastExtent(double value) {
    if (value == _maxLastExtent) return;
    _maxLastExtent = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FillColumnParentData) {
      child.parentData = _FillColumnParentData();
    }
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    var offset = 0.0;
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as _FillColumnParentData;
      final minHeight = child == lastChild
          ? (constraints.minHeight - offset).clamp(0.0, _maxLastExtent)
          : 0.0;
      child.layout(
        BoxConstraints(minWidth: width, maxWidth: width, minHeight: minHeight),
        parentUsesSize: true,
      );
      data.offset = Offset(0, offset);
      offset += child.size.height;
      child = data.nextSibling;
    }
    size = constraints.constrain(Size(width, offset));
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      defaultComputeDistanceToFirstActualBaseline(baseline);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// An open content region. Grouping comes from its heading and spacing, never
/// from a background, outline or elevation.
class ContentSection extends StatelessWidget {
  const ContentSection({
    this.title,
    this.icon,
    this.subtitle,
    this.trailing,
    this.children = const <Widget>[],
    this.child,
    this.gap = 16,
    this.padding = EdgeInsets.zero,
    super.key,
  }) : assert(child == null || children.length == 0);

  final String? title;
  final IconData? icon;
  final String? subtitle;
  final Widget? trailing;
  final List<Widget> children;
  final Widget? child;
  final double gap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null) ...[
          ContentHeading(
            title: title!,
            icon: icon,
            subtitle: subtitle,
            trailing: trailing,
          ),
          if (child != null || children.isNotEmpty) SizedBox(height: gap),
        ],
        if (child != null) child! else ...children,
      ],
    ),
  );
}

/// Section heading used above open content.
class ContentHeading extends StatelessWidget {
  const ContentHeading({
    required this.title,
    this.icon,
    this.subtitle,
    this.trailing,
    super.key,
  });

  final String title;
  final IconData? icon;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (icon != null) ...[
          RowLeadingIcon(icon!, size: 32),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: theme.textTheme.titleMedium),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    if (trailing == null) return heading;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (trailing is! Icon &&
            (constraints.maxWidth < 360 ||
                MediaQuery.textScalerOf(context).scale(14) > 21)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [heading, const SizedBox(height: 8), trailing!],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: heading),
            const SizedBox(width: 16),
            if (trailing is Icon)
              trailing!
            else
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * 0.45,
                ),
                child: trailing!,
              ),
          ],
        );
      },
    );
  }
}

/// A grouped Material 3 tonal list surface, with separators only between
/// neighbouring entries.
class ContentList extends StatelessWidget {
  const ContentList({required this.children, super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return M3ECard(
      variant: M3ECardVariant.filled,
      padding: EdgeInsets.zero,
      elevation: 0,
      borderRadius: BorderRadius.circular(VoidlineRadii.card),
      color: scheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var index = 0; index < children.length; index++) ...[
              if (index > 0)
                Divider(
                  height: 1,
                  indent: RowInsets.horizontal,
                  endIndent: RowInsets.horizontal,
                  color: VoidlineTokens.of(context).hairline,
                ),
              children[index],
            ],
          ],
        ),
      ),
    );
  }
}

/// Insets shared by every list row.
abstract final class RowInsets {
  static const double horizontal = 16;
  static const double textIndent = 32;
  static const EdgeInsets tile = EdgeInsets.symmetric(
    horizontal: horizontal,
    vertical: 4,
  );
  static const EdgeInsets row = EdgeInsets.symmetric(
    horizontal: horizontal,
    vertical: 12,
  );
}

/// A group of rows under a quiet label, with the rows inside one tonal card.
class ContentGroup extends StatelessWidget {
  const ContentGroup({
    required this.title,
    required this.children,
    this.hint,
    super.key,
  });

  final String title;
  final String? hint;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: RowInsets.horizontal),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (hint != null) ...[const SizedBox(height: 3), HintText(hint!)],
            ],
          ),
        ),
        const SizedBox(height: 8),
        ContentList(children: children),
      ],
    );
  }
}

/// A [ContentGroup] holding one form entry.
class FormGroup extends StatelessWidget {
  const FormGroup({
    required this.title,
    required this.children,
    this.hint,
    super.key,
  });

  final String title;
  final String? hint;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ContentGroup(
    title: title,
    hint: hint,
    children: [ContentSection(padding: RowInsets.row, children: children)],
  );
}

/// A navigation/action row with Material ink feedback and a focus outline.
class ActionRow extends StatefulWidget {
  const ActionRow({
    required this.child,
    required this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    this.minHeight = 56,
    super.key,
  });
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final double minHeight;

  @override
  State<ActionRow> createState() => _ActionRowState();
}

class _ActionRowState extends State<ActionRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      enabled: widget.onTap != null,
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(VoidlineRadii.control),
          side: BorderSide(
            width: 2,
            color: _focused ? scheme.primary : Colors.transparent,
          ),
        ),
        child: InkWell(
          onTap: widget.onTap,
          onFocusChange: (focused) => setState(() => _focused = focused),
          borderRadius: BorderRadius.circular(VoidlineRadii.control),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: widget.minHeight),
            child: Padding(padding: widget.padding, child: widget.child),
          ),
        ),
      ),
    );
  }
}

/// A settings row that opens another page or system screen.
class LinkRow extends StatelessWidget {
  const LinkRow({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.details,
    this.value,
    this.valueKey,
    this.status,
    this.padding = RowInsets.row,
    this.external = false,
    super.key,
  }) : assert(value == null || status == null);

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? details;
  final String? value;
  final Key? valueKey;
  final Widget? status;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final bool external;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final summaryStyle = theme.textTheme.bodySmall?.copyWith(color: muted);
    Widget valueText() =>
        status ??
        Text(
          value!,
          key: valueKey,
          style: theme.textTheme.labelLarge?.copyWith(color: muted),
        );
    final hasValue = value != null || status != null;
    return ActionRow(
      padding: padding,
      onTap: onTap,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stacked =
              hasValue &&
              (constraints.maxWidth < 480 ||
                  MediaQuery.textScalerOf(context).scale(14) > 21);
          return Row(
            children: [
              RowLeadingIcon(icon),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    if (subtitle != null) ...[
                      const SizedBox(height: 4),
                      Text(subtitle!, style: summaryStyle),
                    ],
                    if (details != null) ...[
                      const SizedBox(height: 4),
                      DefaultTextStyle.merge(
                        style: summaryStyle,
                        child: details!,
                      ),
                    ],
                    if (stacked) ...[const SizedBox(height: 6), valueText()],
                  ],
                ),
              ),
              if (hasValue && !stacked) ...[
                const SizedBox(width: 16),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.4,
                  ),
                  child: valueText(),
                ),
              ],
              const SizedBox(width: 8),
              ExcludeSemantics(
                child: Icon(
                  external
                      ? LucideIcons.externalLink
                      : LucideIcons.chevronRightDir,
                  size: 20,
                  color: muted,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Explanatory copy under a control.
class HintText extends StatelessWidget {
  const HintText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// One choice in a [VoidlineDropdown].
class VoidlineDropdownEntry<T> {
  const VoidlineDropdownEntry(
    this.value,
    this.label, {
    this.enabled = true,
    this.leadingIcon,
  });

  final T value;
  final String label;
  final bool enabled;
  final Widget? leadingIcon;
}

/// A Material Design 3 [DropdownMenu] styled as an app form field.
///
/// The menu is select-only: tapping opens the native Material 3 menu instead
/// of enabling free text editing. The selected value stays controlled by the
/// parent; external changes are mirrored into the field text.
class VoidlineDropdown<T> extends StatefulWidget {
  const VoidlineDropdown({
    required this.value,
    required this.entries,
    required this.onChanged,
    this.label,
    this.hintText,
    this.helperText,
    this.errorText,
    this.enabled = true,
    this.focusNode,
    this.semanticLabel,
    super.key,
  });

  final T? value;
  final List<VoidlineDropdownEntry<T>> entries;
  final ValueChanged<T>? onChanged;
  final String? label;
  final String? hintText;
  final String? helperText;
  final String? errorText;
  final bool enabled;
  final FocusNode? focusNode;
  final String? semanticLabel;

  @override
  State<VoidlineDropdown<T>> createState() => _VoidlineDropdownState<T>();
}

class _VoidlineDropdownState<T> extends State<VoidlineDropdown<T>> {
  late final TextEditingController _controller = TextEditingController(
    text: _labelFor(widget.value),
  );
  final MenuController _menuController = MenuController();
  final FocusNode _trailingFocus = FocusNode(
    skipTraversal: true,
    canRequestFocus: false,
    debugLabel: 'dropdown trailing',
  );
  FocusNode? _ownedFocus;
  FocusNode? _hookedNode;
  FocusOnKeyEventCallback? _previousKeyHandler;
  late final FocusOnKeyEventCallback _keyHandler = _handleKeyEvent;
  int? _highlightIndex;
  bool _menuShown = false;
  bool _syncScheduled = false;

  FocusNode get _focusNode =>
      widget.focusNode ??
      (_ownedFocus ??= FocusNode(debugLabel: 'dropdown field'));

  bool get _enabled => widget.enabled && widget.onChanged != null;

  String _labelFor(T? value) {
    for (final entry in widget.entries) {
      if (entry.value == value) return entry.label;
    }
    return '';
  }

  @override
  void initState() {
    super.initState();
    _hookFocus();
  }

  void _hookFocus() {
    final node = _focusNode;
    if (identical(node, _hookedNode)) return;
    _unhookFocus();
    _hookedNode = node;
    _previousKeyHandler = node.onKeyEvent;
    node.onKeyEvent = _keyHandler;
  }

  void _unhookFocus() {
    final node = _hookedNode;
    if (node == null) return;
    if (node.onKeyEvent == _keyHandler) {
      node.onKeyEvent = _previousKeyHandler;
    }
    _hookedNode = null;
    _previousKeyHandler = null;
  }

  @override
  void didUpdateWidget(covariant VoidlineDropdown<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      _unhookFocus();
      _hookFocus();
    }
    if (!_enabled && _menuController.isOpen) {
      _menuController.close();
      _highlightIndex = null;
      _menuShown = false;
    }
    final label = _labelFor(widget.value);
    if (_controller.text != label) {
      _controller.value = TextEditingValue(
        text: label,
        selection: TextSelection.collapsed(offset: label.length),
      );
    }
  }

  @override
  void dispose() {
    _unhookFocus();
    _ownedFocus?.dispose();
    _controller.dispose();
    _trailingFocus.dispose();
    super.dispose();
  }

  void _scheduleMenuSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      _setMenuShown(_menuController.isOpen);
    });
  }

  void _setMenuShown(bool open) {
    if (open == _menuShown) return;
    setState(() => _menuShown = open);
  }

  int? _enabledIndexFrom(int start, int step) {
    final entries = widget.entries;
    if (entries.isEmpty) return null;
    final count = entries.length;
    for (var offset = 0; offset < count; offset++) {
      final index = ((start + step * offset) % count + count) % count;
      if (entries[index].enabled) return index;
    }
    return null;
  }

  int? _initialHighlightIndex() {
    final entries = widget.entries;
    final selected = entries.indexWhere((entry) => entry.value == widget.value);
    if (selected >= 0 && entries[selected].enabled) return selected;
    return _enabledIndexFrom(0, 1);
  }

  void _openMenu() {
    if (_menuController.isOpen || !_enabled) return;
    final index = _initialHighlightIndex();
    if (index == null) return;
    setState(() {
      _highlightIndex = index;
      _menuShown = true;
    });
    _menuController.open();
  }

  void _closeMenu() {
    if (_menuController.isOpen) _menuController.close();
    if (!mounted) return;
    if (_highlightIndex != null || _menuShown) {
      setState(() {
        _highlightIndex = null;
        _menuShown = false;
      });
    }
  }

  void _moveHighlight(int step) {
    final current = _highlightIndex;
    final next = current == null
        ? _initialHighlightIndex()
        : _enabledIndexFrom(current + step, step);
    if (next == null || next == current) return;
    setState(() => _highlightIndex = next);
  }

  void _selectHighlighted() {
    final index = _highlightIndex;
    if (index == null || index < 0 || index >= widget.entries.length) {
      _closeMenu();
      return;
    }
    final entry = widget.entries[index];
    if (!entry.enabled || !_enabled) {
      _closeMenu();
      return;
    }
    _controller.value = TextEditingValue(
      text: entry.label,
      selection: TextSelection.collapsed(offset: entry.label.length),
    );
    if (_menuController.isOpen) _menuController.close();
    setState(() {
      _highlightIndex = null;
      _menuShown = false;
    });
    widget.onChanged?.call(entry.value);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final result = _handleKeys(node, event);
    if (result != KeyEventResult.ignored) return result;
    return _previousKeyHandler?.call(node, event) ?? KeyEventResult.ignored;
  }

  KeyEventResult _handleKeys(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!_enabled) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final down = event is KeyDownEvent;
    final activate =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.gameButtonA;
    final arrowUp = key == LogicalKeyboardKey.arrowUp;
    final arrowDown = key == LogicalKeyboardKey.arrowDown;
    final dismiss =
        key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack;
    if (_menuController.isOpen) {
      if (activate && down) {
        _selectHighlighted();
        return KeyEventResult.handled;
      }
      if (arrowDown) {
        _moveHighlight(1);
        return KeyEventResult.handled;
      }
      if (arrowUp) {
        _moveHighlight(-1);
        return KeyEventResult.handled;
      }
      if (dismiss && down) {
        _closeMenu();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.tab) {
        _closeMenu();
        return KeyEventResult.ignored;
      }
      return KeyEventResult.ignored;
    }
    if (activate && down) {
      _openMenu();
      return KeyEventResult.handled;
    }
    if (arrowDown) {
      if (!node.focusInDirection(TraversalDirection.down)) node.nextFocus();
      return KeyEventResult.handled;
    }
    if (arrowUp) {
      if (!node.focusInDirection(TraversalDirection.up)) node.previousFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handlePop(bool didPop, Object? result) {
    if (didPop) return;
    if (_menuController.isOpen) {
      _closeMenu();
      return;
    }
    if (_menuShown) setState(() => _menuShown = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = _enabled;
    final decorationTheme = theme.inputDecorationTheme.copyWith(
      suffixIconConstraints: const BoxConstraints(
        minWidth: 44,
        minHeight: 44,
        maxWidth: 44,
        maxHeight: 44,
      ),
    );
    final menu = DropdownMenu<T>(
      controller: _controller,
      menuController: _menuController,
      initialSelection: widget.value,
      enabled: enabled,
      selectOnly: true,
      enableFilter: false,
      enableSearch: false,
      requestFocusOnTap: true,
      expandedInsets: EdgeInsets.zero,
      focusNode: _focusNode,
      trailingIconFocusNode: _trailingFocus,
      label: widget.label == null ? null : Text(widget.label!),
      hintText: widget.hintText,
      helperText: widget.helperText,
      errorText: widget.errorText,
      inputDecorationTheme: decorationTheme,
      textStyle: theme.textTheme.bodyLarge,
      dropdownMenuEntries: <DropdownMenuEntry<T>>[
        for (var index = 0; index < widget.entries.length; index++)
          DropdownMenuEntry<T>(
            value: widget.entries[index].value,
            label: widget.entries[index].label,
            enabled: enabled && widget.entries[index].enabled,
            leadingIcon: widget.entries[index].leadingIcon,
            labelWidget: enabled && index == _highlightIndex
                ? Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      widget.entries[index].label,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  )
                : null,
          ),
      ],
      onSelected: enabled
          ? (value) {
              _setMenuShown(false);
              if (mounted) setState(() => _highlightIndex = null);
              if (value != null) widget.onChanged?.call(value);
            }
          : null,
    );
    Widget content = PopScope<Object?>(
      canPop: !_menuShown,
      onPopInvokedWithResult: _handlePop,
      child: TapRegion(
        onTapInside: (_) => _scheduleMenuSync(),
        onTapOutside: (_) => _scheduleMenuSync(),
        onTapUpInside: (_) => _scheduleMenuSync(),
        onTapUpOutside: (_) => _scheduleMenuSync(),
        child: menu,
      ),
    );
    if (widget.semanticLabel != null) {
      final selected = _labelFor(widget.value);
      content = Semantics(
        label: selected.isEmpty
            ? widget.semanticLabel!
            : '${widget.semanticLabel}: $selected',
        child: content,
      );
    }
    return content;
  }
}

/// A [VoidlineDropdown] wrapped in a [FormField] for validated forms.
class VoidlineDropdownFormField<T> extends FormField<T> {
  VoidlineDropdownFormField({
    super.key,
    required this.value,
    required this.entries,
    required this.onChanged,
    this.label,
    this.hintText,
    this.helperText,
    bool enabled = true,
    this.focusNode,
    super.validator,
    super.autovalidateMode,
  }) : fieldEnabled = enabled,
       super(
         initialValue: value,
         builder: (field) => VoidlineDropdown<T>(
           value: field.value,
           entries: entries,
           label: label,
           hintText: hintText,
           helperText: helperText,
           errorText: field.errorText,
           enabled: enabled && onChanged != null,
           focusNode: focusNode,
           onChanged: onChanged == null
               ? null
               : (next) {
                   field.didChange(next);
                   onChanged(next);
                 },
         ),
       );

  final T? value;
  final List<VoidlineDropdownEntry<T>> entries;
  final ValueChanged<T>? onChanged;
  final String? label;
  final String? hintText;
  final String? helperText;
  final bool fieldEnabled;
  final FocusNode? focusNode;

  @override
  FormFieldState<T> createState() => _VoidlineDropdownFormFieldState<T>();
}

class _VoidlineDropdownFormFieldState<T> extends FormFieldState<T> {
  @override
  void didUpdateWidget(covariant FormField<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final host = widget as VoidlineDropdownFormField<T>;
    if (host.value != value) {
      setValue(host.value);
    }
  }
}

/// Shared list tile metrics for switch and navigation rows.
class RowTileTheme extends StatelessWidget {
  const RowTileTheme({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => ListTileTheme.merge(
    titleTextStyle: Theme.of(context).textTheme.titleMedium,
    minLeadingWidth: 20,
    horizontalTitleGap: 12,
    child: IconTheme.merge(data: const IconThemeData(size: 20), child: child),
  );
}

/// Status without a badge surface.
class InlineStatus extends StatelessWidget {
  const InlineStatus({
    required this.label,
    required this.tone,
    this.icon,
    this.showIndicator = true,
    super.key,
  });
  final String label;
  final StatusTone tone;
  final IconData? icon;
  final bool showIndicator;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (showIndicator) ...[
        ExcludeSemantics(
          child: Icon(
            icon ??
                switch (tone) {
                  StatusTone.success => LucideIcons.circleCheck,
                  StatusTone.warning => LucideIcons.triangleAlert,
                  StatusTone.danger => LucideIcons.circleX,
                  StatusTone.brand => LucideIcons.circleDot,
                  StatusTone.neutral => LucideIcons.circleDot,
                },
            size: 16,
            color: statusToneColor(context, tone),
          ),
        ),
        const SizedBox(width: 8),
      ],
      Flexible(
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ],
  );
}

/// A Material 3 tonal panel with expressive press and focus feedback.
class Panel extends StatefulWidget {
  const Panel({
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.color,
    this.gradient,
    this.onTap,
    this.accent,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Gradient? gradient;
  final VoidCallback? onTap;
  final Color? accent;

  @override
  State<Panel> createState() => _PanelState();
}

class _PanelState extends State<Panel> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool interactive = widget.onTap != null;
    final bool focused = interactive && _focused;
    final bool lifted = interactive && (_hovered || focused);

    Widget panelChild = Padding(padding: widget.padding, child: widget.child);
    if (interactive) {
      panelChild = InkWell(
        onTap: widget.onTap,
        onHover: (value) => setState(() => _hovered = value),
        onFocusChange: (value) => setState(() => _focused = value),
        borderRadius: BorderRadius.circular(VoidlineRadii.card),
        child: panelChild,
      );
    }

    Widget content = AnimatedContainer(
      duration: VoidlineMotion.of(context, VoidlineMotion.fast),
      curve: VoidlineMotion.standard,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(VoidlineRadii.card),
        boxShadow: lifted
            ? <BoxShadow>[
                BoxShadow(
                  color: theme.colorScheme.shadow.withValues(alpha: 0.08),
                  blurRadius: 20,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: Material(
        color: widget.gradient != null
            ? Colors.transparent
            : widget.color ?? theme.colorScheme.surfaceContainerLow,
        animationDuration: VoidlineMotion.of(context, VoidlineMotion.base),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(VoidlineRadii.card),
          side: BorderSide(
            width: focused ? 2 : 0,
            color: focused ? theme.colorScheme.primary : Colors.transparent,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: widget.gradient == null
            ? panelChild
            : Ink(
                decoration: BoxDecoration(
                  gradient: widget.gradient,
                  borderRadius: BorderRadius.circular(VoidlineRadii.card),
                ),
                child: panelChild,
              ),
      ),
    );

    if (widget.accent != null) {
      content = Stack(
        children: <Widget>[
          content,
          PositionedDirectional(
            top: 20,
            bottom: 20,
            start: 0,
            child: IgnorePointer(
              child: Container(
                width: 4,
                decoration: BoxDecoration(
                  color: widget.accent,
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(4),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (!interactive) {
      return content;
    }
    return Semantics(button: true, child: content);
  }
}

/// Icon plate plus title and optional supporting line.
class SectionTitle extends StatelessWidget {
  const SectionTitle({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(VoidlineRadii.chip),
          ),
          child: Icon(
            icon,
            size: 18,
            color: theme.colorScheme.onPrimaryContainer,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(title, style: theme.textTheme.titleMedium),
              ),
              if (subtitle != null) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...<Widget>[const SizedBox(width: 12), trailing!],
      ],
    );
  }
}

enum StatusTone { success, warning, danger, brand, neutral }

/// Foreground colour for a tone, resolved against the current theme.
Color statusToneColor(BuildContext context, StatusTone tone) {
  final ThemeData theme = Theme.of(context);
  final VoidlineTokens tokens = VoidlineTokens.of(context);
  return switch (tone) {
    StatusTone.success => tokens.success,
    StatusTone.warning => tokens.caution,
    StatusTone.danger => tokens.danger,
    StatusTone.brand => tokens.brand,
    StatusTone.neutral => theme.colorScheme.onSurfaceVariant,
  };
}

/// Compact Material 3 status chip.
class StatusPill extends StatelessWidget {
  const StatusPill({
    required this.label,
    required this.tone,
    this.icon,
    this.dim = false,
    this.showIndicator = true,
    super.key,
  });

  final String label;
  final StatusTone tone;
  final IconData? icon;
  final bool dim;
  final bool showIndicator;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final VoidlineTokens tokens = VoidlineTokens.of(context);
    final Color foreground = statusToneColor(context, tone);
    final Color background = tone == StatusTone.neutral
        ? theme.colorScheme.surfaceContainerHigh
        : foreground.withValues(alpha: tokens.tint);
    final Color labelColor = tone == StatusTone.neutral
        ? theme.colorScheme.onSurfaceVariant
        : theme.colorScheme.onSurface;
    final Widget text = Text(
      label,
      style: theme.textTheme.labelMedium?.copyWith(
        color: labelColor,
        fontWeight: FontWeight.w800,
      ),
    );

    return AnimatedContainer(
      duration: VoidlineMotion.of(context, VoidlineMotion.base),
      curve: VoidlineMotion.standard,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: dim
            ? theme.colorScheme.surfaceContainerHigh.withValues(alpha: 0.55)
            : background,
        borderRadius: BorderRadius.circular(VoidlineRadii.pill),
      ),
      child: !showIndicator
          ? text
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (icon != null)
                  Icon(icon, size: 14, color: foreground)
                else
                  _StatusDot(color: foreground),
                const SizedBox(width: 7),
                Flexible(child: text),
              ],
            ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: VoidlineMotion.of(context, VoidlineMotion.base),
      width: 7,
      height: 7,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// Inline Material 3 tonal advisory banner.
class WarningBanner extends StatelessWidget {
  const WarningBanner({
    required this.title,
    required this.message,
    this.onDismiss,
    this.danger = false,
    this.action,
    super.key,
  });

  final String? title;
  final String message;
  final VoidCallback? onDismiss;
  final bool danger;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final VoidlineTokens tokens = VoidlineTokens.of(context);
    final Color foreground = danger ? tokens.danger : tokens.caution;
    final Color surface = danger
        ? scheme.errorContainer
        : Color.alphaBlend(
            tokens.caution.withValues(
              alpha: theme.brightness == Brightness.dark ? 0.18 : 0.12,
            ),
            scheme.surfaceContainerLow,
          );
    final Color titleColor = danger ? scheme.onErrorContainer : foreground;
    final Color messageColor = danger
        ? scheme.onErrorContainer
        : scheme.onSurface;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(VoidlineRadii.card - 4),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      danger ? LucideIcons.circleX : LucideIcons.triangleAlert,
                      color: titleColor,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (title case final title?) ...<Widget>[
                          Text(
                            title,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: titleColor,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                        ],
                        Text(
                          message,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: messageColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (onDismiss != null) ...<Widget>[
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).closeButtonTooltip,
                      onPressed: onDismiss,
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      color: titleColor,
                      icon: const Icon(LucideIcons.x),
                    ),
                  ],
                ],
              ),
              if (action case final action?) ...<Widget>[
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 32),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: action,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Reserves no space until [child] arrives, then grows and fades it in.
class BannerSlot extends StatelessWidget {
  const BannerSlot({required this.child, this.spacing = 16, super.key});

  final Widget? child;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final content = child == null
        ? const SizedBox(width: double.infinity, height: 0)
        : Padding(
            key: const ValueKey<String>('banner'),
            padding: EdgeInsets.only(bottom: spacing),
            child: child,
          );
    if (VoidlineMotion.reduced(context)) return content;
    return AnimatedSize(
      duration: VoidlineMotion.of(context, VoidlineMotion.gentle),
      curve: VoidlineMotion.emphasized,
      alignment: Alignment.topCenter,
      child: FadeThroughSwitcher(child: content),
    );
  }
}

/// Label on the left, value on the right.
class ReadoutRow extends StatelessWidget {
  const ReadoutRow({
    required this.label,
    required this.value,
    this.icon,
    this.leading,
    this.valueColor,
    this.stackWhenNarrow = false,
    super.key,
  });

  final String label;
  final Widget value;
  final IconData? icon;
  final Widget? leading;
  final Color? valueColor;
  final bool stackWhenNarrow;

  static Widget text(
    BuildContext context, {
    required String label,
    required String value,
    IconData? icon,
    Widget? leading,
  }) {
    return ReadoutRow(
      label: label,
      icon: icon,
      leading: leading,
      value: Text(
        value,
        textAlign: TextAlign.end,
        style: Theme.of(context).textTheme.titleSmall,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final leadingWidgets = <Widget>[
      if (leading != null)
        SizedBox(width: 22, child: Center(child: leading))
      else if (icon != null)
        SizedBox(
          width: 22,
          child: Icon(
            icon,
            size: 17,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      if (leading != null || icon != null) const SizedBox(width: 11),
    ];
    final labelText = Text(
      label,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (stackWhenNarrow &&
            (constraints.maxWidth < 320 ||
                MediaQuery.textScalerOf(context).scale(14) > 21)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  ...leadingWidgets,
                  Expanded(child: labelText),
                ],
              ),
              const SizedBox(height: 6),
              Align(alignment: AlignmentDirectional.centerEnd, child: value),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ...leadingWidgets,
            Expanded(child: labelText),
            const SizedBox(width: 14),
            Flexible(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: value,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Selectable machine value in the mono face.
class MonoValue extends StatefulWidget {
  const MonoValue({
    required this.value,
    this.muted = false,
    this.size,
    this.textAlign = TextAlign.end,
    super.key,
  });

  final String value;
  final bool muted;
  final double? size;
  final TextAlign textAlign;

  @override
  State<MonoValue> createState() => _MonoValueState();
}

class _MonoValueState extends State<MonoValue> {
  final _textStorage = PageStorageBucket();

  @override
  Widget build(BuildContext context) {
    return PageStorage(
      bucket: _textStorage,
      child: SelectableText(
        widget.value,
        textAlign: widget.textAlign,
        style: VoidlineTheme.address(
          context,
          size: widget.size,
          weight: FontWeight.w500,
          color: widget.muted
              ? Theme.of(context).colorScheme.onSurfaceVariant
              : Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

class EmptyValue extends StatelessWidget {
  const EmptyValue({required this.label, super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
  }
}

/// Shared leading icon tile for list rows and section headings.
///
/// Neutral by default so pages stay calm; pass [emphasized] for selected
/// accounts/scenes so the accent only marks active state.
class RowLeadingIcon extends StatelessWidget {
  const RowLeadingIcon(
    this.icon, {
    this.size = 36,
    this.emphasized = false,
    super.key,
  });

  final IconData icon;
  final double size;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: emphasized
              ? scheme.primaryContainer
              : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(size * 0.36),
        ),
        child: Icon(
          icon,
          size: size * 0.5,
          color: emphasized
              ? scheme.onPrimaryContainer
              : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// A tonal Material 3 Expressive hero surface used for page summaries.
///
/// Built on [M3ECard] with an [ExpressiveIcon] plate, an emphasized title,
/// optional supporting copy and quiet metadata chips.
class ExpressiveHeroCard extends StatelessWidget {
  const ExpressiveHeroCard({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.chips = const <Widget>[],
    this.child,
    this.tint,
    this.onTap,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final List<Widget> chips;
  final Widget? child;
  final Color? tint;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Color base = tint ?? scheme.primaryContainer;
    final Color fill = Color.lerp(
      scheme.surfaceContainerLow,
      base,
      theme.brightness == Brightness.dark ? 0.34 : 0.52,
    )!;
    final Color plate = Color.lerp(base, scheme.surface, 0.16)!;
    Widget heading({required bool showTrailing}) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ExpressiveIcon(
          icon,
          size: ExpressiveIconSize.medium,
          backgroundColor: plate,
          foregroundColor: scheme.onPrimaryContainer,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (subtitle case final subtitle?) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (showTrailing) ...<Widget>[const SizedBox(width: 12), trailing!],
      ],
    );
    return M3ECard(
      variant: M3ECardVariant.filled,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      borderRadius: BorderRadius.circular(VoidlineRadii.card + 4),
      color: fill,
      elevation: 0,
      onPressed: onTap,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stackTrailing =
              trailing != null &&
              trailing is! Icon &&
              (constraints.maxWidth < 520 ||
                  MediaQuery.textScalerOf(context).scale(14) > 21);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              heading(showTrailing: trailing != null && !stackTrailing),
              if (stackTrailing) ...<Widget>[
                const SizedBox(height: 12),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: trailing!,
                ),
              ],
              if (chips.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                Wrap(spacing: 8, runSpacing: 8, children: chips),
              ],
              if (child != null) ...<Widget>[
                const SizedBox(height: 16),
                child!,
              ],
            ],
          );
        },
      ),
    );
  }
}

/// A compact metadata chip for hero cards and metric headers.
class MetaChip extends StatelessWidget {
  const MetaChip({
    required this.label,
    this.icon,
    this.tone = StatusTone.neutral,
    this.dim = false,
    super.key,
  });

  final String label;
  final IconData? icon;
  final StatusTone tone;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Color toneColor = statusToneColor(context, tone);
    final bool neutral = tone == StatusTone.neutral;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dim
            ? scheme.surfaceContainerHigh.withValues(alpha: 0.4)
            : scheme.surfaceContainerHigh.withValues(alpha: 0.66),
        borderRadius: BorderRadius.circular(VoidlineRadii.pill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (icon != null) ...<Widget>[
              ExcludeSemantics(
                child: Icon(
                  icon,
                  size: 15,
                  color: neutral ? scheme.onSurfaceVariant : toneColor,
                ),
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: neutral ? scheme.onSurfaceVariant : scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A Material 3 metric tile for counts, readings and status summaries.
class MetricTile extends StatelessWidget {
  const MetricTile({
    required this.label,
    required this.icon,
    this.value,
    this.tone = StatusTone.neutral,
    this.keyValue,
    super.key,
  });

  final String label;
  final IconData icon;
  final String? value;
  final StatusTone tone;
  final Key? keyValue;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Color accent = statusToneColor(context, tone);
    final bool neutral = tone == StatusTone.neutral;
    return M3ECard(
      variant: M3ECardVariant.filled,
      padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 16, 12),
      borderRadius: BorderRadius.circular(20),
      color: neutral
          ? scheme.surfaceContainerHigh
          : Color.alphaBlend(
              accent.withValues(alpha: 0.10),
              scheme.surfaceContainerLow,
            ),
      elevation: 0,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: neutral
                  ? scheme.surface.withValues(alpha: 0.62)
                  : accent.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              size: 18,
              color: neutral ? scheme.onSurfaceVariant : accent,
            ),
          ),
          const SizedBox(width: 11),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (value case final value?)
                  Text(
                    value,
                    key: keyValue,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: neutral ? scheme.onSurface : accent,
                      height: 1.1,
                    ),
                  ),
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: neutral ? scheme.onSurfaceVariant : scheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String formatRate(int bytesPerSecond) {
  if (bytesPerSecond < 1000) {
    return '$bytesPerSecond B/s';
  }
  if (bytesPerSecond < 1000 * 1000) {
    return '${(bytesPerSecond / 1000).toStringAsFixed(1)} KB/s';
  }
  if (bytesPerSecond < 1000 * 1000 * 1000) {
    return '${(bytesPerSecond / (1000 * 1000)).toStringAsFixed(1)} MB/s';
  }
  return '${(bytesPerSecond / (1000 * 1000 * 1000)).toStringAsFixed(1)} GB/s';
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = <String>['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit += 1;
  }
  return '${value.toStringAsFixed(1)} ${units[unit]}';
}

String formatDuration(Duration duration) {
  final hours = duration.inHours.toString().padLeft(2, '0');
  final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
  final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
  return '$hours:$minutes:$seconds';
}
