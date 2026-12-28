import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../models/app_models.dart';
import '../state/app_controller.dart';
import '../ui/components.dart';
import '../ui/voidline_theme.dart';
import 'external_link.dart';
import 'voidline_dialog.dart';

class UpdatePanel extends StatelessWidget {
  const UpdatePanel({
    required this.controller,
    this.inDialog = false,
    super.key,
  });

  final bool inDialog;

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final strings = controller.strings;
    final UpdateCheckResult? update = controller.updateResult;
    final UpdatePackage? package = update?.package;
    final bool offerRelease =
        update != null &&
        update.available &&
        (update.releaseUrl?.isNotEmpty ?? false);
    final bool canDownload =
        update?.available == true &&
        package != null &&
        (controller.updatePhase == UpdateOperationPhase.available ||
            controller.updatePhase == UpdateOperationPhase.failed);
    final bool canInstall =
        controller.updatePhase == UpdateOperationPhase.ready &&
        controller.downloadedUpdatePath != null;
    final String? statusKey = switch (controller.updatePhase) {
      UpdateOperationPhase.downloading => 'update_downloading',
      UpdateOperationPhase.verifying => 'update_verifying',
      UpdateOperationPhase.ready => 'update_ready',
      UpdateOperationPhase.installing => 'update_installing',
      _ => null,
    };
    final bool showProgress =
        controller.updatePhase == UpdateOperationPhase.downloading ||
        controller.updatePhase == UpdateOperationPhase.verifying;
    final Widget actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.end,
      children: <Widget>[
        if (!inDialog || !canDownload && !canInstall && !showProgress)
          OutlinedButton.icon(
            onPressed: controller.busy || controller.updateOperationActive
                ? null
                : () async {
                    await controller.checkForUpdates();
                    await WidgetsBinding.instance.endOfFrame;
                    if (context.mounted &&
                        controller.section == AppSection.settings &&
                        ModalRoute.isCurrentOf(context) == true) {
                      context.findRenderObject()?.showOnScreen();
                    }
                  },
            icon: const Icon(LucideIcons.refreshCw),
            label: Text(strings.get('check_now')),
          ),
        if (canDownload)
          FilledButton.icon(
            onPressed: controller.downloadUpdate,
            icon: const Icon(LucideIcons.download),
            label: Text(
              controller.updatePhase == UpdateOperationPhase.failed
                  ? strings.get('retry')
                  : strings.get('download'),
            ),
          ),
        if (controller.updatePhase == UpdateOperationPhase.downloading)
          OutlinedButton.icon(
            onPressed: controller.cancelUpdateDownload,
            icon: const Icon(LucideIcons.x),
            label: Text(strings.get('cancel')),
          ),
        if (canInstall)
          FilledButton.icon(
            onPressed: () => _confirmInstall(context),
            icon: const Icon(LucideIcons.rotateCw),
            label: Text(
              package?.platform == 'android'
                  ? strings.get('update_install_android')
                  : strings.get('update_restart_install'),
            ),
          ),
        if (offerRelease && (!inDialog || package == null))
          FilledButton.tonalIcon(
            onPressed: () =>
                openExternalLink(context, strings, update.releaseUrl!),
            icon: const Icon(LucideIcons.externalLink),
            label: Text(strings.get('open_release')),
          ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (update?.available == true) ...<Widget>[
          Row(
            children: <Widget>[
              Icon(
                LucideIcons.packageCheck,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  <String>[
                    'v${(update?.version ?? '').replaceFirst(RegExp(r'^v'), '')}',
                    if (package != null) package.variant,
                    if (package != null) _formatUpdateBytes(package.size),
                  ].join('  •  '),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
          if (package == null) ...<Widget>[
            const SizedBox(height: 10),
            WarningBanner(
              title: strings.get('updates'),
              message: strings.get('update_package_unavailable'),
            ),
          ],
          const SizedBox(height: 12),
        ],
        if (statusKey != null) ...<Widget>[
          Text(
            strings.get(statusKey),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (showProgress) ...<Widget>[
          Semantics(
            label: strings.get(statusKey ?? 'update_downloading'),
            value: controller.updateProgress == null
                ? null
                : '${(controller.updateProgress! * 100).round()}%',
            child: LinearProgressIndicator(
              value: controller.updatePhase == UpdateOperationPhase.downloading
                  ? controller.updateProgress
                  : null,
            ),
          ),
          if (controller.updatePhase ==
              UpdateOperationPhase.downloading) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '${_formatUpdateBytes(controller.updateDownloadedBytes)} / '
              '${_formatUpdateBytes(controller.updateTotalBytes)}',
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 12),
        ],
        if (controller.updateError case final message?) ...<Widget>[
          WarningBanner(
            title: strings.get('error_generic'),
            message: message,
            danger: true,
          ),
          const SizedBox(height: 12),
        ],
        if (inDialog)
          actions
        else
          LayoutBuilder(
            builder: (context, constraints) {
              // The installed version sits in the switch's text column, so the
              // update actions always read against what is running now.
              final version = Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: RowInsets.textIndent,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      strings.get('app_version'),
                      key: const ValueKey('settings-app-version'),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontFeatures: VoidlineTheme.tabularFigures,
                      ),
                    ),
                    if (controller.showCurrentVersion ||
                        controller.updatePhase == UpdateOperationPhase.checking)
                      Semantics(
                        liveRegion: true,
                        child: InlineStatus(
                          label: strings.get(
                            controller.showCurrentVersion
                                ? 'already_latest'
                                : 'update_checking',
                          ),
                          tone: controller.showCurrentVersion
                              ? StatusTone.success
                              : StatusTone.neutral,
                          icon: controller.showCurrentVersion
                              ? LucideIcons.circleCheck
                              : LucideIcons.refreshCw,
                        ),
                      ),
                  ],
                ),
              );
              if (constraints.maxWidth < 280 ||
                  MediaQuery.textScalerOf(context).scale(14) > 21) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    version,
                    const SizedBox(height: 8),
                    actions,
                  ],
                );
              }
              return Row(
                children: <Widget>[
                  Expanded(child: version),
                  const SizedBox(width: 16),
                  Expanded(child: actions),
                ],
              );
            },
          ),
      ],
    );
  }

  Future<void> _confirmInstall(BuildContext context) async {
    final strings = controller.strings;
    final package = controller.updateResult?.package;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => VoidlineDialog(
        icon: LucideIcons.refreshCw,
        title: strings.get('update_confirm_title'),
        width: 430,
        content: Text(strings.get('update_confirm_body')),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.get('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              package?.platform == 'android'
                  ? strings.get('update_install_android')
                  : strings.get('update_restart_install'),
            ),
          ),
        ],
      ),
    );
    if (confirmed ?? false) await controller.installDownloadedUpdate();
  }
}

String _formatUpdateBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
}
