import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/legal_links.dart';
import '../state/app_controller.dart';
import '../ui/components.dart';
import '../ui/voidline_theme.dart';
import '../widgets/external_link.dart';
import '../widgets/voidline_logo.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final strings = controller.strings;
    final theme = Theme.of(context);
    final material = MaterialLocalizations.of(context);
    void open(String url) => openExternalLink(context, strings, url);
    return SubPage(
      contentWidth: 880,
      title: material.aboutListTileTitle('Voidline'),
      backLabel: strings.get('back'),
      child: PanelStack(
        children: <Widget>[
          Panel(
            gradient: theme.colorScheme.heroGradient,
            radius: VoidlineRadii.hero,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
            child: Column(
              children: [
                const VoidlineLogo(size: 80),
                const SizedBox(height: 16),
                Text(
                  strings.get('app_version'),
                  style: theme.textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          ContentList(
            children: <Widget>[
              LinkRow(
                key: const ValueKey('about-telegram'),
                icon: LucideIcons.send,
                title: strings.get('telegram_channel'),
                external: true,
                onTap: () => open(kTelegramUrl),
              ),
              LinkRow(
                key: const ValueKey('about-source-code'),
                icon: LucideIcons.code2,
                title: strings.get('source_code'),
                external: true,
                onTap: () => open(kSourceCodeUrl),
              ),
              LinkRow(
                key: const ValueKey('about-licenses'),
                icon: LucideIcons.scrollText,
                title: material.licensesPageTitle,
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'Voidline',
                ),
              ),
            ],
          ),
          Panel(
            padding: RowInsets.tile,
            child: ExpansionTile(
              key: const PageStorageKey<String>('app-technical-details'),
              title: Text(strings.get('technical_details')),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: const <Widget>[
                SelectableText(
                  'IPC API: voidline.v1',
                  key: PageStorageKey<String>('app-ipc-api'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class CloudflareTermsScreen extends StatelessWidget {
  const CloudflareTermsScreen({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final strings = controller.strings;
    return SubPage(
      title: strings.get('terms_title'),
      backLabel: strings.get('back'),
      contentWidth: 880,
      child: PanelStack(
        children: [
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(strings.get('terms_body')),
                const SizedBox(height: 12),
                HintText(strings.get('unofficial')),
              ],
            ),
          ),
          ContentList(
            children: [
              for (final (index, (label, url)) in kCloudflareLegalLinks.indexed)
                LinkRow(
                  key: ValueKey('terms-$label'),
                  icon: const [
                    LucideIcons.fileText,
                    LucideIcons.shieldCheck,
                    LucideIcons.building2,
                  ][index],
                  title: strings.get(label),
                  external: true,
                  onTap: () => openExternalLink(context, strings, url),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: RowInsets.horizontal,
            ),
            child: HintText(strings.get('trademark_attribution')),
          ),
        ],
      ),
    );
  }
}
