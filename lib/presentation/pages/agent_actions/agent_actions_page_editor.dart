import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:plug_agente/application/actions/agent_operational_profile_resolver.dart';
import 'package:plug_agente/core/theme/theme.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/presentation/pages/agent_actions/agent_action_draft.dart';
import 'package:plug_agente/presentation/pages/agent_actions/agent_action_draft_kind.dart';
import 'package:plug_agente/presentation/pages/agent_actions/agent_action_draft_mapper.dart';
import 'package:plug_agente/presentation/pages/agent_actions/agent_action_draft_parsers.dart';
import 'package:plug_agente/presentation/pages/agent_actions/agent_action_draft_save_coordinator.dart';
import 'package:plug_agente/presentation/pages/agent_actions/agent_action_draft_validation.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_developer_connection_coordinator.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_draft_fields_builder.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_field_feedback.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_form_header.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_keys.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_pages.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_path_pick_coordinator.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_policy_confirmations.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_policy_panel.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_save_button.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_scheduling_section.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_sections.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_titles.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_editor_widgets.dart';
import 'package:plug_agente/presentation/pages/agent_actions/widgets/editor/agent_action_file_picker.dart';
import 'package:plug_agente/presentation/providers/agent_actions_provider.dart';
import 'package:plug_agente/presentation/widgets/agent_actions/agent_actions_select_builder.dart';
import 'package:plug_agente/shared/widgets/common/feedback/message_modal.dart';
import 'package:plug_agente/shared/widgets/common/form/app_form_feedback_scope.dart';
import 'package:plug_agente/shared/widgets/common/form/app_text_field.dart';
import 'package:plug_agente/shared/widgets/common/navigation/app_paged_view.dart';

class AgentActionEditor extends StatefulWidget {
  const AgentActionEditor({
    required this.provider,
    required this.l10n,
    this.definition,
    this.showChrome = true,
    this.onSaved,
    this.dirtyNotifier,
    this.titleNotifier,
    this.savingNotifier,
    super.key,
  });

  final AgentActionsProvider provider;
  final AgentActionDefinition? definition;
  final AppLocalizations l10n;
  final bool showChrome;
  final VoidCallback? onSaved;

  /// Optional external notifier that mirrors the editor's unsaved-changes
  /// state. The dialog wrapper uses this to prompt before discarding the
  /// draft when the user closes/dismisses the dialog.
  final ValueNotifier<bool>? dirtyNotifier;

  /// Optional external notifier that mirrors the editor title when the host
  /// dialog owns the title bar.
  final ValueNotifier<String>? titleNotifier;
  final ValueNotifier<bool>? savingNotifier;

  @override
  State<AgentActionEditor> createState() => _AgentActionEditorState();
}

const List<AgentActionDraftKind> _editableDraftKinds = <AgentActionDraftKind>[
  AgentActionDraftKind.commandLine,
  AgentActionDraftKind.executable,
  AgentActionDraftKind.script,
  AgentActionDraftKind.jar,
  AgentActionDraftKind.email,
  AgentActionDraftKind.comObject,
  AgentActionDraftKind.developer,
  AgentActionDraftKind.powerShell,
];

class _AgentActionEditorState extends State<AgentActionEditor> {
  /// Single holder for every draft controller and flag the editor used
  /// to keep as 38 loose fields. The widget keeps mutating `_draft.x`
  /// inside `setState` blocks so rebuild semantics stay identical;
  /// `dispose()` and the dirty-listener wiring collapse into a single
  /// call each.
  final AgentActionDraft _draft = AgentActionDraft();

  /// File picker adapter — kept as a field so tests can inject a fake
  /// without monkey-patching the global `FilePicker.platform`.
  final AgentActionFilePicker _filePicker = const AgentActionFilePicker();

  int _pageIndex = 0;
  bool _saving = false;
  final Set<String> _shownDialogWarnings = <String>{};
  Map<TextEditingController, String> _fieldErrors = {};
  TextEditingController? _focusController;
  int _focusRequest = 0;

  bool _showInvalid(DraftValidationInvalid invalid) {
    final errors = <TextEditingController, String>{};
    if (invalid.field == DraftValidationField.requiredFields) {
      for (final entry in AgentActionEditorFieldFeedback.requiredFields(_draft, widget.l10n).entries) {
        if (entry.key.text.trim().isEmpty ||
            (entry.key == _draft.email.to && AgentActionDraftParsers.structuredArguments(entry.key.text).isEmpty)) {
          errors[entry.key] = widget.l10n.formFieldRequired(entry.value);
        }
      }
    } else {
      for (final controller in AgentActionEditorFieldFeedback.controllersFor(_draft, invalid.field)) {
        errors[controller] = invalid.message;
      }
    }
    setState(() {
      _draft.validationMessage = invalid.message;
      _fieldErrors = errors;
      _focusController = errors.keys.firstOrNull;
      _focusRequest++;
      _pageIndex = AgentActionEditorPages.indexForSection(
        invalid.field == DraftValidationField.requiredFields
            ? (_focusController == _draft.identity.name ? 0 : 1)
            : AgentActionEditorFieldFeedback.sectionFor(invalid.field),
      );
    });
    return false;
  }

  void _clearFieldError(TextEditingController controller) {
    if (!_fieldErrors.containsKey(controller)) return;
    setState(() {
      _fieldErrors = Map.of(_fieldErrors)..remove(controller);
      if (_fieldErrors.isEmpty) _draft.validationMessage = null;
    });
  }

  static const AgentOperationalProfileResolver _operationalProfileResolver = AgentOperationalProfileResolver();

  bool get _showInlineFeedback => true;

  @override
  void initState() {
    super.initState();
    _draft.attachChangeListeners(_onDraftChanged);
    _loadDefinition(widget.definition);
    _syncDialogTitle();
  }

  @override
  void didUpdateWidget(AgentActionEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.definition?.id != widget.definition?.id || oldWidget.definition?.type != widget.definition?.type) {
      _loadDefinition(widget.definition);
      _pageIndex = 0;
      _shownDialogWarnings.clear();
    }
    if (oldWidget.l10n != widget.l10n) {
      _syncReadOnlyDisplayControllers();
      _syncDialogTitle();
    }
  }

  @override
  void dispose() {
    _draft.detachChangeListeners(_onDraftChanged);
    _draft.dispose();
    super.dispose();
  }

  void _setValidationMessage(String message) {
    setState(() {
      _draft.validationMessage = message;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _draft.dialogScrollController.hasClients) _draft.dialogScrollController.jumpTo(0);
    });
  }

  void _onDraftChanged() {
    if (_draft.applyingLoadedDefinition) {
      return;
    }
    final wasApproved = _draft.remoteApprovalGranted;
    _draft.invalidateEditorRemoteApproval();
    if (!_draft.isDraftModifiedSinceLoad || wasApproved != _draft.remoteApprovalGranted) {
      setState(_markDraftModified);
    }
  }

  void _markDraftModified({bool invalidatePreflight = true}) {
    if (_draft.applyingLoadedDefinition) {
      return;
    }
    if (invalidatePreflight && !_draft.isDraftModifiedSinceLoad) {
      _draft.isDraftModifiedSinceLoad = true;
      if (_draft.state == AgentActionState.active) {
        _draft.state = AgentActionState.needsValidation;
      }
    }
    widget.dirtyNotifier?.value = true;
  }

  void _syncDialogTitle() {
    final notifier = widget.titleNotifier;
    if (notifier == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final title = _draft.editingActionId == null
          ? AgentActionEditorTitles.createTitle(_draft.draftKind, widget.l10n)
          : AgentActionEditorTitles.editTitle(_draft.draftKind, widget.l10n);
      if (notifier.value == title) {
        return;
      }
      notifier.value = title;
    });
  }

  void _updateDraft(
    VoidCallback update, {
    bool invalidatePreflight = true,
  }) {
    setState(() {
      _draft.invalidateEditorRemoteApproval();
      update();
      _markDraftModified(invalidatePreflight: invalidatePreflight);
    });
  }

  Future<bool> _showValidationDialog(String message) async {
    if (mounted) _setValidationMessage(message);
    return false;
  }

  void _publishDialogWarning(AgentActionEditorDialogWarning warning) {
    if (_showInlineFeedback || _shownDialogWarnings.contains(warning.key)) {
      return;
    }

    _shownDialogWarnings.add(warning.key);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        return;
      }
      await MessageModal.showWarning<void>(
        context: context,
        title: warning.title,
        message: warning.message,
      );
    });
  }

  Future<bool> _showSaveFailureDialog() async {
    final message = widget.provider.errorMessage?.trim();
    if (mounted && message != null && message.isNotEmpty) _setValidationMessage(message);
    return false;
  }

  AgentActionPreflightGateState _preflightGateState() {
    final definition = widget.definition;
    return AgentActionPreflightGateState(
      canSelectActiveState: widget.provider.canSetDefinitionActive(
        _draft.editingActionId,
        draftModified: _draft.isDraftModifiedSinceLoad,
      ),
      isDraftModifiedSinceLoad: _draft.isDraftModifiedSinceLoad,
      hasDefinition: definition != null,
      preflightExpiresAt: definition == null ? null : widget.provider.preflightExpiresAtForDefinition(definition),
      isPreflightExpired: definition != null && widget.provider.isPreflightExpiredForDefinition(definition),
    );
  }

  AgentActionType _actionTypeForDraftKind(AgentActionDraftKind draftKind) =>
      agentActionTypeForDraftKind(draftKind, _draft.powerShellMode);

  void _setDraftKind(AgentActionDraftKind draftKind) {
    _fieldErrors = {};
    _focusController = null;
    _draft.validationMessage = null;
    _draft.draftKind = draftKind;
    if (draftKind == AgentActionDraftKind.powerShell && _isPowerShellModeUnavailable(_draft.powerShellMode)) {
      _draft.powerShellMode = _defaultAvailablePowerShellMode();
    }
    _draft.draftType = _actionTypeForDraftKind(draftKind);
    _syncReadOnlyDisplayControllers();
    _syncDialogTitle();
  }

  void _setPowerShellMode(PowerShellDraftMode mode) {
    _draft.powerShellMode = mode;
    _draft.draftType = _actionTypeForDraftKind(AgentActionDraftKind.powerShell);
    _syncReadOnlyDisplayControllers();
  }

  void _applyDefaultTimeoutPolicy() {
    if (_draft.editingActionId != null || _draft.hasCustomTimeoutPolicy) return;
    _draft.killMainProcessOnTimeout = agentActionDraftTerminatesOnTimeoutByDefault(
      _draft.draftKind,
      _draft.powerShellMode,
    );
    if (!_draft.killMainProcessOnTimeout) _draft.executionPolicy.stopTimeOfDay.clear();
  }

  void _syncReadOnlyDisplayControllers() {
    _setControllerText(_draft.displayBindings.actionTypeDisplay, _draftKindLabel(_draft.draftKind));
    _setControllerText(
      _draft.displayBindings.powerShellModeDisplay,
      powerShellDraftModeLabel(_draft.powerShellMode, widget.l10n),
    );
  }

  void _setControllerText(TextEditingController controller, String text) {
    if (controller.text == text) {
      return;
    }
    controller.text = text;
  }

  String _draftKindLabel(AgentActionDraftKind draftKind) => agentActionDraftKindLabel(draftKind, widget.l10n);

  bool _isDraftKindUnavailable(AgentActionDraftKind draftKind) {
    if (draftKind == AgentActionDraftKind.powerShell) {
      return PowerShellDraftMode.values.every(_isPowerShellModeUnavailable);
    }

    return widget.provider.isActionTypeUnavailable(_actionTypeForDraftKind(draftKind));
  }

  bool _isPowerShellModeUnavailable(PowerShellDraftMode mode) {
    return switch (mode) {
      PowerShellDraftMode.inline => widget.provider.isActionTypeUnavailable(AgentActionType.commandLine),
      PowerShellDraftMode.script => widget.provider.isActionTypeUnavailable(AgentActionType.script),
    };
  }

  PowerShellDraftMode _defaultAvailablePowerShellMode() {
    for (final mode in PowerShellDraftMode.values) {
      if (!_isPowerShellModeUnavailable(mode)) {
        return mode;
      }
    }

    return PowerShellDraftMode.inline;
  }

  /// Thin wrapper around [AgentActionDraftMapper.applyDefinition] that
  /// injects the live provider capabilities and the editor's
  /// `setState`-bound hooks.
  void _loadDefinition(AgentActionDefinition? definition) {
    _fieldErrors = {};
    _focusController = null;
    const mapper = AgentActionDraftMapper();
    mapper.applyDefinition(
      _draft,
      definition,
      capabilities: _draftCapabilities(),
      hooks: _draftMapperHooks(),
    );
    _syncDialogTitle();
  }

  /// Thin wrapper around [AgentActionDraftMapper.clear].
  void _clearDraft([AgentActionDraftKind? draftKind]) {
    _fieldErrors = {};
    _focusController = null;
    const mapper = AgentActionDraftMapper();
    mapper.clear(
      _draft,
      draftKind: draftKind,
      hooks: _draftMapperHooks(),
    );
    _syncDialogTitle();
  }

  AgentActionDraftCapabilities _draftCapabilities() {
    return AgentActionDraftCapabilities(
      remoteAdHocEnabled: widget.provider.isRemoteAdHocAgentActionsEnabled,
      elevatedEnabled: widget.provider.isElevatedAgentActionsEnabled,
    );
  }

  AgentActionDraftMapperHooks _draftMapperHooks() {
    return AgentActionDraftMapperHooks(
      clearDeveloperConnections: () => widget.provider.clearDeveloperData7Connections(notify: false),
      markDirty: (value) => widget.dirtyNotifier?.value = value,
      setDraftKind: _setDraftKind,
      scheduleDeveloperConnectionReload: ({required pathPolicy, required selectedConnectionId}) {
        _developerConnectionCoordinator.scheduleReload(
          pathPolicy: pathPolicy,
          selectedConnectionId: selectedConnectionId,
          runAfterFrame: (Future<void> Function() reload) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || _draft.draftType != AgentActionType.developer) {
                return;
              }
              unawaited(reload());
            });
          },
        );
      },
    );
  }

  bool get _shouldShowProductionPathAllowlistWarning {
    if (!_operationalProfileResolver.isProductionProfile || !_draft.requiresProductionPathAllowlist()) {
      return false;
    }
    return _draft.pathPolicy().allowedWorkingDirectories.isEmpty;
  }

  /// Builds the identity row (name + type + state + preflight info
  /// bar) by feeding the live editor state into the extracted
  /// [AgentActionIdentitySection] / [AgentActionPreflightGateInfoBar].
  Widget _buildIdentitySection(bool saving) {
    final canSelectActiveState = _preflightGateState().canSelectActiveState;
    final preflightInfoBar = AgentActionPreflightGateInfoBar(
      l10n: widget.l10n,
      state: _preflightGateState(),
    );

    return AgentActionIdentitySection(
      l10n: widget.l10n,
      enabled: !saving && widget.provider.canSaveAction,
      isEditing: _draft.editingActionId != null,
      actionTypeDisplayController: _draft.displayBindings.actionTypeDisplay,
      draftKind: _draft.draftKind,
      editableDraftKinds: _editableDraftKinds,
      isDraftKindUnavailable: _isDraftKindUnavailable,
      draftKindLabel: _draftKindLabel,
      onDraftKindChanged: (value) => _updateDraft(() {
        _setDraftKind(value);
        _applyDefaultTimeoutPolicy();
        if (_draft.draftType.isManualLocalOnly) {
          _draft.remoteEnabled = false;
          _draft.remoteAdHoc = false;
          _draft.remoteApprovalGranted = false;
          _draft.allowRemoteRetry = false;
        }
        if (!_draft.draftType.supportsProcessTermination) _draft.runElevated = false;
      }),
      nameController: _draft.identity.name,
      state: _draft.state,
      canSelectActiveState: canSelectActiveState,
      stateLabelForValue: (state) => agentActionEditorStateLabel(state, widget.l10n),
      onStateChanged: (value) {
        if (value == AgentActionState.active && !canSelectActiveState) {
          final warning = AgentActionPreflightGateInfoBar.resolveWarning(
            _preflightGateState(),
            widget.l10n,
          );
          if (warning != null) {
            if (_showInlineFeedback) {
              _setValidationMessage(warning.message);
            } else {
              unawaited(
                MessageModal.showWarning<void>(
                  context: context,
                  title: warning.title,
                  message: warning.message,
                ),
              );
            }
          }
          return;
        }
        _updateDraft(
          () {
            _draft.state = value;
            _draft.validationMessage = null;
          },
          invalidatePreflight: false,
        );
      },
      preflightInfoBar: preflightInfoBar,
      actionTypeDropdownKey: AgentActionEditorKeys.actionTypeDropdown,
      showInlineFeedback: _showInlineFeedback && _draft.editingActionId != null,
    );
  }

  /// Pure validators (no `setState`, no `widget.provider`). Used for the
  /// pre-save checks in [_save]; the per-kind save mapping and policy
  /// validation now live in [AgentActionDraftSaveCoordinator].
  static const AgentActionDraftValidators _validators = AgentActionDraftValidators();

  Set<int>? _tryParseAcceptedExitCodes(String input) => AgentActionDraftParsers.acceptedExitCodes(input);

  Future<bool> _save() async {
    if (_saving || !widget.provider.canSaveAction) return false;
    setState(() => _saving = true);
    widget.savingNotifier?.value = true;
    bool saved;
    try {
      saved = await _saveDraft();
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        widget.savingNotifier?.value = false;
      }
    }
    if (saved && mounted) widget.onSaved?.call();
    return saved;
  }

  Future<bool> _saveDraft() async {
    final preSaveResult = _validators.validateBeforeSave(
      _draft,
      l10n: widget.l10n,
      canSetActive: widget.provider.canSetDefinitionActive(
        _draft.editingActionId,
        draftModified: _draft.isDraftModifiedSinceLoad,
      ),
    );
    if (preSaveResult is DraftValidationInvalid) {
      return _showInvalid(preSaveResult);
    }
    final policyResult = _validators.validatePolicies(_draft, l10n: widget.l10n);
    if (policyResult is DraftValidationInvalid) return _showInvalid(policyResult);
    if (_draft.draftType == AgentActionType.comObject &&
        AgentActionDraftParsers.comObjectArguments(_draft.comObject.arguments.text) == null) {
      return _showInvalid(
        DraftValidationInvalid(
          field: DraftValidationField.comArguments,
          message: widget.l10n.agentActionsFormInvalidComArguments,
        ),
      );
    }
    // accepted-exit-codes payload, but we still need the parsed set
    // for the policy builders below.
    final acceptedExitCodes = _draft.capturesProcessOutput()
        ? _tryParseAcceptedExitCodes(_draft.executionPolicy.acceptedExitCodes.text)
        : const <int>{0};
    if (acceptedExitCodes == null) {
      final message = widget.l10n.agentActionsFormInvalidExitCodes;
      _setValidationMessage(message);
      return _showValidationDialog(message);
    }

    final coordinator = AgentActionDraftSaveCoordinator(
      draft: _draft,
      provider: widget.provider,
      l10n: widget.l10n,
      previousDefinition: widget.definition,
    );
    final outcome = await coordinator.save(acceptedExitCodes: acceptedExitCodes);
    if (!mounted) {
      return false;
    }

    switch (outcome) {
      case AgentActionDraftSaveRejected(:final message):
        if (message == widget.l10n.agentActionsFormPowerShellScriptPathInvalid) {
          return _showInvalid(
            DraftValidationInvalid(field: DraftValidationField.powerShellScriptPathInvalid, message: message),
          );
        }
        return _showValidationDialog(message);
      case AgentActionDraftSaveForwarded(:final result):
        if (result.isSuccess()) {
          break;
        }
        final validationMessage = _draft.validationMessage;
        if (validationMessage != null && validationMessage.isNotEmpty) {
          return _showValidationDialog(validationMessage);
        }
        return _showSaveFailureDialog();
    }

    setState(() {
      _draft.validationMessage = null;
      _draft.isDraftModifiedSinceLoad = false;
    });
    widget.dirtyNotifier?.value = false;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return AgentActionsSelectBuilder(
      listenable: widget.provider,
      selector: () => Object.hashAll([
        widget.provider.canSaveAction,
        widget.provider.isSaving,
        widget.provider.errorMessage,
        widget.provider.isLoadingDeveloperConnections,
        identityHashCode(widget.provider.developerConnections),
        widget.provider.developerConnections.length,
        widget.provider.developerConnectionLookupMessage,
        widget.provider.resolvedDeveloperData7ConfigPath,
        widget.provider.isElevatedAgentActionsEnabled,
        widget.provider.isRemoteAgentActionsEnabled,
        widget.provider.isRemoteAdHocAgentActionsEnabled,
        widget.provider.runtimeSubsystemSnapshot,
      ]),
      builder: _buildContent,
    );
  }

  AgentActionEditorDeveloperConnectionCoordinator get _developerConnectionCoordinator =>
      AgentActionEditorDeveloperConnectionCoordinator(
        draft: _draft,
        provider: widget.provider,
        definition: widget.definition,
        l10n: widget.l10n,
        showInlineFeedback: _showInlineFeedback,
        isMounted: () => mounted,
        onConnectionSelected: _applyDeveloperConnectionSelection,
        onDialogWarning: _publishDialogWarning,
      );

  AgentActionEditorPathPickCoordinator get _pathPickCoordinator => AgentActionEditorPathPickCoordinator(
    draft: _draft,
    l10n: widget.l10n,
    filePicker: _filePicker,
    isMounted: () => mounted,
    onValidationMessage: (message) {
      _setValidationMessage(message);
      if (!_showInlineFeedback) {
        _publishDialogWarning(
          AgentActionEditorDialogWarning(
            key: 'browse_file_error',
            title: widget.l10n.agentActionsValidationTitle,
            message: message,
          ),
        );
      }
    },
    onPathApplied: (void Function() applyPath) {
      setState(() {
        applyPath();
        _draft.validationMessage = null;
      });
    },
  );

  AgentActionEditorDraftFieldsBuilder get _draftFieldsBuilder => AgentActionEditorDraftFieldsBuilder(
    l10n: widget.l10n,
    provider: widget.provider,
    draft: _draft,
    definition: widget.definition,
    enabled: widget.provider.canSaveAction,
    filePicker: _filePicker,
    showInlineFeedback: _showInlineFeedback,
    onSave: () => unawaited(_save()),
    onValidationMessageChanged: (message) {
      setState(() {
        _draft.validationMessage = message;
      });
      final trimmed = message?.trim();
      if (!_showInlineFeedback && trimmed != null && trimmed.isNotEmpty) {
        _publishDialogWarning(
          AgentActionEditorDialogWarning(
            key: 'developer_validation',
            title: widget.l10n.agentActionsValidationTitle,
            message: trimmed,
          ),
        );
      }
    },
    onReloadConnections: _developerConnectionCoordinator.reloadDeveloperConnections,
    onDialogWarning: _showInlineFeedback ? null : _publishDialogWarning,
    onPickExecutableTargetPath: () => _pathPickCoordinator.pickExecutableTargetPath(),
    onPickJarPath: () => _pathPickCoordinator.pickJarPath(),
    onPickJavaExecutablePath: () => _pathPickCoordinator.pickJavaExecutablePath(),
    onPickScriptPath: () => _pathPickCoordinator.pickScriptPath(),
    onPickScriptInterpreterPath: () => _pathPickCoordinator.pickScriptInterpreterPath(),
    onPickPowerShellScriptPath: () => _pathPickCoordinator.pickPowerShellScriptPath(),
    isPowerShellModeUnavailable: _isPowerShellModeUnavailable,
    onPowerShellModeChanged: (value) => _updateDraft(() {
      _setPowerShellMode(value);
      _applyDefaultTimeoutPolicy();
    }),
    onPowerShellExecutableChanged: (value) => _updateDraft(() => _draft.powerShellExecutable = value),
  );

  Widget _buildContent(BuildContext context) {
    final saving = _saving || widget.provider.isSaving;
    final fieldsEnabled = !saving && widget.provider.canSaveAction;
    final saveButton = AgentActionEditorSaveButton(
      l10n: widget.l10n,
      saving: saving,
      enabled: !saving && widget.provider.canSaveAction,
      onPressed: () => unawaited(_save()),
    );
    final policyPages = AgentActionEditorPolicyPanel(
      l10n: widget.l10n,
      provider: widget.provider,
      definition: widget.definition,
      draft: _draft,
      enabled: fieldsEnabled,
      showProductionPathAllowlistWarning: _shouldShowProductionPathAllowlistWarning,
      executionCallbacks: AgentActionExecutionPoliciesCallbacks(
        onMaxAttemptsChanged: (value) => _updateDraft(() => _draft.maxAttempts = value),
        onMaxRuntimeMinutesChanged: (_) {
          _draft.hasCustomTimeoutPolicy = true;
          _markDraftModified();
        },
        onRuntimeUnitChanged: (value) => _updateDraft(() => _draft.setRuntimeUnit(value)),
        onStopTimeChanged: (_) {
          _draft.hasCustomTimeoutPolicy = true;
          _markDraftModified();
        },
        onKillOnTimeoutChanged: (value) => _updateDraft(() {
          _draft.hasCustomTimeoutPolicy = true;
          _draft.killMainProcessOnTimeout = value;
          if (!value) {
            _draft.executionPolicy.stopTimeOfDay.clear();
            _fieldErrors = Map.of(_fieldErrors)..remove(_draft.executionPolicy.stopTimeOfDay);
          }
        }),
        onAllowRemoteRetryChanged: (value) => _updateDraft(() => _draft.allowRemoteRetry = value),
        onRunElevatedChanged: (value) => unawaited(_onRunElevatedChanged(value)),
        onContextInjectionModeChanged: (value) => _updateDraft(() => _draft.contextInjectionMode = value),
        onPathChangePolicyChanged: (value) => _updateDraft(() => _draft.pathChangePolicy = value),
      ),
      runtimeCallbacks: AgentActionRuntimePoliciesCallbacks(
        onConcurrencyBehaviorChanged: (value) => _updateDraft(() => _draft.concurrencyBehavior = value),
        onProcessWindowModeChanged: (value) => _updateDraft(() => _draft.processWindowMode = value),
        onCaptureStdoutChanged: (value) => _updateDraft(() => _draft.captureStdout = value),
        onCaptureStderrChanged: (value) => _updateDraft(() => _draft.captureStderr = value),
        onRedactBeforePersistingChanged: (value) => _updateDraft(() => _draft.redactBeforePersisting = value),
        onStdoutEncodingModeChanged: (value) => _updateDraft(() => _draft.stdoutEncodingMode = value),
        onStderrEncodingModeChanged: (value) => _updateDraft(() => _draft.stderrEncodingMode = value),
        onOnAppExitChanged: (value) => _updateDraft(() => _draft.onAppExit = value),
      ),
      onCatalogChanged: () => _markDraftModified(invalidatePreflight: false),
      onRemoteEnabledChanged: (value) => unawaited(_onRemoteEnabledChanged(value)),
      onRemoteAdHocChanged: (value) => unawaited(_onRemoteAdHocChanged(value)),
      onRemoteFaithfulIoChanged: (value) => _updateDraft(() {
        _draft.remoteFaithfulIo = value;
        _draft.remoteApprovalGranted = false;
      }),
      onNotifyOnSuccessChanged: (value) =>
          _updateDraft(() => _draft.notifyOnSuccess = value, invalidatePreflight: false),
      onNotifyOnFailureChanged: (value) =>
          _updateDraft(() => _draft.notifyOnFailure = value, invalidatePreflight: false),
      onNotifyOnTimeoutChanged: (value) =>
          _updateDraft(() => _draft.notifyOnTimeout = value, invalidatePreflight: false),
    ).bodies();
    final pages = <AppPageItem>[
      AppPageItem(
        id: 'identity',
        label: widget.l10n.agentActionsEditorIdentityTab,
        tooltip: widget.l10n.agentActionsEditorIdentity,
        sectionKey: const ValueKey('agent_action_section_identity'),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildIdentitySection(saving),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(
              label: widget.l10n.agentActionsFormDescription,
              controller: _draft.identity.description,
              hint: widget.l10n.agentActionsEditorDescriptionHint,
              enabled: fieldsEnabled,
              textInputAction: TextInputAction.next,
              maxLines: 3,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(widget.l10n.agentActionsEditorActivationSteps, style: context.bodyMuted),
          ],
        ),
      ),
      AppPageItem(
        id: 'target',
        label: widget.l10n.agentActionsEditorTargetTab,
        tooltip: widget.l10n.agentActionsEditorTarget,
        sectionKey: const ValueKey('agent_action_section_target'),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _draftFieldsBuilder.build(saving),
        ),
      ),
      AppPageItem(
        id: 'schedule',
        label: widget.l10n.agentActionsEditorScheduleTab,
        tooltip: widget.l10n.agentActionsEditorSchedule,
        sectionKey: const ValueKey('agent_action_section_schedule'),
        body: AgentActionEditorSchedulingSection(
          provider: widget.provider,
          l10n: widget.l10n,
          actionId: _draft.editingActionId,
          manualOnly: _draft.draftType.isManualLocalOnly,
          enabled: fieldsEnabled,
        ),
      ),
      AppPageItem(
        id: 'limits',
        label: widget.l10n.agentActionsEditorLimitsTab,
        tooltip: widget.l10n.agentActionsEditorLimits,
        sectionKey: const ValueKey('agent_action_section_limits'),
        body: policyPages.limits,
      ),
      AppPageItem(
        id: 'advanced',
        label: widget.l10n.agentActionsEditorAdvancedTab,
        tooltip: widget.l10n.agentActionsEditorAdvanced,
        summary: widget.l10n.agentActionsEditorAdvancedSummary,
        sectionKey: const ValueKey('agent_action_section_advanced'),
        body: policyPages.advanced,
      ),
      AppPageItem(
        id: 'notifications',
        label: widget.l10n.agentActionsEditorNotificationsTab,
        tooltip: widget.l10n.agentActionsFormNotificationsTitle,
        sectionKey: const ValueKey('agent_action_section_notifications'),
        body: policyPages.notifications,
      ),
    ];
    return AppFormFeedbackScope(
      errors: Map.of(_fieldErrors),
      requiredControllers: {
        ...AgentActionEditorFieldFeedback.requiredFields(_draft, widget.l10n).keys,
        _draft.executionPolicy.maxRuntimeMinutes,
        _draft.executionPolicy.maxConcurrent,
        _draft.executionPolicy.maxQueued,
        _draft.executionPolicy.acceptedExitCodes,
      },
      requiredHint: widget.l10n.agentActionsEditorRequiredHint,
      optionalHint: widget.l10n.agentActionsEditorOptionalHint,
      focusController: _focusController,
      focusRequest: _focusRequest,
      onChanged: _clearFieldError,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AgentActionEditorFormHeader(
            l10n: widget.l10n,
            title: _draft.editingActionId == null
                ? AgentActionEditorTitles.createTitle(_draft.draftKind, widget.l10n)
                : AgentActionEditorTitles.editTitle(_draft.draftKind, widget.l10n),
            showChrome: widget.showChrome,
            showTitle: widget.titleNotifier == null,
            saving: saving,
            canSaveAction: widget.provider.canSaveAction,
            validationMessage: _draft.validationMessage,
            onClearValidation: () {
              setState(() {
                _draft.validationMessage = null;
              });
            },
            onNewDraft: () => setState(_clearDraft),
          ),
          Expanded(
            child: AppPagedView(
              pages: pages,
              currentIndex: _pageIndex,
              scrollController: _draft.dialogScrollController,
              onPageChanged: (index) => setState(() => _pageIndex = index),
              footer: saveButton,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _onRemoteEnabledChanged(bool enabled) => AgentActionEditorPolicyConfirmations.handleRemoteEnabledChanged(
    context: context,
    l10n: widget.l10n,
    definition: widget.definition,
    enabled: enabled,
    onEnable: () => _updateDraft(() {
      _draft.remoteEnabled = true;
      _draft.remoteApprovalGranted = true;
    }),
    onDisable: () => _updateDraft(() {
      _draft.remoteEnabled = false;
      _draft.remoteAdHoc = false;
      _draft.remoteApprovalGranted = false;
    }),
  );

  Future<void> _onRemoteAdHocChanged(bool enabled) => AgentActionEditorPolicyConfirmations.handleRemoteAdHocChanged(
    context: context,
    l10n: widget.l10n,
    enabled: enabled,
    onApply: () => _updateDraft(() => _draft.remoteAdHoc = enabled),
  );

  Future<void> _onRunElevatedChanged(bool enabled) => AgentActionEditorPolicyConfirmations.handleRunElevatedChanged(
    context: context,
    l10n: widget.l10n,
    enabled: enabled,
    onEnable: () => _updateDraft(() => _draft.runElevated = true),
    onDisable: () => _updateDraft(() => _draft.runElevated = false),
  );

  void _applyDeveloperConnectionSelection(String? connectionId) {
    if (connectionId == null || connectionId.trim().isEmpty) {
      return;
    }

    final selectedOption = widget.provider.developerConnections
        .where((option) => option.id == connectionId)
        .firstOrNull;
    if (selectedOption == null) {
      return;
    }

    setState(() {
      _draft.developer.connectionId.text = selectedOption.id;
      _draft.developer.connectionLabel.text = selectedOption.label;
    });
  }
}
