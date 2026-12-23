import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../core/app_strings.dart';
import '../core/usque_theme.dart';
import '../models/app_models.dart';
import 'prism.dart' as prism;

/// Localized strings Prism UI components draw themselves.
class VoidlineUiLocalizations implements prism.UiLocalizations {
  const VoidlineUiLocalizations(this._strings);

  final AppStrings _strings;

  static const LocalizationsDelegate<prism.UiLocalizations> delegate =
      _VoidlineUiLocalizationsDelegate();

  String _text(String key, String fallback) {
    final value = _strings.get(key);
    return value == key ? fallback : value;
  }

  @override
  String get back => _text('back', 'Back');

  @override
  String get cancel => _text('cancel', 'Cancel');

  @override
  String get clearSearch => _text('clear_search', 'Clear search');

  @override
  String get close => _text('close', 'Close');

  @override
  String get copy => _text('copy', 'Copy');

  @override
  String get cut => _text('cut', 'Cut');

  @override
  String get dialog => _text('dialog', 'Dialog');

  @override
  String get hidePassword => _text('hide_password', 'Hide password');

  @override
  String get more => _text('more', 'More');

  @override
  String get noSearchResults => _text('no_search_results', 'No results');

  @override
  String get paste => _text('paste', 'Paste');

  @override
  String get reset => _text('reset', 'Reset');

  @override
  String get search => _text('search', 'Search');

  @override
  String get select => _text('select', 'Select');

  @override
  String get selectAll => _text('select_all', 'Select all');

  @override
  String get showLess => _text('show_less', 'Show less');

  @override
  String get showMore => _text('show_more', 'Show more');

  @override
  String get showPassword => _text('show_password', 'Show password');

  @override
  String get sort => _text('sort', 'Sort');

  @override
  String get submit => _text('submit', 'Submit');
}

class _VoidlineUiLocalizationsDelegate
    extends LocalizationsDelegate<prism.UiLocalizations> {
  const _VoidlineUiLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      GlobalMaterialLocalizations.delegate.isSupported(locale);

  @override
  Future<prism.UiLocalizations> load(Locale locale) =>
      SynchronousFuture<prism.UiLocalizations>(
        VoidlineUiLocalizations(
          AppStrings(LocalePreference.system, systemLocale: locale),
        ),
      );

  @override
  bool shouldReload(_VoidlineUiLocalizationsDelegate oldDelegate) => false;
}

/// Installs Prism UI's theme, view scope, measurement scope and glass host
/// over a Material app so Prism components share one design system with the
/// remaining Material routes and dialogs.
class VoidlinePrismScope extends StatelessWidget {
  const VoidlinePrismScope({
    required this.child,
    this.liquidGlass = true,
    super.key,
  });

  final Widget child;
  final bool liquidGlass;

  /// Wraps [child] only when a scope is not already installed above it.
  static Widget guard(
    BuildContext context,
    Widget child, {
    bool liquidGlass = false,
  }) {
    final installed =
        context.getInheritedWidgetOfExactType<prism.MeasureScope>() != null &&
        context.getInheritedWidgetOfExactType<prism.ViewScope>() != null;
    if (installed) return child;
    return VoidlinePrismScope(liquidGlass: liquidGlass, child: child);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final brightness = Theme.of(context).brightness;
    final factor = (media.textScaler.scale(14) / 14).clamp(0.5, 4.0);
    final content = prism.MeasureScope(
      measure: prism.Measure.of(context, factor),
      child: prism.LiquidGlassScope(
        enabled: liquidGlass,
        quality: prism.LiquidGlassQuality.standard,
        child: prism.LiquidGlassHost(enabled: liquidGlass, child: child),
      ),
    );
    final hasUiLocalizations =
        Localizations.of<prism.UiLocalizations>(
          context,
          prism.UiLocalizations,
        ) !=
        null;
    final localized = hasUiLocalizations
        ? content
        : Localizations.override(
            context: context,
            delegates: const <LocalizationsDelegate<dynamic>>[
              VoidlineUiLocalizations.delegate,
            ],
            child: content,
          );
    return prism.Theme(
      data: UsqueTheme.prismTheme(brightness),
      child: prism.ViewScope(
        size: media.size,
        isMobile: media.size.width < 760,
        child: localized,
      ),
    );
  }
}

/// Convenience for getting the Prism theme from a Material context.
extension VoidlinePrismContext on BuildContext {
  prism.ThemeData get prismTheme => prism.Theme.of(this);
  prism.ColorScheme get prismColors => prism.Theme.of(this).colorScheme;
  bool get isCompactView => MediaQuery.sizeOf(this).width < 760;
}
