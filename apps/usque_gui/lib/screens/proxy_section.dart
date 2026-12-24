import 'package:material_ui/material_ui.dart';

import '../models/app_models.dart';
import '../state/app_controller.dart';
import '../widgets/controller_selector.dart';
import '../widgets/section_navigator.dart';
import 'chain_proxy_screen.dart';

/// The Chain proxy section. Every chain configuration control lives on this
/// root page; there is no separate configuration subpage.
class ProxySection extends StatefulWidget {
  const ProxySection({
    required this.controller,
    required this.active,
    required this.onSubpageChanged,
    required this.navigatorKey,
    this.onInteractionChanged,
    super.key,
  });

  final AppController controller;
  final bool active;
  final ValueChanged<bool> onSubpageChanged;
  final GlobalKey<SectionNavigatorState> navigatorKey;
  final VoidCallback? onInteractionChanged;

  @override
  State<ProxySection> createState() => _ProxySectionState();
}

class _ProxySectionState extends State<ProxySection> {
  late final _active = ValueNotifier(widget.active);

  @override
  void didUpdateWidget(covariant ProxySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _active.value = widget.active;
  }

  @override
  void dispose() {
    _active.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SectionNavigator(
    key: widget.navigatorKey,
    active: widget.active,
    rootName: '/proxy',
    onSubpageChanged: widget.onSubpageChanged,
    onInteractionChanged: widget.onInteractionChanged,
    builder: (context) => ControllerSelector<UsqueProfile>(
      controller: widget.controller,
      active: (controller) => controller.section == AppSection.proxy,
      selector: (controller) => controller.activeProfile,
      builder: (context, _) => ValueListenableBuilder<bool>(
        valueListenable: _active,
        builder: (context, active, _) => ChainProxyScreen(
          controller: widget.controller,
          active: active,
          rootTab: true,
        ),
      ),
    ),
  );
}
