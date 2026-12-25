import 'package:fluent_ui/fluent_ui.dart';
import 'package:plug_agente/core/theme/theme.dart';

class AppFormFieldPair extends StatelessWidget {
  const AppFormFieldPair({
    required this.first,
    required this.second,
    this.breakpoint = AppLayout.formFieldRowBreakpoint,
    super.key,
  });

  final Widget first;
  final Widget second;
  final double breakpoint;

  @override
  Widget build(BuildContext context) => AppFormFieldRow(
    breakpoint: breakpoint,
    fields: (_) => [first, second],
  );
}

/// A zero flex keeps a trailing action or fixed-width field at its own width.
class AppFormFieldRow extends StatelessWidget {
  const AppFormFieldRow({
    required this.fields,
    this.flexes,
    this.breakpoint = AppLayout.formFieldRowBreakpoint,
    this.stackedSpacing = AppSpacing.sm,
    this.alignment = CrossAxisAlignment.start,
    super.key,
  });

  final List<Widget> Function(bool stacked) fields;
  final List<int>? flexes;
  final double breakpoint;
  final double stackedSpacing;
  final CrossAxisAlignment alignment;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final stacked = AppLayout.formFieldsStack(context, constraints.maxWidth, breakpoint: breakpoint);
      final children = fields(stacked);
      assert(flexes == null || flexes!.length == children.length, 'Provide one flex weight for each field.');

      // Keep the same element tree when the window crosses the breakpoint.
      return Flex(
        direction: stacked ? Axis.vertical : Axis.horizontal,
        mainAxisSize: stacked ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: stacked ? CrossAxisAlignment.stretch : alignment,
        spacing: stacked ? stackedSpacing : AppSpacing.md,
        children: [
          for (var index = 0; index < children.length; index++)
            Expanded(flex: stacked ? 0 : flexes?[index] ?? 1, child: children[index]),
        ],
      );
    },
  );
}
