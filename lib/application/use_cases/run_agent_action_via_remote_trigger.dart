import 'package:plug_agente/application/use_cases/dispatch_agent_action_trigger.dart';
import 'package:plug_agente/core/constants/agent_action_rpc_constants.dart';
import 'package:plug_agente/core/constants/agent_action_trigger_constants.dart';
import 'package:plug_agente/core/constants/agent_action_validation_constants.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/domain/repositories/i_agent_action_repository.dart';
import 'package:result_dart/result_dart.dart';

/// Runs a saved action for Hub JSON-RPC by dispatching an enabled `remote` trigger.
class RunAgentActionViaRemoteTrigger {
  RunAgentActionViaRemoteTrigger(
    this._repository,
    this._dispatchTrigger,
  );

  final IAgentActionRepository _repository;
  final DispatchAgentActionTrigger _dispatchTrigger;

  Future<Result<AgentActionExecution>> call({
    required String actionId,
    required String idempotencyKey,
    String? expectedDefinitionHash,
    String? triggerId,
    String? requestedBy,
    String? traceId,
  }) async {
    final trimmedActionId = actionId.trim();
    if (trimmedActionId.isEmpty) {
      return Failure(
        ActionValidationFailure.withContext(
          message: 'Action id is required for remote trigger dispatch.',
          context: const {
            'field': 'actionId',
            'reason': AgentActionValidationConstants.fieldRequiredReason,
            'user_message': 'Informe a acao que sera executada remotamente.',
          },
        ),
      );
    }

    final trimmedIdempotencyKey = idempotencyKey.trim();
    if (trimmedIdempotencyKey.isEmpty) {
      return Failure(
        ActionValidationFailure.withContext(
          message: 'Remote agent action run requires an idempotency key.',
          code: AgentActionFailureCode.remoteIdempotencyRequired,
          context: const {
            'field': 'idempotencyKey',
            'reason': AgentActionRpcConstants.remoteIdempotencyRequiredRpcReason,
            'user_message': 'Informe uma chave de idempotencia para a execucao remota.',
          },
        ),
      );
    }

    final resolvedTriggerResult = await resolveEnabledRemoteTriggerId(
      actionId: trimmedActionId,
      triggerId: triggerId,
    );
    if (resolvedTriggerResult.isError()) {
      return Failure(resolvedTriggerResult.exceptionOrNull()!);
    }

    return _dispatchTrigger(
      expectedActionId: trimmedActionId,
      expectedDefinitionHash: expectedDefinitionHash,
      triggerId: resolvedTriggerResult.getOrThrow(),
      idempotencyKey: trimmedIdempotencyKey,
      requestedBy: requestedBy?.trim(),
      traceId: traceId?.trim(),
    );
  }

  /// Resolves the enabled `remote` trigger that [call] would dispatch, without enqueueing.
  Future<Result<String>> resolveEnabledRemoteTriggerId({
    required String actionId,
    String? triggerId,
  }) async {
    final trimmedActionId = actionId.trim();
    if (trimmedActionId.isEmpty) {
      return Failure(
        ActionValidationFailure.withContext(
          message: 'Action id is required for remote trigger dispatch.',
          context: const {
            'field': 'actionId',
            'reason': AgentActionValidationConstants.fieldRequiredReason,
            'user_message': 'Informe a acao que sera executada remotamente.',
          },
        ),
      );
    }

    return _resolveRemoteTriggerId(
      actionId: trimmedActionId,
      triggerId: triggerId,
    );
  }

  Future<Result<String>> _resolveRemoteTriggerId({
    required String actionId,
    required String? triggerId,
  }) async {
    final definitionResult = await _repository.getDefinition(actionId);
    if (definitionResult.isError()) {
      final failure = definitionResult.exceptionOrNull()!;
      if (failure is ActionNotFoundFailure) {
        return Failure(
          await _missingActionFailure(
            actionId: actionId,
            triggerId: triggerId,
          ),
        );
      }
      return Failure(failure);
    }

    final trimmedTriggerId = triggerId?.trim();
    if (trimmedTriggerId != null && trimmedTriggerId.isNotEmpty) {
      return _validateExplicitRemoteTrigger(
        actionId: actionId,
        triggerId: trimmedTriggerId,
      );
    }

    final triggersResult = await _repository.listTriggers(
      actionId: actionId,
      isEnabled: true,
      types: const <AgentActionTriggerType>{AgentActionTriggerType.remote},
    );
    if (triggersResult.isError()) {
      return Failure(triggersResult.exceptionOrNull()!);
    }

    final triggers = triggersResult.getOrThrow();
    if (triggers.isEmpty) {
      return Failure(
        ActionValidationFailure.withContext(
          message: 'Remote agent action run requires an enabled remote trigger.',
          code: AgentActionFailureCode.remoteTriggerRequired,
          context: {
            'action_id': actionId,
            'reason': AgentActionTriggerConstants.remoteTriggerRequiredReason,
            'user_message': 'Cadastre e habilite um gatilho remoto para esta acao antes de executar pelo Hub.',
          },
        ),
      );
    }
    if (triggers.length > 1) {
      return Failure(
        ActionValidationFailure.withContext(
          message: 'Multiple enabled remote triggers found for the action.',
          code: AgentActionFailureCode.remoteTriggerAmbiguous,
          context: {
            'action_id': actionId,
            'trigger_ids': triggers.map((trigger) => trigger.id).toList(growable: false),
            'reason': AgentActionTriggerConstants.remoteTriggerAmbiguousReason,
            'user_message': 'Esta acao possui mais de um gatilho remoto ativo. Informe trigger_id na chamada do Hub.',
          },
        ),
      );
    }

    return Success(triggers.single.id);
  }

  Future<Result<String>> _validateExplicitRemoteTrigger({
    required String actionId,
    required String triggerId,
  }) async {
    final triggerResult = await _repository.getTrigger(triggerId);
    if (triggerResult.isError()) {
      return Failure(triggerResult.exceptionOrNull()!);
    }

    final trigger = triggerResult.getOrThrow();
    if (trigger.actionId.trim() != actionId) {
      return Failure(
        ActionValidationFailure.withContext(
          message: 'Remote trigger does not belong to the requested action.',
          code: AgentActionFailureCode.remoteTriggerInvalid,
          context: {
            'action_id': actionId,
            'trigger_id': trigger.id,
            'trigger_action_id': trigger.actionId,
            'reason': AgentActionTriggerConstants.remoteTriggerActionMismatchReason,
            'user_message':
                'O gatilho remoto informado nao pertence a esta acao. Ele pertence a acao ${trigger.actionId}.',
          },
        ),
      );
    }
    if (trigger.type != AgentActionTriggerType.remote) {
      return Failure(
        ActionValidationFailure.withContext(
          message: 'Trigger is not a remote logical trigger.',
          code: AgentActionFailureCode.remoteTriggerInvalid,
          context: {
            'action_id': actionId,
            'trigger_id': trigger.id,
            'trigger_type': trigger.type.name,
            'reason': AgentActionTriggerConstants.remoteTriggerTypeMismatchReason,
            'user_message': 'Somente gatilhos do tipo remoto podem ser usados pelo Hub.',
          },
        ),
      );
    }
    if (!trigger.isEnabled) {
      return Failure(
        ActionValidationFailure.withContext(
          message: 'Remote trigger is disabled.',
          code: AgentActionFailureCode.remoteTriggerInvalid,
          context: {
            'action_id': actionId,
            'trigger_id': trigger.id,
            'reason': AgentActionTriggerConstants.triggerDisabledReason,
            'user_message': 'O gatilho remoto esta desativado.',
          },
        ),
      );
    }

    return Success(trigger.id);
  }

  Future<ActionNotFoundFailure> _missingActionFailure({
    required String actionId,
    required String? triggerId,
  }) async {
    final trimmedTriggerId = triggerId?.trim();
    String? owningActionId;
    if (trimmedTriggerId != null && trimmedTriggerId.isNotEmpty) {
      final triggerResult = await _repository.getTrigger(trimmedTriggerId);
      if (triggerResult.isSuccess()) {
        final owner = triggerResult.getOrThrow().actionId.trim();
        if (owner.isNotEmpty && owner != actionId) {
          owningActionId = owner;
        }
      }
    }

    final userMessage = owningActionId == null
        ? 'A acao informada nao foi encontrada.'
        : 'A acao informada nao foi encontrada. O gatilho informado pertence a acao $owningActionId.';
    return ActionNotFoundFailure.withContext(
      message: 'Remote agent action was not found.',
      context: {
        'action_id': actionId,
        'reason': AgentActionRpcConstants.agentActionExecutionNotFoundContextReason,
        'user_message': userMessage,
        if (trimmedTriggerId != null && trimmedTriggerId.isNotEmpty) 'trigger_id': trimmedTriggerId,
        'trigger_action_id': ?owningActionId,
      },
    );
  }
}
