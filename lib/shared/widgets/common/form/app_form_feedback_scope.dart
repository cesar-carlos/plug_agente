import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Feedback shared by fields in a form without coupling them to its domain.
///
/// Text fields are addressed by [TextEditingController]. Dropdowns and other
/// controls use [keyedErrors], [requiredKeys] and [focusKey].
class AppFormFeedbackScope extends InheritedWidget {
  const AppFormFeedbackScope({
    required this.errors,
    required this.requiredControllers,
    required this.requiredHint,
    required this.optionalHint,
    required this.focusController,
    required this.focusRequest,
    required this.onChanged,
    required super.child,
    this.keyedErrors = const {},
    this.requiredKeys = const {},
    this.focusKey,
    this.onKeyedChanged,
    super.key,
  });

  final Map<TextEditingController, String> errors;
  final Set<TextEditingController> requiredControllers;
  final String requiredHint;
  final String optionalHint;
  final TextEditingController? focusController;
  final int focusRequest;
  final ValueChanged<TextEditingController> onChanged;
  final Map<Object, String> keyedErrors;
  final Set<Object> requiredKeys;
  final Object? focusKey;
  final ValueChanged<Object>? onKeyedChanged;

  static AppFormFeedbackScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppFormFeedbackScope>();

  String hintForController(TextEditingController? controller) =>
      requiredControllers.contains(controller) ? requiredHint : optionalHint;

  String hintForKey(Object? key) => requiredKeys.contains(key) ? requiredHint : optionalHint;

  @override
  bool updateShouldNotify(AppFormFeedbackScope oldWidget) {
    // Callers such as the action editor allocate a new map on every build.
    // Comparing entries keeps unchanged feedback from rebuilding every field.
    return focusRequest != oldWidget.focusRequest ||
        focusController != oldWidget.focusController ||
        focusKey != oldWidget.focusKey ||
        requiredHint != oldWidget.requiredHint ||
        optionalHint != oldWidget.optionalHint ||
        !mapEquals(errors, oldWidget.errors) ||
        !setEquals(requiredControllers, oldWidget.requiredControllers) ||
        !mapEquals(keyedErrors, oldWidget.keyedErrors) ||
        !setEquals(requiredKeys, oldWidget.requiredKeys);
  }
}

/// Handles validation and one-shot focus requests for a labeled form control.
class AppFormControl<T> extends StatefulWidget {
  const AppFormControl({
    required this.enabled,
    required this.focusRequest,
    required this.builder,
    this.focusNode,
    this.initialValue,
    this.validator,
    this.valueChanges,
    super.key,
  });

  final bool enabled;
  final int? focusRequest;
  final FocusNode? focusNode;
  final T? initialValue;
  final FormFieldValidator<T>? validator;
  final Listenable? valueChanges;
  final Widget Function(FocusNode focusNode, FormFieldState<T> field) builder;

  @override
  State<AppFormControl<T>> createState() => _AppFormControlState<T>();
}

class _AppFormControlState<T> extends State<AppFormControl<T>> {
  final _localFocus = FocusNode();
  FocusNode get _focus => widget.focusNode ?? _localFocus;

  @override
  void initState() {
    super.initState();
    _scheduleFocus();
  }

  @override
  void didUpdateWidget(AppFormControl<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusRequest != widget.focusRequest) _scheduleFocus();
  }

  void _scheduleFocus() {
    final request = widget.focusRequest;
    if (request == null || request == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.focusRequest != request || !_focus.canRequestFocus) return;
      _focus.requestFocus();
      Scrollable.ensureVisible(context, alignment: 0.2);
    });
  }

  @override
  void dispose() {
    _localFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget validatedControl(BuildContext context, Widget? _) => FormField<T>(
      initialValue: widget.initialValue,
      enabled: widget.enabled,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: widget.enabled ? widget.validator : null,
      builder: (field) => widget.builder(_focus, field),
    );

    final changes = widget.valueChanges;
    if (changes == null) return validatedControl(context, null);
    return ListenableBuilder(listenable: changes, builder: validatedControl);
  }
}
