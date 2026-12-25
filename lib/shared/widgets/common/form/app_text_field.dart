import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:plug_agente/core/theme/theme.dart';
import 'package:plug_agente/shared/widgets/common/form/app_form_feedback_scope.dart';
import 'package:plug_agente/shared/widgets/common/form/app_labeled_field.dart';
import 'package:plug_agente/shared/widgets/common/form/field_spec.dart';

class AppTextField extends StatelessWidget {
  const AppTextField({
    required this.label,
    super.key,
    this.fieldSpec,
    this.hint,
    this.controller,
    this.validator,
    this.onChanged,
    this.obscureText = false,
    this.keyboardType,
    this.maxLines = 1,
    this.suffixIcon,
    this.prefixIcon,
    this.enabled = true,
    this.readOnly = false,
    this.inputFormatters,
    this.focusNode,
    this.autofocus = false,
    this.textInputAction,
    this.onSubmitted,
    this.helpTitle,
    this.helpMessage,
    this.helpTooltip,
    this.helpButtonKey,
    this.reserveHelpAffordance = false,
    this.helperText,
    this.labelMinLines = 1,
  });

  final String label;
  final FieldSpec? fieldSpec;
  final String? hint;
  final TextEditingController? controller;
  final String? Function(String?)? validator;
  final ValueChanged<String>? onChanged;
  final bool obscureText;
  final TextInputType? keyboardType;
  final int maxLines;
  final Widget? suffixIcon;
  final Widget? prefixIcon;
  final bool enabled;
  final bool readOnly;
  final List<TextInputFormatter>? inputFormatters;
  final FocusNode? focusNode;
  final bool autofocus;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final String? helpTitle;
  final String? helpMessage;
  final String? helpTooltip;
  final Key? helpButtonKey;
  final bool reserveHelpAffordance;
  final String? helperText;
  final int labelMinLines;

  String? get _effectiveHint => hint ?? fieldSpec?.hint;

  TextInputType? get _effectiveKeyboardType => keyboardType ?? fieldSpec?.keyboardType;

  String? Function(String?)? get _effectiveValidator => validator ?? fieldSpec?.validator;

  List<TextInputFormatter> get _effectiveFormatters {
    final fromSpec = fieldSpec?.formatters ?? const <TextInputFormatter>[];
    final explicit = inputFormatters;
    if (explicit == null || explicit.isEmpty) {
      return fromSpec;
    }
    if (fromSpec.isEmpty) {
      return explicit;
    }
    return <TextInputFormatter>[...fromSpec, ...explicit];
  }

  @override
  Widget build(BuildContext context) {
    final feedback = AppFormFeedbackScope.maybeOf(context);
    final validate = _effectiveValidator;
    final prefix = prefixIcon;
    return AppFormControl<String>(
      enabled: enabled,
      focusNode: focusNode,
      focusRequest: controller != null && controller == feedback?.focusController ? feedback?.focusRequest : null,
      initialValue: controller?.text ?? '',
      valueChanges: controller,
      validator: validate == null ? null : (value) => validate(controller?.text ?? value),
      builder: (focus, field) => AppLabeledField(
        label: label,
        errorText: feedback?.errors[controller] ?? field.errorText,
        helperText: helperText ?? (readOnly ? null : feedback?.hintForController(controller)),
        helpTitle: helpTitle,
        helpMessage: helpMessage,
        helpTooltip: helpTooltip,
        helpButtonKey: helpButtonKey,
        reserveHelpAffordance: reserveHelpAffordance,
        labelMinLines: labelMinLines,
        child: TextBox(
          controller: controller,
          placeholder: _effectiveHint,
          style: context.bodyText,
          obscureText: obscureText,
          keyboardType: _effectiveKeyboardType,
          maxLines: maxLines,
          enabled: enabled,
          readOnly: readOnly,
          inputFormatters: _effectiveFormatters,
          onChanged: (value) {
            field.didChange(value);
            onChanged?.call(value);
            if (controller case final edited?) feedback?.onChanged(edited);
          },
          suffix: suffixIcon,
          prefix: prefix == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(left: AppSpacing.sm),
                  child: IconTheme.merge(data: const IconThemeData(size: 18), child: prefix),
                ),
          focusNode: focus,
          autofocus: autofocus,
          textInputAction: textInputAction,
          onSubmitted: onSubmitted,
        ),
      ),
    );
  }
}
