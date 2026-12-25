"""Reviewed observations for passive guard checks. Never refresh signatures automatically."""

from dataclasses import dataclass


@dataclass(frozen=True)
class Probe:
    line: int
    actual: str
    valid: str  # predicate on the real value v and, where needed, the loop input
    wrong: str
    occurrence: int = 1
    assertion: int | None = None
    catches: bool = False
    later_calls: int = 0  # completed calls after the reviewed one, before a grouped assertion
    secondary: str | None = None  # shared local value checked again against a separate observation


@dataclass(frozen=True)
class Effect:
    """Alter a local test double after a complete statement, before a later assertion."""
    line: int
    valid: str
    action: str
    changed: str
    assertion: int
    occurrence: int = 1
    remaining: int = 0  # further decisions between injection and the expected failure
    later_calls: int = 0  # decisions between target and injection
    secondary: str | None = None
    counter: str | None = None  # only reviewed zero-based increments can accumulate


@dataclass(frozen=True)
class Challenge:
    label: str
    vector: str
    probe: Probe | Effect


@dataclass(frozen=True)
class Scenario:
    source: str
    suite: str
    fingerprint: str
    name: str
    # Both paths, their primary observations and independent extra challenges.
    checks: dict[tuple[int, int], tuple[str, str, Probe, Probe, *tuple[Challenge, ...]]]


LIMIT = "v == 'SQL_OPERATION_NEGOTIATED_LIMIT'"
INSERT_EFFECTS = "inserts.steps.map((step) => step.effect)"
VALID_INSERTS = "v.length == 2 && v.every((e) => e == SqlOperationEffect.insert)"


def mismatch(call):
    return Probe(49, "failure.context['reason']", "v == 'ACTION_DEFINITION_MISMATCH'", "'OTHER'",
                 occurrence=call, assertion=51, secondary="203:11")


def retryable(call):
    return Probe(50, "failure.context['retryable']", "v == false", "true",
                 occurrence=call, assertion=52, secondary="203:11")


def premature_open(vector, call, condition):
    # Calls 1-2 fail capability negotiation. Calls 3-8 reach the reviewed decision.
    return Challenge("premature-open", vector, Effect(
        501, f"transactions.opened == 0 && {condition}", "transactions.opened++",
        "transactions.opened == 1", 524, occurrence=call, remaining=8 - call, secondary="528:7",
        counter="transactions.opened",
    ))


def invalid_field(number):
    return Probe(520, "failureCode(malformed)", "v == 'SQL_OPERATION_INVALID'", "'SQL_OPERATION_NEGOTIATED_LIMIT'",
                 occurrence=number, assertion=521, secondary="530:7")


def excess(number):
    return Probe(514, "failureCode(excess)", LIMIT, "'SQL_OPERATION_INVALID'",
                 occurrence=number, assertion=515, secondary="530:7")


SCENARIOS = (
    Scenario(
        "lib/application/actions/agent_action_execution_orchestrator.dart",
        "test/application/actions/agent_action_execution_orchestrator_test.dart",
        "3718b779f3eabf20cd07c6d19a392f3e5752ef52d11ea6ec57689108e636b41d",
        "AgentActionExecutionOrchestrator guarded admission a failed lookup releases the key without allowing a recovered local receipt to authorize remote replay",
        {
            (121, 13): (
                "F--", "TTF",
                Probe(186, "duplicate.getOrThrow().id", "v == 'local'", "'other'", later_calls=1,
                      assertion=188, secondary="200:11"),
                mismatch(1),
                Challenge("duplicate-lookup", "F--", Effect(
                    188, "store.lookups == 2", "store.lookups++", "store.lookups == 3", 190,
                    later_calls=1, secondary="198:11")),
                Challenge("retryable-replay", "TTF", retryable(1)),
            ),
            (121, 33): (
                "TF-", "TTF",
                Probe(164, "result.exceptionOrNull()", "identical(v, store.failure)", "null", occurrence=2,
                      assertion=165, secondary="204:11"),
                mismatch(1),
                Challenge("saved-after-failure", "TF-", Effect(
                    169, "store.savedExecutions.isEmpty", "store.savedExecutions.add(localReceipt())",
                    "store.savedExecutions.single.id == 'local'", 170, secondary="202:11")),
                # Change only the failure class, keeping both subsequent context checks valid.
                Challenge("wrong-failure-type", "TTF", Probe(
                    47, "error! as ActionFailure", "v is ActionValidationFailure",
                    "ActionRuntimeFailure.withContext(message: 'test', context: const "
                    "{'reason': 'ACTION_DEFINITION_MISMATCH', 'retryable': false})",
                    assertion=48, secondary="203:11")),
            ),
            (305, 9): (
                "F-", "TT",
                Probe(185, "first.getOrThrow().id", "v == 'local'", "'other'", assertion=187, secondary="200:11"),
                mismatch(2),
                Challenge("retryable-receipt", "TT", retryable(2)),
                Challenge("saved-after-refusal", "TT", Effect(
                    196, "store.savedExecutions.length == writesAfterFailure.length && "
                    "(writesAfterFailure.isEmpty || (writesAfterFailure.length == 1 && "
                    "identical(store.savedExecutions.first, writesAfterFailure.first)))",
                    "await store.saveExecution(localReceipt().copyWith(status: AgentActionExecutionStatus.queued))",
                    "store.savedExecutions.length == writesAfterFailure.length + 1 && "
                    "store.savedExecutions.last.status == AgentActionExecutionStatus.queued && "
                    "identical(store.executions['local'], store.savedExecutions.last)", 197,
                    secondary="201:11")),
            ),
        },
    ),
    Scenario(
        "lib/application/rpc/agent_action_rpc_execution_operations.dart",
        "test/application/rpc/agent_action_rpc_execution_operations_test.dart",
        "57b720aa13b9af5f1051abbdc09903e35b5f2d94914ec0b50bf187c31caca815",
        "AgentActionRpcExecutionOperations run rejects invalid guards and missing Client authority before accepting an authorized retry",
        {
            (50, 9): (
                "T-", "FF",
                Probe(324, "(response.error!.data as Map<String, dynamic>)['detail']",
                      "v == 'Guarded action requires Client authorization.'", "'Invalid action definition guard'",
                      occurrence=3, assertion=326, secondary="336:7"),
                Probe(333, "(authorized.result as Map)['execution_id']", "v == 'queued'", "'other'",
                      assertion=335, secondary="338:7"),
                Challenge("authority-code", "T-", Probe(
                    323, "response.error?.code", "v == RpcErrorCode.invalidParams && credential != null",
                    "RpcErrorCode.invalidRequest", occurrence=3, assertion=325, secondary="336:7")),
                Challenge("retry-refused", "FF", Probe(
                    332, "authorized.isSuccess", "v", "false", assertion=334, secondary="337:7")),
            ),
        },
    ),
    Scenario(
        "lib/application/rpc/handlers/rpc_method_handlers.dart",
        "test/application/rpc/rpc_method_dispatcher_agent_action_test.dart",
        "8616feff8bd53776ab7be395ef60cb7385a241726f10ad022a2ff411ca66a6cc",
        "RpcMethodDispatcher agent.action.* run distinguishes malformed parameters from an unsupported definition guard before dispatch",
        {
            (182, 7): (
                "T-", "FT",
                Probe(1018, "(response.error!.data as Map)['detail']", "v == 'params must be an object'", "'invalid'",
                      assertion=1020, secondary="1042:7"),
                Probe(1034, "(guarded.error!.data as Map)['reason']", "v == 'CAPABILITY_UNAVAILABLE'", "'invalid'",
                      assertion=1036, secondary="1043:7"),
                Challenge("malformed-list", "T-", Probe(
                    1017, "response.error?.code", "v == RpcErrorCode.invalidParams && params is List",
                    "RpcErrorCode.invalidRequest", occurrence=2, assertion=1019, secondary="1042:7")),
                Challenge("missing-error", "FT", Probe(
                    1033, "guarded.error?.code", "v == RpcErrorCode.invalidParams", "null",
                    assertion=1035, secondary="1043:7")),
            ),
        },
    ),
    Scenario(
        "lib/application/rpc/sql_operation_params_reader.dart",
        "test/application/rpc/sql_operation_contract_test.dart",
        "d41b90640d9c4b78282921fe4827d54e208605898e624c127138fab18c03e96d",
        "protected admission validates route, marker type, version and source independently",
        {
            (68, 11): (
                "T--", "FTF",
                Probe(80, "reader.plan(raw, protectedMethod: batch)", "v.code == 'SQL_OPERATION_INVALID'",
                      "accepted", catches=True, secondary="85:5"),
                Probe(64, INSERT_EFFECTS, VALID_INSERTS, "[SqlOperationEffect.insert, SqlOperationEffect.select]",
                      assertion=65, secondary="83:5"),
                Challenge("empty-plan", "FTF", Probe(
                    64, INSERT_EFFECTS, VALID_INSERTS, "<SqlOperationEffect>[]", assertion=65, secondary="83:5")),
                Challenge("lost-step", "FTF", Probe(
                    64, INSERT_EFFECTS, VALID_INSERTS, "[SqlOperationEffect.insert]", assertion=65, secondary="83:5")),
            ),
        },
    ),
    Scenario(
        "lib/application/rpc/sql_operation_rpc_handler.dart",
        "test/application/services/sql_operation_executor_test.dart",
        "112edd2573a7c9d5e2958a78a95989ce35b9eea862a14ccd2bd21474239ff857",
        "sql.bulkInsert enforces negotiated limits and identity before opening a transaction",
        {
            (61, 13): (
                "F---TFTF", "TFTT----",
                invalid_field(1),
                Probe(509, "failureCode(batch)", LIMIT, "'SQL_OPERATION_INVALID'", assertion=510, secondary="530:7"),
                premature_open("F---TFTF", 6, "params['steps'] == 'invalid'"),
                premature_open("TFTT----", 3, "batchSize == 1"),
            ),
            (64, 13): (
                "TFTFF-TF", "TFTFTT--",
                invalid_field(2),
                excess(1),
                premature_open("TFTFF-TF", 7, "params['maxAffectedRows'] == 'invalid'"),
                premature_open("TFTFTT--", 4, "params['maxAffectedRows'] == SqlOperationCapability.limits['maxAffectedRows']! + 1"),
            ),
            (66, 13): (
                "TFTFTFF-", "TFTFTFTT",
                invalid_field(3),
                excess(2),
                premature_open("TFTFTFF-", 8, "params['timeoutMs'] == 'invalid'"),
                premature_open("TFTFTFTT", 5, "params['timeoutMs'] == SqlOperationCapability.limits['timeoutMs']! + 1"),
            ),
        },
    ),
    Scenario(
        "lib/core/constants/agent_action_rpc_constants.dart",
        "test/infrastructure/validation/rpc_request_schema_validator_test.dart",
        "835dd1ef809532b6b7719e6f201df3147ff95e65911b61fa992ee460c78b9811",
        "RpcRequestSchemaValidator validateSingle requires an exact definition digest and excludes interactive I/O from guarded actions",
        {
            (11, 12): (
                "F---", "TTTF",
                Probe(33, "result.isSuccess()", "!v && digest == null && !io", "true", occurrence=11,
                      assertion=34, secondary="39:9"),
                Probe(33, "result.isSuccess()", "v && !io", "false", assertion=34, secondary="39:9"),
                Challenge("validation-bypass", "F---", Probe(
                    33, "result.isSuccess()", "!v && method == 'agent.action.validateRun' && digest == null && !io",
                    "true", occurrence=23, assertion=34, secondary="39:9")),
            ),
        },
    ),
    Scenario(
        "lib/domain/protocol/sql_operation_capability.dart",
        "test/infrastructure/external_services/transport/sql_operation_capability_test.dart",
        "ebb07e69bb56d3a6de7cd67cbcddc1124f3e13f318e95f1c32d8e9d87c0e705f",
        "protectedBatch needs exact v1 support on both ends",
        {
            (31, 7): (
                "F--", "TTT",
                Probe(47, "SqlOperationCapability.supportsProtectedBatch(null)", "!v", "true",
                      assertion=48, secondary="61:5"),
                Probe(55, "SqlOperationCapability.negotiate(local, local)!['protectedBatch']", "v is int && v == 1", "2",
                      assertion=56, secondary="62:5"),
                Challenge("wrong-wire-type", "TTT", Probe(
                    55, "SqlOperationCapability.negotiate(local, local)!['protectedBatch']", "v is int && v == 1", "1.0",
                    assertion=56, secondary="62:5")),
            ),
        },
    ),
    Scenario(
        "lib/domain/protocol/sql_operation_capability.dart",
        "test/infrastructure/external_services/transport/sql_operation_capability_test.dart",
        "ebb07e69bb56d3a6de7cd67cbcddc1124f3e13f318e95f1c32d8e9d87c0e705f",
        "each protected field prevents fallback, even when its value is invalid",
        {
            (37, 7): (
                "FTF-", "FTTT",
                Probe(37, "SqlOperationCapability.isProtectedBatch(method, null)", "!v && method == 'sql.bulkInsert'",
                      "true", occurrence=2, assertion=38, secondary="42:5"),
                Probe(32, "SqlOperationCapability.isProtectedBatch(method, {field: null})",
                      "v && method == 'sql.bulkInsert' && field == 'protectedOperation'", "false",
                      occurrence=9, assertion=33, secondary="42:5"),
                Challenge("source-fallback", "FTTT", Probe(
                    32, "SqlOperationCapability.isProtectedBatch(method, {field: null})",
                    "v && method == 'sql.bulkInsert' && field == 'expectedSource'", "false",
                    occurrence=14, assertion=33, secondary="42:5")),
            ),
        },
    ),
    Scenario(
        "lib/infrastructure/external_services/transport/rpc_batch_inbound_handler.dart",
        "test/infrastructure/external_services/transport/rpc_batch_inbound_handler_parallel_test.dart",
        "37abdad8834e54fc1f0c856e13841d07662eed34d3076d021b488d7077cfda87",
        "batch precheck delegates missing parameters but rejects the whole batch for guarded validation",
        {
            (182, 19): (
                "FFTF-", "FFTTT",
                Effect(194, "dispatched.contains('missing')", "dispatched.remove('missing')",
                       "dispatched.length == 2 && !dispatched.contains('missing')", 195,
                       later_calls=2, secondary="213:5"),
                Effect(207, "dispatched.isEmpty", "dispatched.add('guarded')",
                       "dispatched.single == 'guarded'", 208, secondary="213:5"),
                Challenge("duplicate-dispatch", "FFTF-", Effect(
                    194, "dispatched.length == 3 && dispatched.where((id) => id == 'missing').length == 1",
                    "dispatched.add('missing')", "dispatched.length == 4 && dispatched.last == 'missing'",
                    195, later_calls=2, secondary="213:5")),
                Challenge("duplicate-response", "FFTTT", Effect(
                    208, "emittedResponses.length == 1", "emittedResponses.add(emittedResponses.first)",
                    "emittedResponses.length == 2", 209, secondary="211:5")),
                Challenge("missing-validation", "FFTTT", Effect(
                    206, "validationErrors.length == 1", "validationErrors.clear()", "validationErrors.isEmpty",
                    207, secondary="211:5")),
            ),
        },
    ),
    Scenario(
        "lib/infrastructure/repositories/agent_action_repository.dart",
        "test/infrastructure/repositories/agent_action_repository_test.dart",
        "7b99fa7bde75e00a451a5f821fbf526c9076dc21596723400828e4c1a6fa87a7",
        "AgentActionRepository invalid guarded admissions leave no execution or consumed key behind",
        {
            (410, 11): (
                "FFT-", "FFFF",
                Probe(119, "result.exceptionOrNull()", "v is DatabaseFailure && invalid.id == 'missing'", "null",
                      assertion=120, secondary="139:7"),
                Probe(130, "accepted.isSuccess()", "v", "false", assertion=131, secondary="136:7"),
                Challenge("wrong-cause", "FFT-", Probe(
                    123, "original.cause", "v is FormatException && invalid.id == 'missing' && "
                    "original.context['execution_id'] == invalid.id",
                    "StateError('storage')", assertion=124, secondary="143:9")),
                Challenge("residual-row", "FFT-", Probe(
                    127, "(await admissions.listExecutions()).getOrThrow()", "v.isEmpty",
                    "[admission('missing', key: null)]", later_calls=3, assertion=128, secondary="137:7")),
                Challenge("stale-id", "FFFF", Probe(
                    132, "accepted.getOrThrow().id", "v == 'accepted'", "'missing'", assertion=133, secondary="135:7")),
            ),
        },
    ),
    Scenario(
        "lib/infrastructure/repositories/agent_action_repository.dart",
        "test/infrastructure/repositories/agent_action_repository_test.dart",
        "7b99fa7bde75e00a451a5f821fbf526c9076dc21596723400828e4c1a6fa87a7",
        "AgentActionRepository consumes the guarded key with queue admission and keeps it after history cleanup",
        {
            (422, 9): (
                "TTF-", "TTTT",
                Probe(223, "independent.getOrThrow().idempotencyKey", "v == null", "'opaque-key'",
                      assertion=224, secondary="238:7"),
                Probe(215, "downgrade.exceptionOrNull()", "v is DatabaseFailure", "null",
                      assertion=216, secondary="245:7"),
                Challenge("downgrade-written", "TTTT", Probe(
                    218, "unfiltered.getOrThrow()", "v.isEmpty", "[queued('downgrade')]",
                    assertion=219, secondary="243:7")),
                Challenge("lost-keyless-row", "TTF-", Probe(
                    227, "(await reopened.listExecutions()).getOrThrow().map((row) => row.id)",
                    "v.length == 1 && v.first == 'keyless'", "<String>[]", later_calls=1,
                    assertion=228, secondary="239:7")),
            ),
            (593, 13): (
                "TTF----", "TTTTTTT",
                Probe(199, "page.isSuccess()", "v", "false", later_calls=5, assertion=200, secondary="242:7"),
                Probe(209, "missing.context['reason']", "v == 'ACTION_RECEIPT_UNAVAILABLE'", "'other'",
                      assertion=211, secondary="240:7"),
                Challenge("stale-page", "TTF----", Probe(
                    201, "page.getOrThrow()", "v.isEmpty", "[execution]", later_calls=5,
                    assertion=202, secondary="243:7")),
                Challenge("unsafe-retry", "TTTTTTT", Probe(
                    210, "missing.context['retryable']", "v == false", "true", assertion=212, secondary="241:7")),
            ),
        },
    ),
    Scenario(
        "lib/infrastructure/validation/rpc_request_schema_validator.dart",
        "test/infrastructure/validation/sql_operation_schema_test.dart",
        "669ff093990a9908e76eaa849d13bf26fc4fa1e021a76b47d733d7963a6a5b4e",
        "protected wire plans require marker and source; legacy shapes stay separate",
        {
            (68, 11): (
                "FFFFT-", "FFFFFF",
                Probe(50, "failure.context['rpc_error_code']",
                  "change['steps'] == 'invalid' && v == RpcErrorCode.invalidRequest",
                  "RpcErrorCode.invalidParams", occurrence=4, assertion=52, secondary="79:5"),
                Probe(29, "gate.validateSingle(request, limits: limits).isSuccess()", "v", "false",
                      assertion=30, secondary="78:5"),
                Challenge("wrong-message", "FFFFT-", Probe(
                    51, "failure.message", "change['steps'] == 'invalid' && v == 'Invalid protected SQL operation'",
                    "'Invalid request'", occurrence=4, assertion=53, secondary="79:5")),
                Challenge("batch-rejected", "FFFFFF", Probe(
                    29, "gate.validateSingle(request, limits: limits).isSuccess()", "v && method == 'sql.executeBatch'",
                    "false", occurrence=2, assertion=30, secondary="78:5")),
            ),
        },
    ),
)
