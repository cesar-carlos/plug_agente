import 'package:fluent_ui/fluent_ui.dart';
import 'package:plug_agente/core/theme/theme.dart';

class SettingsActionRow extends StatelessWidget {
  const SettingsActionRow({
    required this.leading,
    required this.trailing,
    this.spacing = AppSpacing.md,
    super.key,
  });

  final Widget leading;
  final Widget trailing;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: spacing,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [leading, trailing],
    );
  }
}
