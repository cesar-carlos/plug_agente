import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:plug_agente/application/services/agent_register_profile_provider.dart';
import 'package:plug_agente/application/use_cases/list_client_tokens.dart';
import 'package:plug_agente/application/use_cases/recover_agent_installation.dart';
import 'package:plug_agente/application/validation/config_validator.dart';
import 'package:plug_agente/core/di/service_locator.dart';
import 'package:plug_agente/core/theme/theme.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/repositories/i_agent_config_repository.dart';
import 'package:plug_agente/domain/repositories/i_hub_session_store.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/presentation/pages/websocket_settings/installation_recovery_controller.dart';
import 'package:plug_agente/presentation/providers/auth_provider.dart';
import 'package:plug_agente/presentation/providers/config_provider.dart';
import 'package:plug_agente/presentation/providers/connection_provider.dart';
import 'package:plug_agente/shared/widgets/common/actions/app_button.dart';
import 'package:plug_agente/shared/widgets/common/feedback/inline_feedback_card.dart';
import 'package:plug_agente/shared/widgets/common/feedback/settings_feedback.dart';
import 'package:plug_agente/shared/widgets/common/form/app_text_field.dart';
import 'package:plug_agente/shared/widgets/common/form/brazilian_field_formatters.dart';
import 'package:plug_agente/shared/widgets/common/form/password_field.dart';
import 'package:provider/provider.dart';

Future<void> showInstallationRecovery(BuildContext context, {String? server}) async {
  final configs = context.read<ConfigProvider>();
  final previous = configs.currentConfig;
  final l = AppLocalizations.of(context)!;
  if (previous == null || configs.isLoading || ConfigValidator().validate(previous, forPersistence: true).isError()) {
    await SettingsFeedback.showWarning(context: context, title: l.installationRecover, message: l.installationDatabase);
    return;
  }
  final controller = InstallationRecoveryController(
    getIt<InstallationRecoveryGateway>(),
    getIt<IAgentConfigRepository>(),
    getIt<ListClientTokens>(),
    getIt<IHubSessionStore>(),
    getIt<AgentRegisterProfileProvider>(),
    configs,
    context.read<AuthProvider>(),
    context.read<ConnectionProvider>(),
  );
  final done = await showDialog<bool>(
    context: context,
    builder: (_) => InstallationRecoveryDialog(
      controller: controller,
      previous: previous,
      server: server ?? previous.serverUrl,
    ),
  );
  if (done == true && context.mounted) {
    await SettingsFeedback.showSuccess(context: context, title: l.installationRecover, message: l.installationDone);
  }
}

class InstallationRecoveryDialog extends StatefulWidget {
  const InstallationRecoveryDialog({required this.controller, required this.previous, required this.server, super.key});
  final InstallationRecoveryController controller;
  final Config previous;
  final String server;

  @override
  State<InstallationRecoveryDialog> createState() => _InstallationRecoveryDialogState();
}

class _InstallationRecoveryDialogState extends State<InstallationRecoveryDialog> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  RecoverySelection? _selection;
  OwnedAgent? _agent;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final selection = _selection;
    final agent = _agent;
    try {
      if (selection == null) {
        final result = await widget.controller.gateway.discover(widget.server, _username.text.trim(), _password.text);
        if (!mounted) return;
        if (result.isError()) {
          _fail(result.exceptionOrNull());
          return;
        }
        final found = result.getOrThrow();
        if (_matches(found).isEmpty) {
          _error = 'EMPTY';
          return;
        }
        _selection = found;
      } else if (agent != null) {
        final result = await widget.controller.confirm(widget.previous, selection, agent, _password.text);
        if (!mounted) return;
        _password.clear();
        if (result.isSuccess()) {
          Navigator.of(context).pop(true);
          return;
        }
        _fail(result.exceptionOrNull());
        _selection = null;
        _agent = null;
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Iterable<OwnedAgent> _matches(RecoverySelection selection) {
    final doc = widget.previous.cnaeCnpjCpf.replaceAll(RegExp(r'\D'), '');
    return selection.agents.where((a) => doc.isEmpty || a.document == doc);
  }

  void _fail(Exception? error) {
    _error = error is domain.Failure ? (error.context['code'] as String? ?? 'NETWORK') : 'NETWORK';
  }

  String _message(AppLocalizations l) => switch (_error) {
    'SESSION_ACTIVE' => l.installationSession,
    'INSTALLATION_CHANGED' => l.installationChanged,
    'FORBIDDEN' => l.installationForbidden,
    'UNAVAILABLE' => l.installationUnavailable,
    'VERIFY' => l.installationVerify,
    'STORAGE' => l.installationStorage,
    'CONNECT' => l.installationConnect,
    'URL' => l.installationUrl,
    'PROFILE' => l.installationProfile,
    'DATABASE' => l.installationDatabase,
    'CONFIG' => l.installationConfig,
    'EMPTY' => l.installationEmpty,
    _ => l.installationNetwork,
  };

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final selection = _selection;
    final enabled = selection == null ? _username.text.trim().isNotEmpty && _password.text.isNotEmpty : _agent != null;
    return PopScope(
      canPop: !_busy,
      child: ContentDialog(
        constraints: const BoxConstraints(maxWidth: 580),
        title: Text(l.installationRecover),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.server),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                InfoBar(title: Text(_message(l)), severity: InfoBarSeverity.error),
              ],
              const SizedBox(height: AppSpacing.md),
              if (selection == null) ...[
                Text(l.installationOwner),
                const SizedBox(height: AppSpacing.md),
                AppTextField(
                  label: '${l.agentProfileFieldEmail} / ${l.wsFieldUsername}',
                  controller: _username,
                  enabled: !_busy,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: AppSpacing.md),
                PasswordField(controller: _password, enabled: !_busy, onChanged: (_) => setState(() {})),
              ] else ...[
                InlineFeedbackCard(
                  severity: InfoBarSeverity.warning,
                  title: l.installationWarningTitle,
                  message: selection.provisionalIds.contains(widget.previous.agentId)
                      ? '${l.installationWarning}\n\n${l.installationProvisionalCleanup}'
                      : l.installationWarning,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(l.installationChoose),
                Text('${widget.previous.host} / ${widget.previous.databaseName}'),
                RadioGroup<OwnedAgent>(
                  groupValue: _agent,
                  onChanged: (value) {
                    if (!_busy) {
                      setState(() {
                        _agent = value;
                      });
                    }
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final a in _matches(selection))
                        Padding(
                          padding: const EdgeInsets.only(top: AppSpacing.sm),
                          child: RadioButton<OwnedAgent>(
                            value: a,
                            enabled: !_busy,
                            content: Text(
                              '${a.name}\n${BrazilianFieldFormatters.format(a.document, BrazilianFieldFormatters.document)}\n${a.id}',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          AppButton(
            label: l.btnCancel,
            isPrimary: false,
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          ),
          AppButton(
            label: selection == null ? l.installationFind : l.installationConfirm,
            isLoading: _busy,
            onPressed: !_busy && enabled ? () => unawaited(_submit()) : null,
          ),
        ],
      ),
    );
  }
}
