import 'package:fluent_ui/fluent_ui.dart';
import 'package:plug_agente/core/theme/theme.dart';
import 'package:plug_agente/shared/widgets/common/form/app_help_button.dart';

/// Keeps the control mounted while the label, hint or validation message changes.
class AppLabeledField extends StatelessWidget {
  const AppLabeledField({
    required this.label,
    required this.child,
    super.key,
    this.errorText,
    this.helpTitle,
    this.helpMessage,
    this.helpTooltip,
    this.helpButtonKey,
    this.reserveHelpAffordance = false,
    this.helperText,
    this.labelMinLines = 1,
  });

  final String label;
  final Widget child;
  final String? errorText;
  final String? helpTitle;
  final String? helpMessage;
  final String? helpTooltip;
  final Key? helpButtonKey;
  final bool reserveHelpAffordance;
  final String? helperText;
  final int labelMinLines;

  bool get _hasHelp {
    return (helpTitle?.trim().isNotEmpty ?? false) && (helpMessage?.trim().isNotEmpty ?? false);
  }

  Key get _resolvedHelpButtonKey {
    return helpButtonKey ?? ValueKey<String>('app_help_button_${_keyToken(label)}');
  }

  String _keyToken(String value) {
    var token = value.trim().toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '_');
    while (token.startsWith('_')) {
      token = token.substring(1);
    }
    while (token.endsWith('_')) {
      token = token.substring(0, token.length - 1);
    }
    return token;
  }

  @override
  Widget build(BuildContext context) {
    final error = errorText?.trim();
    final hasError = error != null && error.isNotEmpty;
    final message = hasError ? error : helperText;
    final hasHelp = _hasHelp;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: AppSpacing.xs,
      children: [
        if (hasHelp || reserveHelpAffordance)
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: labelMinLines > 1 ? CrossAxisAlignment.end : CrossAxisAlignment.center,
            spacing: AppSpacing.xs,
            children: [
              Expanded(
                child: _FieldLabel(label: label, minLines: labelMinLines),
              ),
              if (hasHelp)
                AppHelpButton(
                  key: _resolvedHelpButtonKey,
                  title: helpTitle!.trim(),
                  message: helpMessage!.trim(),
                  tooltip: helpTooltip,
                  semanticLabel: '$label. ${helpTitle!.trim()}',
                )
              else
                const SizedBox.square(dimension: AppHelpButton.dimension),
            ],
          )
        else
          _FieldLabel(label: label, minLines: labelMinLines),
        child,
        if (message != null && message.isNotEmpty)
          Text(
            message,
            style: hasError ? context.captionText.copyWith(color: context.appColors.error) : context.captionText,
          ),
      ],
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel({required this.label, required this.minLines});

  final String label;
  final int minLines;

  @override
  Widget build(BuildContext context) {
    final style = context.bodyStrong;
    final text = Text(label, style: style);
    if (minLines <= 1) return text;
    final lineHeight = MediaQuery.textScalerOf(context).scale(style.fontSize ?? 14) * (style.height ?? 1);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: lineHeight * minLines),
      child: Align(alignment: Alignment.bottomLeft, heightFactor: 1, child: text),
    );
  }
}
