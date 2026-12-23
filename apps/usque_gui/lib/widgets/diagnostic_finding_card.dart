import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_strings.dart';
import '../core/diagnostics_presentation.dart';
import '../core/diagnostics_strings.dart';
import '../models/diagnostics_models.dart';
import '../ui/voidline_theme.dart';

class DiagnosticFindingCard extends StatelessWidget {
  const DiagnosticFindingCard({
    required this.finding,
    required this.strings,
    super.key,
  });

  final DiagnosticFinding finding;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final failure = finding.failure;
    final observation = finding.observation;
    final evidence = finding.publicEvidence;
    final theme = Theme.of(context);
    final tokens = VoidlineTokens.of(context);
    final color = diagnosticCheckStatusColor(tokens, finding.status);
    final remediation =
        finding.remediationKey.isNotEmpty && finding.remediationKey != 'none'
        ? finding.remediationKey
        : failure?.remediationKey ?? finding.remediationKey;
    final emphasized =
        finding.status == DiagnosticCheckStatus.warning ||
        finding.status == DiagnosticCheckStatus.failed;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 4, 12),
      child: Material(
        color: emphasized
            ? Color.alphaBlend(
                color.withValues(alpha: 0.12),
                theme.colorScheme.surfaceContainerLow,
              )
            : theme.colorScheme.surfaceContainerHigh.withValues(alpha: 0.55),
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: emphasized ? color.withValues(alpha: 0.30) : tokens.hairline,
          ),
          borderRadius: BorderRadius.circular(VoidlineRadii.control + 2),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (observation != null) ...<Widget>[
                Text(
                  '${diagnosticObservationSourceLabel(strings, observation.source)} · ${diagnosticObservationAvailabilityLabel(strings, observation.availability)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (failure != null) ...<Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        diagnosticFailureTitle(strings, failure.code),
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        failure.code,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontFamily: VoidlineFonts.mono,
                          fontFamilyFallback: VoidlineFonts.monoFallback,
                          color: color,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    _Fact(
                      label: strings.get('diag_stage'),
                      value: failure.stage,
                    ),
                    if (failure.transport != null)
                      _Fact(
                        label: strings.get('transport'),
                        value: failure.transport!,
                      ),
                    if (failure.addressFamily != null)
                      _Fact(
                        label: strings.get('diag_family'),
                        value: failure.addressFamily!,
                      ),
                    _Fact(
                      label: strings.get('diag_retryable'),
                      value: _yesNo(strings, failure.retryable),
                    ),
                    _Fact(
                      label: strings.get('diag_fallback_allowed'),
                      value: _yesNo(strings, failure.fallbackAllowed),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  diagnosticRemediation(strings, remediation),
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: OutlinedButton.icon(
                    onPressed: () => _copySupportInfo(context, failure),
                    icon: const Icon(LucideIcons.copy, size: 17),
                    label: Text(strings.get('diag_copy_support')),
                  ),
                ),
              ] else ...<Widget>[
                Text(
                  finding.status == DiagnosticCheckStatus.skipped &&
                          finding.dependencyReason?.isNotEmpty == true
                      ? diagnosticSkipReason(strings, finding)
                      : _summaryText(strings, finding),
                  style: theme.textTheme.bodyMedium,
                ),
                if (remediation.isNotEmpty &&
                    remediation != 'none') ...<Widget>[
                  const SizedBox(height: 12),
                  Text(
                    diagnosticRemediation(strings, remediation),
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ],
              if (evidence.isNotEmpty) ...<Widget>[
                const SizedBox(height: 10),
                ExpansionTile(
                  key: PageStorageKey<String>('evidence-${finding.checkId}'),
                  title: Text(strings.get('technical_details')),
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  childrenPadding: const EdgeInsets.all(12),
                  children: evidence.indexed
                      .map(
                        (entry) => SelectableText(
                          key: PageStorageKey<String>(
                            'evidence-value-${finding.checkId}-${entry.$1}',
                          ),
                          entry.$2,
                          style: VoidlineTheme.mono(context, size: 12),
                        ),
                      )
                      .toList(growable: false),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _copySupportInfo(
    BuildContext context,
    TransportFailureInfo failure,
  ) async {
    final parts = <String>[
      'code=${failure.code}',
      'stage=${failure.stage}',
      if (failure.transport != null) 'transport=${failure.transport}',
      if (failure.addressFamily != null) 'family=${failure.addressFamily}',
      'retryable=${failure.retryable}',
      'fallback_allowed=${failure.fallbackAllowed}',
    ];
    await Clipboard.setData(ClipboardData(text: parts.join('\n')));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.get('diag_support_copied'))),
      );
    }
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.55,
        ),
        borderRadius: BorderRadius.circular(VoidlineRadii.pill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          '$label · $value',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

String _yesNo(AppStrings strings, bool value) {
  return strings.get(value ? 'diag_yes' : 'diag_no');
}

String _summaryText(AppStrings strings, DiagnosticFinding finding) {
  return diagnosticFindingSummary(strings, finding);
}
