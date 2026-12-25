import 'package:fluent_ui/fluent_ui.dart';
import 'package:plug_agente/core/theme/theme.dart';
import 'package:plug_agente/domain/errors/failure_extensions.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/presentation/mappers/agent_profile_validation_messages_l10n.dart';
import 'package:plug_agente/presentation/pages/agent_profile/agent_profile_comparison.dart';

class AgentProfileComparisonDialog extends StatefulWidget {
  const AgentProfileComparisonDialog({required this.comparison, super.key});
  final AgentProfileComparison comparison;

  @override
  State<AgentProfileComparisonDialog> createState() => _AgentProfileComparisonDialogState();
}

class _AgentProfileComparisonDialogState extends State<AgentProfileComparisonDialog> {
  final _choices = <ProfileField, ProfileSource>{};
  ProfileValues? _summary;
  String? _invalid;

  void _review(AppLocalizations l) {
    final parsed = validateProfileValues(widget.comparison.selected(_choices), agentProfileValidationMessages(l));
    setState(() {
      _invalid = parsed.exceptionOrNull()?.toDisplayMessage();
      if (parsed.isSuccess()) _summary = profileValues(parsed.getOrThrow());
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final comparison = widget.comparison;
    final version = comparison.expected.hubProfileVersion;
    final summary = _summary;
    final fields = comparison.differences;
    final text = FluentTheme.of(context).typography;
    final local = version == null ? l.agentProfileNoVersion : '${l.agentProfileVersion} $version';
    return ContentDialog(
      constraints: const BoxConstraints(maxWidth: 790),
      title: Text(summary == null ? l.agentProfileComparisonTitle : l.agentProfileSummary),
      content: SingleChildScrollView(
        key: ValueKey(summary == null),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text('${l.agentProfileLocal} · $local', style: text.bodyStrong)),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    '${l.agentProfileRemote} · ${l.agentProfileVersion} ${comparison.catalog.profileVersion}',
                    style: text.bodyStrong,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            if (summary != null) ...[
              Text(_choices.containsValue(ProfileSource.draft) ? l.agentProfileApplyBoth : l.agentProfileApplyLocal),
              for (final field in ProfileField.values)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: Text(field.label(l), style: text.bodyStrong)),
                      Expanded(
                        flex: 2,
                        child: Text(
                          summary[field]!.isEmpty
                              ? (fields.contains(field) ? l.agentProfileClear : l.agentProfileEmpty)
                              : summary[field]!,
                        ),
                      ),
                    ],
                  ),
                ),
            ] else ...[
              Text(fields.isEmpty ? l.agentProfileSame : l.agentProfileInstructions),
              if (_invalid != null) InfoBar(title: Text(_invalid!), severity: InfoBarSeverity.error),
              for (final field in fields) ...[
                const SizedBox(height: AppSpacing.md),
                Text(field.label(l), style: text.bodyStrong),
                const SizedBox(height: AppSpacing.xs),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final source in ProfileSource.values) ...[
                      if (source == ProfileSource.hub) const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: _Choice(
                          field: field,
                          source: source,
                          value: (source == ProfileSource.hub ? comparison.hub : comparison.local)[field]!,
                          selected: _choices[field] == source,
                          select: () => setState(() {
                            _choices[field] = source;
                            _invalid = null;
                          }),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        Button(onPressed: () => Navigator.of(context).pop(), child: Text(l.btnCancel)),
        if (summary != null) Button(onPressed: () => setState(() => _summary = null), child: Text(l.agentProfileBack)),
        FilledButton(
          onPressed: summary != null
              ? () => Navigator.of(context).pop(_choices)
              : _choices.length == fields.length
              ? () => _review(l)
              : null,
          child: Text(summary == null ? l.agentProfileReview : l.agentProfileConfirm),
        ),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.field,
    required this.source,
    required this.value,
    required this.selected,
    required this.select,
  });
  final ProfileField field;
  final ProfileSource source;
  final String value;
  final bool selected;
  final VoidCallback select;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final side = source == ProfileSource.draft ? l.agentProfileLocal : l.agentProfileRemote;
    final label = value.trim().isEmpty ? l.agentProfileEmpty : value;
    return ToggleButton(
      key: ValueKey((field, source)),
      semanticLabel: '${field.label(l)}, $side, $label',
      checked: selected,
      onChanged: (_) => select(),
      child: Align(alignment: Alignment.centerLeft, child: Text(label)),
    );
  }
}
