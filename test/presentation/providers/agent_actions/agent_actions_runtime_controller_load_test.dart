import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/use_cases/cancel_agent_action_execution.dart';
import 'package:plug_agente/application/use_cases/delete_agent_action_definition.dart';
import 'package:plug_agente/application/use_cases/get_agent_action_execution.dart';
import 'package:plug_agente/application/use_cases/list_agent_action_definitions.dart';
import 'package:plug_agente/application/use_cases/list_agent_action_executions.dart';
import 'package:plug_agente/application/use_cases/list_developer_data7_connections.dart';
import 'package:plug_agente/application/use_cases/list_recent_agent_action_remote_audit.dart';
import 'package:plug_agente/application/use_cases/preview_agent_action_definition.dart';
import 'package:plug_agente/application/use_cases/run_agent_action_locally.dart';
import 'package:plug_agente/application/use_cases/save_agent_action_definition.dart';
import 'package:plug_agente/application/use_cases/test_agent_action_definition.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/settings/agent_action_retention_settings.dart';
import 'package:plug_agente/core/settings/app_settings_store.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/presentation/providers/agent_actions/agent_actions_definitions_controller.dart';
import 'package:plug_agente/presentation/providers/agent_actions/agent_actions_executions_controller.dart';
import 'package:plug_agente/presentation/providers/agent_actions/agent_actions_history_controller.dart';
import 'package:plug_agente/presentation/providers/agent_actions/agent_actions_remote_audit_controller.dart';
import 'package:plug_agente/presentation/providers/agent_actions/agent_actions_runtime_controller.dart';
import 'package:result_dart/result_dart.dart';
import 'package:uuid/uuid.dart';

class _MockListDefinitions extends Mock implements ListAgentActionDefinitions {}

class _MockListExecutions extends Mock implements ListAgentActionExecutions {}

class _MockSaveDefinition extends Mock implements SaveAgentActionDefinition {}

class _MockDeleteDefinition extends Mock implements DeleteAgentActionDefinition {}

class _MockListDeveloperConnections extends Mock implements ListDeveloperData7Connections {}

class _MockUuid extends Mock implements Uuid {}

class _MockRunAction extends Mock implements RunAgentActionLocally {}

class _MockTestDefinition extends Mock implements TestAgentActionDefinition {}

class _MockPreviewDefinition extends Mock implements PreviewAgentActionDefinition {}

class _MockCancelExecution extends Mock implements CancelAgentActionExecution {}

class _MockListAudit extends Mock implements ListRecentAgentActionRemoteAudit {}

class _MockGetExecution extends Mock implements GetAgentActionExecution {}

void main() {
  test('definition list failure keeps the loaded execution history', () async {
    final listDefinitions = _MockListDefinitions();
    when(listDefinitions.call).thenAnswer((_) async => Failure(ActionValidationFailure('list failed')));
    final store = InMemoryAppSettingsStore();
    final executions = AgentActionsExecutionsController(
      listExecutions: _MockListExecutions(),
      runAction: _MockRunAction(),
      testDefinition: _MockTestDefinition(),
      previewDefinition: _MockPreviewDefinition(),
      cancelExecution: _MockCancelExecution(),
      messageFor: (failure) => failure.toString(),
      onStateChanged: () {},
    );
    executions.executions = [
      AgentActionExecution(
        id: 'execution-1',
        actionId: 'action-1',
        actionType: AgentActionType.script,
        status: AgentActionExecutionStatus.running,
        requestedAt: DateTime.utc(2026, 12, 3),
        source: AgentActionRequestSource.localUi,
      ),
    ];
    final controller = AgentActionsRuntimeController(
      listDefinitions: listDefinitions,
      listExecutions: _MockListExecutions(),
      featureFlags: FeatureFlags(store),
      retentionSettings: AgentActionRetentionSettings(store),
      messageFor: (failure) => failure.toString(),
      onStateChanged: () {},
    );

    await controller.load(
      AgentActionsLoadBootstrap(
        historyController: AgentActionsHistoryController(),
        definitionsController: AgentActionsDefinitionsController(
          saveDefinition: _MockSaveDefinition(),
          deleteDefinition: _MockDeleteDefinition(),
          listDeveloperData7Connections: _MockListDeveloperConnections(),
          uuid: _MockUuid(),
          messageFor: (failure) => failure.toString(),
          onStateChanged: () {},
        ),
        executionsController: executions,
        remoteAuditController: AgentActionsRemoteAuditController(
          listRecentRemoteAudit: _MockListAudit(),
          getExecution: _MockGetExecution(),
          messageFor: (failure) => failure.toString(),
          onStateChanged: () {},
        ),
        isPreflightValidForDefinition: (_) => false,
        syncTriggersForSelection: () async {},
        refreshSelectedSecretReport: () async {},
        now: DateTime.now,
      ),
    );

    expect(controller.errorMessage, isNotNull);
    expect(executions.executions, hasLength(1));
    expect(executions.executions.single.status, AgentActionExecutionStatus.running);
  });
}
