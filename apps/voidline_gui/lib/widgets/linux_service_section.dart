import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/user_facing_errors.dart';
import '../models/app_models.dart';
import '../services/engine_client.dart';
import '../state/app_controller.dart';
import '../ui/components.dart';

/// Observe the packaged service. Only a verified AppImage can offer setup.
class LinuxServiceSection extends StatefulWidget {
  const LinuxServiceSection({required this.controller, super.key});

  final AppController controller;

  @override
  State<LinuxServiceSection> createState() => _LinuxServiceSectionState();
}

class _LinuxServiceSectionState extends State<LinuxServiceSection> {
  LinuxServiceState? _state;
  Object? _error;
  bool _busy = false;
  int _readGeneration = 0;
  late bool _visible;

  bool get _canObserve {
    final app = widget.controller;
    return app.uiVisible &&
        (!app.onboardingComplete || app.section == AppSection.settings);
  }

  @override
  void initState() {
    super.initState();
    _observe();
  }

  @override
  void didUpdateWidget(LinuxServiceSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_visibilityChanged);
    _readGeneration++;
    _state = null;
    _error = null;
    _busy = false;
    _observe();
  }

  void _observe() {
    widget.controller.addListener(_visibilityChanged);
    _visible = _canObserve;
    if (_visible) _refresh();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_visibilityChanged);
    super.dispose();
  }

  void _visibilityChanged() {
    final visible = _canObserve;
    if (_visible == visible) return;
    _visible = visible;
    if (_busy) return;
    if (visible) {
      _refresh();
    } else {
      _readGeneration++;
    }
  }

  Future<void> _refresh() async {
    final request = ++_readGeneration;
    // Installation eligibility and the service socket can both change while
    // this page is hidden. Retire the previous action until the read returns.
    setState(() {
      _state = null;
      _error = null;
    });
    try {
      final state = await widget.controller.getLinuxServiceState();
      if (!mounted || request != _readGeneration) return;
      setState(() => _state = state);
    } on Object catch (error) {
      if (!mounted || request != _readGeneration) return;
      setState(() => _error = error);
    }
  }

  Future<void> _maintain() async {
    final controller = widget.controller;
    final state = _state;
    if (_busy || state == null || !state.canInstall || state.ostree) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await controller.installLinuxService();
      if (!mounted || controller != widget.controller) return;
      await _refresh();
    } on Object catch (error) {
      // Retain the observed state and action after cancellation/failure so a
      // subsequent user action can retry without restarting onboarding.
      if (mounted && controller == widget.controller) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted && controller == widget.controller) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.controller.strings;
    final state = _state;
    final actionable = state != null && !state.ostree && state.canInstall;
    return ContentSection(
      icon: LucideIcons.shieldCheck,
      padding: const EdgeInsets.symmetric(
        horizontal: RowInsets.horizontal,
        vertical: 10,
      ),
      title: strings.get('linux_service_title'),
      subtitle: strings.get(switch (state) {
        LinuxServiceState(ostree: true, compatible: false) =>
          'linux_ostree_hint',
        LinuxServiceState(compatible: true, runtimeMissing: true) =>
          'linux_service_runtime_missing',
        LinuxServiceState(compatible: true, socketMissing: true) =>
          'linux_service_socket_missing',
        LinuxServiceState(compatible: true) => 'linux_service_installed',
        LinuxServiceState(canInstall: true) => 'linux_service_install_hint',
        _ => 'linux_service_reinstall',
      }),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(userFacingError(strings, error)),
            ),
          if (state == null && _error == null)
            const LinearProgressIndicator()
          else if (state == null)
            TextButton(onPressed: _refresh, child: Text(strings.get('retry')))
          else if (actionable)
            OutlinedButton.icon(
              key: const ValueKey('linux-service-maintain'),
              onPressed: _busy ? null : _maintain,
              icon: _busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.shieldCheck),
              label: Text(strings.get('linux_service_install')),
            ),
        ],
      ),
    );
  }
}
