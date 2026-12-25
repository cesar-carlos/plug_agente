import 'package:fluent_ui/fluent_ui.dart';
import 'package:plug_agente/core/theme/theme.dart';
import 'package:plug_agente/shared/widgets/common/form/app_form_field_pair.dart';

/// Lays out [children] in a [Row] with optional flex weights on wide widths
/// and stacks them vertically when the available width is too narrow for
/// side-by-side fields.
class ResponsiveFieldRow extends StatelessWidget {
  const ResponsiveFieldRow({
    required this.children,
    super.key,
    this.flexes,
  });

  final List<Widget> children;
  final List<int>? flexes;

  @override
  Widget build(BuildContext context) => AppFormFieldRow(
    fields: (_) => children,
    flexes: flexes,
    stackedSpacing: AppSpacing.md,
  );
}

/// Pairs a primary form [field] with a secondary [action] button on the
/// right; stacks them and right-aligns the action on narrow widths.
class ResponsiveFieldActionRow extends StatelessWidget {
  const ResponsiveFieldActionRow({
    required this.field,
    required this.action,
    super.key,
  });

  final Widget field;
  final Widget action;

  @override
  Widget build(BuildContext context) => AppFormFieldRow(
    fields: (_) => [
      field,
      Align(alignment: Alignment.centerRight, widthFactor: 1, heightFactor: 1, child: action),
    ],
    flexes: const [1, 0],
    alignment: CrossAxisAlignment.end,
    stackedSpacing: AppSpacing.md,
  );
}
