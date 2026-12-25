import 'package:fluent_ui/fluent_ui.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/shared/widgets/common/form/app_form_feedback_scope.dart';
import 'package:plug_agente/shared/widgets/common/form/app_labeled_field.dart';

class AppDropdown<T> extends StatelessWidget {
  const AppDropdown({
    required this.label,
    required this.value,
    required this.items,
    super.key,
    this.onChanged,
    this.validator,
    this.placeholder,
    this.helpTitle,
    this.helpMessage,
    this.helpTooltip,
    this.helpButtonKey,
    this.reserveHelpAffordance = false,
    this.labelMinLines = 1,
    this.feedbackKey,
    this.helperText,
  });

  final String label;
  final T? value;
  final List<ComboBoxItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final String? Function(T?)? validator;
  final Widget? placeholder;
  final String? helpTitle;
  final String? helpMessage;
  final String? helpTooltip;
  final Key? helpButtonKey;
  final bool reserveHelpAffordance;
  final int labelMinLines;
  final Object? feedbackKey;
  final String? helperText;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final feedback = AppFormFeedbackScope.maybeOf(context);
    final change = onChanged;
    final validate = validator;
    return AppFormControl<T>(
      enabled: change != null,
      focusRequest: feedbackKey != null && feedbackKey == feedback?.focusKey ? feedback?.focusRequest : null,
      initialValue: value,
      validator: validate == null ? null : (_) => validate(value),
      builder: (focus, field) => AppLabeledField(
        label: label,
        errorText: feedback?.keyedErrors[feedbackKey] ?? field.errorText,
        helperText: helperText ?? feedback?.hintForKey(feedbackKey),
        helpTitle: helpTitle,
        helpMessage: helpMessage,
        helpTooltip: helpTooltip,
        helpButtonKey: helpButtonKey,
        reserveHelpAffordance: reserveHelpAffordance,
        labelMinLines: labelMinLines,
        child: SizedBox(
          width: double.infinity,
          child: ComboBox<T>(
            value: value,
            items: items,
            onChanged: change == null
                ? null
                : (value) {
                    field.didChange(value);
                    change(value);
                    if (feedbackKey case final key?) feedback?.onKeyedChanged?.call(key);
                  },
            isExpanded: true,
            focusNode: focus,
            placeholder: placeholder ?? Text('${l10n.formDropdownSelectPrefix}$label'),
          ),
        ),
      ),
    );
  }
}
