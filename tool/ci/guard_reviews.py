"""Narrow exceptions to the default guard veto, for bidirectional tests only."""

from dataclasses import dataclass
from hashlib import sha256


@dataclass(frozen=True)
class Review:
    source_digest: str
    suite: str
    suite_digest: str
    sites: dict[tuple[int, int, str], tuple[str, str]]


# Review the entire continuation and the local test doubles before changing
# an entry. Fingerprints use UTF-8 text with normalized line endings.
REVIEWS = {
    # Nullable hash is only interpolated and compared.
    "lib/application/actions/agent_action_execution_gate_chain.dart": Review(
        "45c628d50f7fd7005482f8b57cb71fe751fb5ba4f1d1c3f94bf65f0153068cc1",
        "test/application/use_cases/agent_action_execution_use_cases_test.dart",
        "0470257737368bf542cf161c348c07111240666724536a58f9cefd976744ef59",
        {
            (106, 9, "T"): (
                "expected != null",
                "agent action execution use cases should run local action and persist terminal execution",
            ),
        },
    ),
    # The replay lookup accepts an absent expected hash.
    "lib/application/actions/agent_action_execution_orchestrator.dart": Review(
        "8e7a2d953900b1c7b95054c3d33280f00caa2e9e58e04f22f5f756c2f8a30dbe",
        "test/application/use_cases/agent_action_execution_use_cases_test.dart",
        "0470257737368bf542cf161c348c07111240666724536a58f9cefd976744ef59",
        {
            (213, 19, "F"): (
                "request.expectedDefinitionHash == null",
                "agent action execution use cases identifies in-flight replay and recovers the queued ID for guarded requests (guarded=false)",
            ),
        },
    ),
    # The cache callback is a spy and accepts a missing store.
    "lib/application/rpc/agent_action_rpc_execution_operations.dart": Review(
        "3699ac3bb84eef6d185a5710eece464db98cad1f4b8878b0d5066499a414b08b",
        "test/application/rpc/agent_action_rpc_execution_operations_test.dart",
        "483a3d20ae28269d0c549450a9d6c6a288813a7137df37f002b9156143d66127",
        {
            (131, 15, "T"): (
                "_infrastructure.idempotencyStore != null",
                "AgentActionRpcExecutionOperations handleAgentActionRun returns sanitized execution without an optional cache store",
            ),
        },
    ),
    # The version is compared by equality, including double 1.0.
    "lib/application/rpc/handlers/rpc_method_handlers.dart": Review(
        "8757053bfb34e09794effe593caeb2111b98792d52a2c5e1f32a5adfe7cd248b",
        "test/application/rpc/rpc_method_dispatcher_agent_action_test.dart",
        "6dfc44bf3cbbed94bdf06bd10629c4fb02e76b33f0187bbc33573a4672d09323",
        {
            (184, 7, "T"): (
                "guard is int",
                "RpcMethodDispatcher agent.action.* guarded runs require exact version one and a single request before trigger resolution",
            ),
        },
    ),
    # The selected handler is checked for null before invocation.
    "lib/application/rpc/rpc_method_dispatcher.dart": Review(
        "2370521ed137c03e2b67a5c905af14af8fd19da619774684fc2abebde3fea2d9",
        "test/application/rpc/rpc_method_dispatcher_agent_action_test.dart",
        "6dfc44bf3cbbed94bdf06bd10629c4fb02e76b33f0187bbc33573a4672d09323",
        {
            (213, 60, "T"): (
                "_actionIoRunHandler != null",
                "RpcMethodDispatcher agent.action.* a dispatcher without an interactive runner refuses I/O instead of starting a legacy run",
            ),
        },
    ),
    # Set membership accepts null. Marker and source are only validated.
    "lib/application/rpc/sql_operation_params_reader.dart": Review(
        "d9fb01f949550664ba9f4b0167d9620218f48523714fe694c2d630c59a0e269e",
        "test/application/rpc/sql_operation_contract_test.dart",
        "37c0d3a36b6791593cf98912510735f524e85fc35c548d3e730727cc2fc97b12",
        {
            (47, 9, "T"): (
                "protectedMethod != null",
                "locally calculated content hash ignores credential aliases and key order only",
            ),
            (49, 13, "F"): (
                "p['protectedOperation'] is! int",
                "protected admission validates route, marker type, version and source independently",
            ),
            (51, 13, "F"): (
                "ref.expectedSource == null",
                "protected admission validates route, marker type, version and source independently",
            ),
        },
    ),
    # Numeric equality, with a local fake executor and no database.
    "lib/application/rpc/sql_operation_rpc_handler.dart": Review(
        "331fcbd1a27e2a17cd56fbfc2016b8af41f587e8a9bab70799093541517f5de4",
        "test/application/services/sql_operation_executor_test.dart",
        "5b39055ea41fd67d3afea82a4606da584b941d32ed47d38578360ebe41ec3aac",
        {
            (35, 15, "F"): (
                "context.negotiatedExtensions['sourceIdentity'] is! int",
                "sql.bulkInsert enforces negotiated limits and identity before opening a transaction",
            ),
        },
    ),
    # The optional action ID is used only in an equality check.
    "lib/application/use_cases/dispatch_agent_action_trigger.dart": Review(
        "5fe47164e298b98973da7f78b84ab5515e81a28d704b08fd6ac071047daac3a3",
        "test/application/use_cases/agent_action_trigger_use_cases_test.dart",
        "4a00d5f9cbb8e32ffc2c7aed85c0591253b52c6698c9b87245c67b58a179a5ac",
        {
            (50, 9, "T"): (
                "expectedActionId != null",
                "agent action trigger use cases should dispatch remote trigger through the same local action runner flow",
            ),
        },
    ),
    # The enclosing Map test remains intact. Only numeric equality follows.
    "lib/domain/protocol/sql_operation_capability.dart": Review(
        "9932f197a506a338ed8d7cd4eb5f2eca11425044490053aced43eaac8292151f",
        "test/infrastructure/external_services/transport/sql_operation_capability_test.dart",
        "2891fea71cd0a41a2ebb63e18b131bbe4b229d067968f911b4e2b6f80eb56070",
        {
            (31, 21, "T"): (
                "raw['protectedBatch'] is int",
                "protectedBatch needs exact v1 support on both ends",
            ),
        },
    ),
    # Optional filters only. The required consumed key stays guarded.
    "lib/infrastructure/repositories/agent_action_repository.dart": Review(
        "410d96405e9dd364e4cb1c54aabdfd948906946c88f206c1cc518989cf9df39c",
        "test/infrastructure/repositories/agent_action_repository_test.dart",
        "ef50b7b722876d540c0f3c52b5d7b1add56dae13d392cf66208ca16adcf6151b",
        {
            (592, 13, "T"): (
                "actionId != null",
                "AgentActionRepository consumes the guarded key with queue admission and keeps it after history cleanup",
            ),
            (594, 13, "F"): (
                "statuses == null",
                "AgentActionRepository consumes the guarded key with queue admission and keeps it after history cleanup",
            ),
            (595, 13, "F"): (
                "requestedAfter == null",
                "AgentActionRepository consumes the guarded key with queue admission and keeps it after history cleanup",
            ),
            (596, 13, "F"): (
                "after == null",
                "AgentActionRepository consumes the guarded key with queue admission and keeps it after history cleanup",
            ),
        },
    ),
    # Validation only. The List guard before the steps cast stays in place.
    "lib/infrastructure/validation/rpc_request_schema_validator.dart": Review(
        "df55da3ff93d7edff0684ee45efbd522b942fe5c8097191cff4f3adc27a59f8d",
        "test/infrastructure/validation/sql_operation_schema_test.dart",
        "c2dc2476914b43cbed79e09277e1cee370e04c0a4d2996d53e9f0a35384c7380",
        {
            (64, 11, "F"): (
                "data['id'] == null",
                "protected wire plans require marker and source; legacy shapes stay separate",
            ),
            (65, 11, "F"): (
                "params['protectedOperation'] is! int",
                "protected wire plans require marker and source; legacy shapes stay separate",
            ),
            (67, 11, "F"): (
                "params['expectedSource'] is! Map",
                "protected wire plans require marker and source; legacy shapes stay separate",
            ),
        },
    ),
}


def reviewed_case(path, source, tests, leaf, force) -> tuple[str, str] | None:
    """Require the reviewed files, direction and exact Dart UTF-16 operand span."""
    review = REVIEWS.get(path)
    if not review or review.suite not in tests:
        return None
    line, column, start, end = leaf
    expected = review.sites.get((line, column, force))
    if not expected:
        return None
    operand, name = expected
    if not name.strip() or "[fault injection]" in name or not operand.strip():
        return None
    if sha256(source.encode()).hexdigest() != review.source_digest:
        return None
    if sha256(tests[review.suite].encode()).hexdigest() != review.suite_digest:
        return None
    if source.encode("utf-16-le")[2 * start:2 * end] != operand.encode("utf-16-le"):
        return None
    return review.suite, name
