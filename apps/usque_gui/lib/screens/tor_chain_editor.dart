import 'dart:async';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_strings.dart';
import '../core/chain_strings.dart';
import '../core/country_strings.dart';
import '../core/iso_countries.dart';
import '../models/app_models.dart';
import '../state/app_controller.dart';
import '../state/exit_choice.dart';
import '../ui/components.dart';
import '../widgets/chain_editor_layout.dart';
import '../widgets/common.dart';
import '../widgets/country_flag.dart';
import '../widgets/save_changes_bar.dart';
import '../widgets/tv_text_input.dart';
import '../widgets/unsaved_changes_guard.dart';

/// Managed Tor country editor hosted by the shared chain proxy page.
class TorChainEditor extends StatefulWidget {
  const TorChainEditor({
    required this.controller,
    required this.chainPageBuilder,
    required this.initialDraft,
    this.active = true,
    this.rootTab = false,
    this.leaveGuardKey,
    this.initialEnabled,
    this.onDraftChanged,
    this.otherPending = false,
    this.draftProfile,
    this.onDraftSelected,
    super.key,
  });
  final AppController controller;
  final ChainPageBuilder chainPageBuilder;
  final ChainExitSettings initialDraft;
  final bool active;
  final bool rootTab;
  final GlobalKey<UnsavedChangesGuardState>? leaveGuardKey;
  final bool? initialEnabled;
  final ValueChanged<ChainExitSettings>? onDraftChanged;
  final bool otherPending;
  final UsqueProfile? draftProfile;
  final ValueChanged<UsqueProfile>? onDraftSelected;

  @override
  State<TorChainEditor> createState() => _TorChainEditorState();
}

class _TorChainEditorState extends State<TorChainEditor> {
  late ChainExitSettings _baseline, _draft;
  bool _saving = false, _accepted = false;
  String? _error;

  AppController get _app => widget.controller;
  bool get _sceneDraft => widget.draftProfile != null;
  UsqueProfile get _profile => widget.draftProfile ?? _app.activeProfile;
  ChainExitSettings get _stored => _profile.chainExit?.source == ChainSource.tor
      ? _profile.chainExit!
      : ChainExitSettings(
          source: ChainSource.tor,
          enabled: _profile.chainEnabled,
        );
  bool get _dirty => _draft != _baseline;

  @override
  void initState() {
    super.initState();
    _baseline = _sceneDraft ? widget.initialDraft : _stored;
    _draft = widget.initialDraft.source == ChainSource.tor
        ? widget.initialDraft
        : ChainExitSettings(
            source: ChainSource.tor,
            enabled: widget.initialEnabled ?? _baseline.enabled,
          );
    if (widget.initialEnabled != null && _sceneDraft) {
      _draft = _draft.copyWith(enabled: widget.initialEnabled);
    }
    if (_sceneDraft) _baseline = _draft;
  }

  void _setDraft(ChainExitSettings draft) {
    if (draft == _draft) return;
    _draft = draft;
    widget.onDraftChanged?.call(draft);
  }

  Future<void> _commit(
    ChainExitSettings target, {
    bool switchMode = false,
  }) async {
    if (_sceneDraft || _saving || _accepted) return;
    final account = _app.activeProfile.id;
    final intent = _app.connectionIntent;
    setState(() {
      _saving = true;
      _error = null;
      _setDraft(target);
    });
    final latest = _app.activeProfile;
    if (latest.id != account || _app.connectionIntent != intent) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    final choice = ChainExit(
      target,
      dataPlane: switchMode ? DataPlaneMode.connectIp : null,
    );
    final change = exitChange(latest, choice);
    final saved = await _app.saveNetwork(
      change.profile,
      changedFields: change.fields,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (saved) {
        _baseline = _stored;
        _setDraft(_stored);
        _error = null;
      } else {
        _error = _app.strings.chain('tor_save_error');
        _baseline = _stored;
      }
    });
  }

  void _onEnabledChanged(bool value) {
    if (_sceneDraft) {
      setState(() => _setDraft(_draft.copyWith(enabled: value)));
      return;
    }
    if (_saving) return;
    unawaited(_commit(_draft.copyWith(enabled: value)));
  }

  void _selectCountry(String? code) {
    final next = _draft.copyWith(
      enabled: true,
      torCountry: code,
      clearTorCountry: code == null,
    );
    if (_sceneDraft) {
      setState(() {
        _setDraft(next);
        _error = null;
      });
      return;
    }
    if (_saving) return;
    unawaited(_commit(next));
  }

  Future<void> _chooseCountry() async {
    final s = _app.strings;
    final countries = [...kIsoCountries]
      ..sort((a, b) => s.countryName(a.code).compareTo(s.countryName(b.code)));
    final picked = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _TorCountrySheet(
        strings: s,
        countries: countries,
        selected: _draft.torCountry,
      ),
    );
    if (!mounted || picked == null) return;
    _selectCountry(picked.isEmpty ? null : picked);
  }

  Future<void> _apply() async {
    if (!_sceneDraft || _saving || _accepted) return;
    setState(() => _accepted = true);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final base = _profile;
    widget.onDraftSelected!(
      base.copyWith(
        chainExit: _draft,
        vpnGate: base.vpnGate.copyWith(enabled: false),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _app.strings;
    final theme = Theme.of(context);
    final country = _draft.torCountry;
    final scene = _sceneDraft;
    final bar = scene
        ? SaveChangesBar(
            key: const ValueKey('chain-proxy-bar'),
            contentWidth: 880,
            matchPageGutter: true,
            strings: s,
            dirty: true,
            saving: _saving,
            error: _error,
            onRefresh: null,
            refreshing: _app.networkSettings.refreshing,
            saveLabel: s.get('scenario_choose_exit'),
            summary: Text(
              '${s.chain('draft')}: Tor · '
              '${country == null ? s.chain('tor_automatic') : s.countryName(country)}',
              style: theme.textTheme.labelLarge,
            ),
            onSave: () => unawaited(_apply()),
          )
        : null;
    final page = widget.chainPageBuilder(
      enabled: _draft.enabled,
      onEnabledChanged: _saving ? null : _onEnabledChanged,
      bottomBar: bar,
      slivers: [
        SliverToBoxAdapter(
          child: PanelStack(
            spacing: 24,
            children: [
              if (_error != null)
                WarningBanner(
                  title: s.get('error_generic'),
                  message: _error!,
                  danger: true,
                ),
              ContentSection(
                gap: 12,
                children: [
                  RowTileTheme(
                    child: ListTile(
                      key: const ValueKey('tor-country'),
                      contentPadding: EdgeInsets.zero,
                      leading: country == null
                          ? const Icon(LucideIcons.globe)
                          : CountryFlag(countryCode: country),
                      title: Text(
                        country == null
                            ? s.chain('tor_automatic')
                            : s.countryName(country),
                      ),
                      subtitle: Text(s.chain('tor_country_hint')),
                      trailing: const Icon(LucideIcons.chevronRight),
                      onTap: _saving ? null : _chooseCountry,
                    ),
                  ),
                  HintText(s.chain('tor_hint')),
                ],
              ),
            ],
          ),
        ),
      ],
    );
    if (!scene) return page;
    return UnsavedChangesGuard(
      key: widget.leaveGuardKey,
      strings: s,
      dirty: !_accepted && (_dirty || widget.otherPending),
      saving: _saving,
      child: page,
    );
  }
}

class _TorCountrySheet extends StatefulWidget {
  const _TorCountrySheet({
    required this.strings,
    required this.countries,
    required this.selected,
  });
  final AppStrings strings;
  final List<({String code, String name})> countries;
  final String? selected;

  @override
  State<_TorCountrySheet> createState() => _TorCountrySheetState();
}

class _TorCountrySheetState extends State<_TorCountrySheet> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    final q = _search.text.trim().toLowerCase();
    final listed = widget.countries.where((c) {
      if (q.isEmpty) return true;
      return c.code.toLowerCase().contains(q) ||
          c.name.toLowerCase().contains(q) ||
          s.countryName(c.code).toLowerCase().contains(q);
    }).toList();
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .78,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
              child: tvTextField(
                key: const ValueKey('tor-country-search'),
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  prefixIcon: const Icon(LucideIcons.search),
                  hintText: s.get('geo_search'),
                ),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: listed.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    final selected = widget.selected == null;
                    return ListTile(
                      key: const ValueKey('tor-country-automatic'),
                      selected: selected,
                      leading: const Icon(LucideIcons.globe),
                      title: Text(s.chain('tor_automatic')),
                      trailing: selected
                          ? const Icon(LucideIcons.check, size: 18)
                          : null,
                      onTap: () => Navigator.pop(context, ''),
                    );
                  }
                  final c = listed[index - 1];
                  final selected = c.code == widget.selected;
                  return ListTile(
                    key: ValueKey('tor-country-${c.code}'),
                    selected: selected,
                    leading: CountryFlag(countryCode: c.code),
                    title: Text(s.countryName(c.code)),
                    trailing: selected
                        ? const Icon(LucideIcons.check, size: 18)
                        : null,
                    onTap: () => Navigator.pop(context, c.code),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
