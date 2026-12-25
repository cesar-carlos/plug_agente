import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:plug_agente/application/services/agent_profile_lookup_gateways.dart';
import 'package:plug_agente/application/services/agent_register_profile_provider.dart';
import 'package:plug_agente/application/use_cases/fetch_agent_hub_profile.dart';
import 'package:plug_agente/application/use_cases/lookup_agent_cep.dart';
import 'package:plug_agente/application/use_cases/lookup_agent_cnpj.dart';
import 'package:plug_agente/application/use_cases/sync_agent_profile_with_hub.dart';
import 'package:plug_agente/application/validation/agent_profile_schema.dart';
import 'package:plug_agente/core/di/service_locator.dart';
import 'package:plug_agente/core/logger/app_logger.dart';
import 'package:plug_agente/core/theme/theme.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/errors/failure_extensions.dart';
import 'package:plug_agente/domain/errors/failures.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/presentation/mappers/agent_profile_hub_failure_l10n.dart';
import 'package:plug_agente/presentation/mappers/agent_profile_validation_messages_l10n.dart';
import 'package:plug_agente/presentation/pages/agent_profile/agent_profile_comparison.dart';
import 'package:plug_agente/presentation/pages/agent_profile/agent_profile_form_controller.dart';
import 'package:plug_agente/presentation/pages/agent_profile/agent_profile_save_coordinator.dart';
import 'package:plug_agente/presentation/pages/agent_profile/agent_profile_save_outcome.dart';
import 'package:plug_agente/presentation/pages/agent_profile/widgets/agent_profile_address_section.dart';
import 'package:plug_agente/presentation/pages/agent_profile/widgets/agent_profile_comparison_dialog.dart';
import 'package:plug_agente/presentation/pages/agent_profile/widgets/agent_profile_contact_section.dart';
import 'package:plug_agente/presentation/pages/agent_profile/widgets/agent_profile_identity_section.dart';
import 'package:plug_agente/presentation/pages/agent_profile/widgets/agent_profile_notes_section.dart';
import 'package:plug_agente/presentation/pages/agent_profile/widgets/agent_profile_save_action.dart';
import 'package:plug_agente/presentation/pages/websocket_settings/installation_recovery_dialog.dart';
import 'package:plug_agente/presentation/providers/auth_provider.dart';
import 'package:plug_agente/presentation/providers/config_provider.dart';
import 'package:plug_agente/presentation/providers/connection_provider.dart';
import 'package:plug_agente/shared/widgets/common/feedback/message_modal.dart';
import 'package:plug_agente/shared/widgets/common/feedback/settings_feedback.dart';
import 'package:plug_agente/shared/widgets/common/layout/app_card.dart';
import 'package:plug_agente/shared/widgets/common/layout/settings_components.dart';
import 'package:provider/provider.dart';

class AgentProfilePage extends StatefulWidget {
  const AgentProfilePage({
    this.configId,
    this.lookupAgentCnpj,
    this.lookupAgentCep,
    super.key,
  });

  final String? configId;
  final LookupAgentCnpj? lookupAgentCnpj;
  final LookupAgentCep? lookupAgentCep;

  @override
  State<AgentProfilePage> createState() => _AgentProfilePageState();
}

class _AgentProfilePageState extends State<AgentProfilePage> {
  late final AgentProfileFormController _formController;
  late LookupAgentCnpj _lookupAgentCnpj;
  late LookupAgentCep _lookupAgentCep;
  var _lookupDependenciesInitialized = false;
  final ValueNotifier<bool> _isLookingUpCnpj = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isLookingUpCep = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isSaving = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isFormReady = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _canSave = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _canLookup = ValueNotifier<bool>(true);
  late final VoidCallback _refreshDerivedState;

  AgentProfileSaveCoordinator? _saveCoordinator;
  ConfigProvider? _configProvider;
  Config? _formConfig;

  @override
  void initState() {
    super.initState();
    _formController = AgentProfileFormController();
    _refreshDerivedState = () {
      final saving = _isSaving.value;
      final cnpjBusy = _isLookingUpCnpj.value;
      final cepBusy = _isLookingUpCep.value;
      _canLookup.value = !saving;
      _canSave.value = _isFormReady.value && !saving && !cnpjBusy && !cepBusy;
    };
    _isSaving.addListener(_refreshDerivedState);
    _isLookingUpCnpj.addListener(_refreshDerivedState);
    _isLookingUpCep.addListener(_refreshDerivedState);
    _isFormReady.addListener(_refreshDerivedState);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _setupConfigListener();
      unawaited(_initializePage());
    });
  }

  @override
  void didUpdateWidget(covariant AgentProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.configId != widget.configId) {
      _formController.resetForConfig();
      _isFormReady.value = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        unawaited(_initializePage());
      });
    }
  }

  @override
  void dispose() {
    _configProvider?.removeListener(_onConfigStateChanged);
    _isSaving.removeListener(_refreshDerivedState);
    _isLookingUpCnpj.removeListener(_refreshDerivedState);
    _isLookingUpCep.removeListener(_refreshDerivedState);
    _isFormReady.removeListener(_refreshDerivedState);
    _isLookingUpCnpj.dispose();
    _isLookingUpCep.dispose();
    _isSaving.dispose();
    _isFormReady.dispose();
    _canSave.dispose();
    _canLookup.dispose();
    _formController.dispose();
    super.dispose();
  }

  void _setupConfigListener() {
    _configProvider = context.read<ConfigProvider>()..addListener(_onConfigStateChanged);
    _refreshFormReadyState(_configProvider);
  }

  void _onConfigStateChanged() {
    _initializeFormIfReady(provider: _configProvider);
    _refreshFormReadyState(_configProvider);
  }

  Future<void> _initializePage() async {
    if (!mounted) {
      return;
    }
    final configId = widget.configId;
    if (configId != null) {
      await context.read<ConfigProvider>().loadConfigById(configId);
      if (!mounted) {
        return;
      }
    }
    _initializeFormIfReady();
    _refreshFormReadyState(_configProvider);
  }

  void _initializeFormIfReady({ConfigProvider? provider}) {
    if (!mounted) {
      return;
    }
    final source = provider ?? context.read<ConfigProvider>();
    if (!_formController.fieldsInitialized && !source.isLoading && source.currentConfig != null) {
      if (widget.configId != null && source.currentConfig?.id != widget.configId) return;
      _formConfig = source.currentConfig;
      _formController.initializeFromConfig(source.currentConfig);
    }
  }

  void _refreshFormReadyState(ConfigProvider? provider) {
    final source = provider;
    if (source == null) {
      _isFormReady.value = false;
      return;
    }
    final config = source.currentConfig;
    _isFormReady.value =
        !source.isLoading &&
        config != null &&
        (_formConfig?.sameProfileTarget(config) ?? false) &&
        (widget.configId == null || config.id == widget.configId);
  }

  Future<void> _lookupCnpj() async {
    final l10n = AppLocalizations.of(context);
    if (l10n == null) {
      return;
    }

    _clearProviderError();
    _isLookingUpCnpj.value = true;
    try {
      final result = await _lookupAgentCnpj(
        rawDocument: _formController.documentController.text,
        invalidLengthMessage: l10n.agentProfileLookupCnpjInvalid,
        errorMessages: OpenCnpjLookupErrorMessages(
          emptyResponse: l10n.agentProfileOpenCnpjEmptyResponse,
          invalidPayload: l10n.agentProfileOpenCnpjInvalidPayload,
          notFound: l10n.agentProfileOpenCnpjNotFound,
          rateLimit: l10n.agentProfileOpenCnpjRateLimit,
          networkError: l10n.agentProfileOpenCnpjNetworkError,
          unexpectedError: l10n.agentProfileOpenCnpjUnexpectedError,
        ),
      );

      if (!mounted) {
        return;
      }

      if (result.isError()) {
        await SettingsFeedback.showError(
          context: context,
          title: l10n.modalTitleError,
          message: result.exceptionOrNull()!.toDisplayMessage(),
        );
        return;
      }

      _formController.applyOpenCnpjData(result.getOrThrow());
    } on Object catch (error, stackTrace) {
      AppLogger.error('CNPJ lookup failed unexpectedly', '$error\n$stackTrace');
      if (mounted) {
        await SettingsFeedback.showError(
          context: context,
          title: l10n.modalTitleError,
          message: l10n.errorUnexpected,
        );
      }
    } finally {
      if (mounted) {
        _isLookingUpCnpj.value = false;
      }
    }
  }

  Future<void> _lookupCep() async {
    final l10n = AppLocalizations.of(context);
    if (l10n == null) {
      return;
    }

    _clearProviderError();
    _isLookingUpCep.value = true;
    try {
      final result = await _lookupAgentCep(
        rawPostalCode: _formController.postalCodeController.text,
        invalidLengthMessage: l10n.agentProfileLookupCepInvalid,
        errorMessages: ViaCepLookupErrorMessages(
          emptyResponse: l10n.agentProfileViaCepEmptyResponse,
          notFound: l10n.agentProfileViaCepNotFound,
          invalidPayload: l10n.agentProfileViaCepInvalidPayload,
          networkError: l10n.agentProfileViaCepNetworkError,
          unexpectedError: l10n.agentProfileViaCepUnexpectedError,
        ),
      );

      if (!mounted) {
        return;
      }

      if (result.isError()) {
        await SettingsFeedback.showError(
          context: context,
          title: l10n.modalTitleError,
          message: result.exceptionOrNull()!.toDisplayMessage(),
        );
        return;
      }

      _formController.applyViaCepData(result.getOrThrow());
    } on Object catch (error, stackTrace) {
      AppLogger.error('CEP lookup failed unexpectedly', '$error\n$stackTrace');
      if (mounted) {
        await SettingsFeedback.showError(
          context: context,
          title: l10n.modalTitleError,
          message: l10n.errorUnexpected,
        );
      }
    } finally {
      if (mounted) {
        _isLookingUpCep.value = false;
      }
    }
  }

  Future<void> _saveProfile() async {
    final l10n = AppLocalizations.of(context);
    if (l10n == null) {
      return;
    }

    final parseResult = validateProfileValues(_formController.readDraft(), agentProfileValidationMessages(l10n));

    if (parseResult.isError()) {
      await SettingsFeedback.showError(
        context: context,
        title: l10n.modalTitleError,
        message: parseResult.exceptionOrNull()!.toDisplayMessage(),
      );
      return;
    }

    final profile = parseResult.getOrThrow();
    _formController.applyValidatedProfile(profile);

    _clearProviderError();
    _isSaving.value = true;
    AgentProfileSaveOutcome? outcome;
    try {
      outcome = await _resolveSaveCoordinator().save(
        profile,
        localizations: l10n,
      );
    } on Object catch (error, stackTrace) {
      AppLogger.error('Agent profile save failed unexpectedly', '$error\n$stackTrace');
      if (mounted) {
        await SettingsFeedback.showError(
          context: context,
          title: l10n.modalTitleError,
          message: l10n.errorUnexpected,
        );
      }
      return;
    } finally {
      if (mounted) {
        _isSaving.value = false;
      }
    }

    if (!mounted) {
      return;
    }

    await _showSaveFeedback(l10n, outcome);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_lookupDependenciesInitialized) {
      _lookupDependenciesInitialized = true;
      _lookupAgentCnpj = widget.lookupAgentCnpj ?? getIt<LookupAgentCnpj>();
      _lookupAgentCep = widget.lookupAgentCep ?? getIt<LookupAgentCep>();
    }
  }

  AgentProfileSaveCoordinator _resolveSaveCoordinator() {
    return _saveCoordinator ??= AgentProfileSaveCoordinator(
      configProvider: context.read<ConfigProvider>(),
      authProvider: context.read<AuthProvider>(),
      connectionProvider: context.read<ConnectionProvider>(),
      syncAgentProfileWithHub: getIt<SyncAgentProfileWithHub>(),
      fetchAgentHubProfile: getIt<FetchAgentHubProfile>(),
      registerProfileProvider: getIt<AgentRegisterProfileProvider>(),
    );
  }

  Future<void> _showSaveFeedback(
    AppLocalizations l10n,
    AgentProfileSaveOutcome outcome,
  ) async {
    switch (outcome) {
      case AgentProfileSaveLocalFailure(errorMessage: final message):
        await SettingsFeedback.showError(
          context: context,
          title: l10n.modalTitleErrorSaving,
          message: message,
        );
      case final AgentProfileSaveHubPartialFailure failureOutcome:
        final detail = failureOutcome.failure.toAgentProfileHubDisplayMessage(l10n);
        if (failureOutcome.isDocumentConflict) {
          final confirmed = await SettingsFeedback.showConfirmation(
            context: context,
            title: l10n.installationConflictTitle,
            message: l10n.installationConflict,
            confirmText: l10n.installationRecover,
            cancelText: l10n.btnCancel,
          );
          if (confirmed && mounted) {
            await showInstallationRecovery(context);
            if (mounted) {
              _formController.resetForConfig();
              _initializeFormIfReady();
              _refreshFormReadyState(_configProvider);
            }
          }
          return;
        }
        if (failureOutcome.isVersionConflict) {
          final compare = await SettingsFeedback.showConfirmation(
            context: context,
            title: l10n.agentProfileHubVersionConflictTitle,
            message: l10n.agentProfileConflict,
            confirmText: l10n.agentProfileCompare,
            cancelText: l10n.btnClose,
          );
          if (compare && mounted) {
            await _compareProfile();
          }
          return;
        }
        if (failureOutcome.canRetry) {
          await MessageModal.show<void>(
            context: context,
            type: MessageType.error,
            title: l10n.agentProfileHubSavePartialTitle,
            message: l10n.agentProfileHubSavePartialMessage(detail),
            confirmText: l10n.agentProfileActionRetrySync,
            cancelText: l10n.btnClose,
            onConfirm: () {
              unawaited(_retryHubSync(l10n, failureOutcome.profile));
            },
          );
          return;
        }
        await SettingsFeedback.showError(
          context: context,
          title: l10n.agentProfileHubSavePartialTitle,
          message: l10n.agentProfileHubSavePartialMessage(detail),
        );
      case AgentProfileSaveHubCatalogPersistFailure(:final message):
        await SettingsFeedback.showWarning(
          context: context,
          title: l10n.agentProfileHubCatalogPersistFailedTitle,
          message: l10n.agentProfileHubCatalogPersistFailedMessage(message),
        );
      case AgentProfileSaveReloadedFromHub(:final profile):
        _formController.applyValidatedProfile(profile);
        await SettingsFeedback.showSuccess(
          context: context,
          title: l10n.modalTitleSuccess,
          message: l10n.agentProfileReloadFromHubSuccess,
        );
      case AgentProfileSaveSynced():
        await SettingsFeedback.showSuccess(
          context: context,
          title: l10n.modalTitleSuccess,
          message: l10n.agentProfileSaveSuccessSynced,
        );
      case AgentProfileSaveLocalOnly():
        await SettingsFeedback.showSuccess(
          context: context,
          title: l10n.modalTitleSuccess,
          message: l10n.agentProfileSaveSuccessLocal,
        );
    }
  }

  Future<void> _retryHubSync(AppLocalizations l10n, AgentProfile profile) async {
    _isSaving.value = true;
    final AgentProfileSaveOutcome outcome;
    try {
      outcome = await _resolveSaveCoordinator().retryHubSync(
        profile,
        validationMessages: agentProfileValidationMessages(l10n),
        localizations: l10n,
      );
    } finally {
      if (mounted) _isSaving.value = false;
    }
    if (mounted) await _showSaveFeedback(l10n, outcome);
  }

  Future<void> _compareProfile() async {
    if (_isSaving.value || !_canSave.value) return;
    final l = AppLocalizations.of(context)!;
    final config = _configProvider?.currentConfig;
    if (config == null ||
        !(_formConfig?.sameProfileTarget(config) ?? false) ||
        (widget.configId != null && widget.configId != config.id)) {
      await SettingsFeedback.showWarning(
        context: context,
        title: l.agentProfileComparisonTitle,
        message: l.agentProfileChanged,
      );
      return;
    }
    final draft = _formController.readDraft();
    final coordinator = _resolveSaveCoordinator();
    _isSaving.value = true;
    try {
      final response = await coordinator.compare(config, draft, l);
      if (!mounted) return;
      _isSaving.value = false;
      if (response.isError()) {
        await _comparisonFailure(response.exceptionOrNull()!, l);
        return;
      }
      final comparison = response.getOrThrow();
      bool unchanged() =>
          mounted &&
          comparison.matchesDraft(_formController.readDraft()) &&
          (_formConfig?.sameProfileTarget(config) ?? false) &&
          (widget.configId == null || widget.configId == config.id);
      if (!unchanged()) {
        await _comparisonFailure(ProfileVersionConflictFailure(l.agentProfileChanged), l);
        return;
      }
      final choices = await showDialog<Map<ProfileField, ProfileSource>>(
        context: context,
        builder: (_) => AgentProfileComparisonDialog(comparison: comparison),
      );
      if (!mounted || choices == null) return;
      _isSaving.value = true;
      final result = await coordinator.reconcile(comparison, choices, l, draftUnchanged: unchanged);
      if (!mounted) return;
      _isSaving.value = false;
      if (result.isError()) {
        await _comparisonFailure(result.exceptionOrNull()!, l);
        return;
      }
      if (!unchanged() || !(_configProvider?.currentConfig?.sameProfileTarget(config) ?? false)) {
        await _comparisonFailure(ProfileVersionConflictFailure(l.agentProfileChanged), l);
        return;
      }
      _formController.applyValidatedProfile(result.getOrThrow());
      await SettingsFeedback.showSuccess(context: context, title: l.modalTitleSuccess, message: l.agentProfileDone);
    } on Object catch (error, stackTrace) {
      AppLogger.error('Profile comparison failed', '${error.runtimeType}\n$stackTrace');
      if (mounted) {
        _isSaving.value = false;
        await SettingsFeedback.showError(
          context: context,
          title: l.modalTitleError,
          message: l.agentProfileUnconfirmed,
        );
      }
    } finally {
      if (mounted) _isSaving.value = false;
    }
  }

  Future<void> _comparisonFailure(Object error, AppLocalizations l) async {
    if (error is Failure) error.log(operation: 'compareAgentProfile');
    final message = switch (error) {
      ProfileVersionConflictFailure() => l.agentProfileChanged,
      Failure(:final context) when context['code'] == 'AGENT_DOCUMENT_CONFLICT' => l.agentProfileOtherDocument,
      _ => error.toAgentProfileHubDisplayMessage(l),
    };
    await SettingsFeedback.showWarning(context: context, title: l.agentProfileComparisonTitle, message: message);
  }

  void _clearProviderError() {
    final provider = _configProvider ?? context.read<ConfigProvider>();
    if (provider.error.isNotEmpty) {
      provider.clearError();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final viewModel = context.select<ConfigProvider, _ConfigViewModel>(
      (provider) => _ConfigViewModel(
        isLoading: provider.isLoading,
        error: provider.error,
      ),
    );
    final isInitialLoading = viewModel.isLoading && !_formController.fieldsInitialized;

    return ScaffoldPage(
      header: PageHeader(
        title: Text(
          l10n.navAgentProfile,
          style: context.sectionTitle,
        ),
        commandBar: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          child: AgentProfileSaveAction(
            isSaving: _isSaving,
            canSave: _canSave,
            saveLabel: l10n.agentProfileActionSave,
            onPressed: _saveProfile,
          ),
        ),
      ),
      content: Padding(
        padding: AppLayout.pagePadding(context),
        child: AppLayout.centeredContent(
          child: isInitialLoading
              ? _AgentProfileLoading(message: l10n.agentProfileLoading)
              : SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.only(right: AppLayout.scrollbarPadding),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: AppLayout.maxWideFormWidth),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (viewModel.error.isNotEmpty) ...[
                            InfoBar(
                              title: Text(l10n.modalTitleError),
                              content: SelectableText(viewModel.error),
                              severity: InfoBarSeverity.error,
                              isLong: true,
                            ),
                            const SizedBox(height: AppSpacing.md),
                          ],
                          Align(
                            alignment: Alignment.centerRight,
                            child: ValueListenableBuilder<bool>(
                              valueListenable: _canSave,
                              builder: (context, enabled, _) => Button(
                                onPressed: enabled ? _compareProfile : null,
                                child: Text(l10n.agentProfileCompare),
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          SettingsSectionBlock(
                            title: l10n.agentProfileFormSectionTitle,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AppCard(
                                  child: AgentProfileIdentitySection(
                                    controller: _formController,
                                    l10n: l10n,
                                    isLookingUpCnpj: _isLookingUpCnpj,
                                    canLookup: _canLookup,
                                    onLookupCnpj: () => unawaited(_lookupCnpj()),
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.md),
                                AgentProfileContactSection(
                                  controller: _formController,
                                  l10n: l10n,
                                ),
                                const SizedBox(height: AppSpacing.md),
                                AgentProfileAddressSection(
                                  controller: _formController,
                                  l10n: l10n,
                                  isLookingUpCep: _isLookingUpCep,
                                  canLookup: _canLookup,
                                  onLookupCep: () => unawaited(_lookupCep()),
                                ),
                                const SizedBox(height: AppSpacing.md),
                                AgentProfileNotesSection(
                                  controller: _formController,
                                  l10n: l10n,
                                ),
                                const SizedBox(height: AppSpacing.lg),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: AgentProfileSaveAction(
                                    isSaving: _isSaving,
                                    canSave: _canSave,
                                    saveLabel: l10n.agentProfileActionSave,
                                    onPressed: _saveProfile,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

@immutable
class _ConfigViewModel {
  const _ConfigViewModel({
    required this.isLoading,
    required this.error,
  });

  final bool isLoading;
  final String error;

  @override
  bool operator ==(Object other) {
    return identical(this, other) || other is _ConfigViewModel && other.isLoading == isLoading && other.error == error;
  }

  @override
  int get hashCode => Object.hash(isLoading, error);
}

class _AgentProfileLoading extends StatelessWidget {
  const _AgentProfileLoading({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ProgressRing(),
          const SizedBox(height: AppSpacing.md),
          Text(message),
        ],
      ),
    );
  }
}
