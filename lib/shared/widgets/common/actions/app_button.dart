import 'package:fluent_ui/fluent_ui.dart';
import 'package:plug_agente/core/theme/theme.dart';
import 'package:plug_agente/l10n/app_localizations.dart';

class AppButton extends StatelessWidget {
  const AppButton({
    required this.label,
    super.key,
    this.onPressed,
    this.icon,
    this.isLoading = false,
    this.isPrimary = true,
    this.isDestructive = false,
    this.isLoadingSemanticsLabelSuffix,
    this.focusNode,
    this.autofocus = false,
    this.tooltip,
    this.semanticsLabel,
    this.labelStyle,
    this.filledBackgroundColor,
    this.filledForegroundColor,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final bool isPrimary;

  /// When [isPrimary] is true and [filledBackgroundColor] is null, uses [AppColors.error].
  final bool isDestructive;

  /// Appended to [label] in semantics when [isLoading] is true.
  ///
  /// When null, the localized [AppLocalizations.buttonLoadingSemanticsSuffix] is used.
  final String? isLoadingSemanticsLabelSuffix;
  final FocusNode? focusNode;
  final bool autofocus;
  final String? tooltip;
  final String? semanticsLabel;

  /// Overrides the Fluent button typography for the label.
  final TextStyle? labelStyle;

  /// Overrides the filled primary background; wins over [isDestructive].
  final Color? filledBackgroundColor;
  final Color? filledForegroundColor;

  @override
  Widget build(BuildContext context) {
    final effectiveOnPressed = isLoading ? null : onPressed;
    final loadingSuffix =
        isLoadingSemanticsLabelSuffix ?? AppLocalizations.of(context)?.buttonLoadingSemanticsSuffix ?? ', loading';
    final text = Text(label, style: labelStyle ?? const TextStyle(fontWeight: FontWeight.w600));
    final child = Stack(
      alignment: Alignment.center,
      children: [
        Visibility(
          visible: !isLoading,
          maintainSize: true,
          maintainState: true,
          maintainAnimation: true,
          child: icon == null
              ? text
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: AppSpacing.sm,
                  children: [
                    Icon(icon, size: 16, color: labelStyle?.color),
                    Flexible(child: text),
                  ],
                ),
        ),
        if (isLoading) const SizedBox.square(dimension: 16, child: ProgressRing(strokeWidth: 2)),
      ],
    );

    final style = _buttonStyle(context);
    final button = isPrimary
        ? FilledButton(
            focusNode: focusNode,
            autofocus: autofocus,
            style: style,
            onPressed: effectiveOnPressed,
            child: child,
          )
        : Button(
            focusNode: focusNode,
            autofocus: autofocus,
            style: style,
            onPressed: effectiveOnPressed,
            child: child,
          );

    return Semantics(
      button: true,
      enabled: effectiveOnPressed != null,
      onTap: effectiveOnPressed,
      label: semanticsLabel ?? (isLoading ? '$label$loadingSuffix' : label),
      excludeSemantics: true,
      child: tooltip?.trim().isNotEmpty ?? false
          ? Tooltip(message: tooltip, excludeFromSemantics: true, child: button)
          : button,
    );
  }

  ButtonStyle _buttonStyle(BuildContext context) {
    final destructive = isPrimary && isDestructive && filledBackgroundColor == null;
    final background = destructive ? context.appColors.error : filledBackgroundColor;
    final foreground = filledForegroundColor ?? (destructive ? AppColors.onAccent : null);
    return ButtonStyle(
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: isPrimary
              ? BorderSide.none
              : BorderSide(color: FluentTheme.of(context).resources.controlStrokeColorDefault),
        ),
      ),
      backgroundColor: isPrimary && background != null ? WidgetStatePropertyAll(background) : null,
      foregroundColor: isPrimary && foreground != null ? WidgetStatePropertyAll(foreground) : null,
    );
  }
}
