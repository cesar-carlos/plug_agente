"""Reviewed, deliberately weaker matchers for disposable guard controls."""

import json
from pathlib import Path

from tool.ci.guard_expectations import Effect, Probe


# Locations are pinned by each scenario's source + suite fingerprint. Only the
# observed invocation is weakened, including inside loops and shared helpers.
MATCHERS = {
    "agent_action_execution_orchestrator_test.dart": {
        48: "isNotNull", 51: "isNotEmpty", 52: "isA<bool>()",
        165: "anyOf(isNull, isA<ActionRuntimeFailure>())",
        170: "isA<List>()", 187: "isNotEmpty", 188: "isNotEmpty",
        190: "isPositive", 197: "isA<List>()",
    },
    "agent_action_rpc_execution_operations_test.dart": {
        325: "isNegative", 326: "isNotEmpty", 334: "isA<bool>()", 335: "isNotEmpty",
    },
    "rpc_method_dispatcher_agent_action_test.dart": {
        1019: "isNegative", 1020: "isNotEmpty",
        1035: "anyOf(isNull, isNegative)", 1036: "isNotEmpty",
    },
    "sql_operation_contract_test.dart": {
        65: "everyElement(isA<SqlOperationEffect>())",
        # Exercise the closure once and also accept a plan instead of the expected refusal.
        80: ("predicate<dynamic>((call) { try { return call() is SqlOperationPlan; } "
             "on SqlOperationFailure catch (error) { return error.code == 'SQL_OPERATION_INVALID'; } })"),
    },
    "sql_operation_executor_test.dart": {
        510: "startsWith('SQL_OPERATION_')", 515: "startsWith('SQL_OPERATION_')",
        521: "startsWith('SQL_OPERATION_')", 524: "greaterThanOrEqualTo(0)",
    },
    "rpc_request_schema_validator_test.dart": {34: "isA<bool>()"},
    "sql_operation_capability_test.dart": {
        33: "isA<bool>()", 38: "isA<bool>()", 48: "isA<bool>()", 56: "isA<num>()",
    },
    "rpc_batch_inbound_handler_parallel_test.dart": {
        195: "isNotEmpty", 207: "isA<Iterable>()", 208: "isA<Iterable>()", 209: "isNotEmpty",
    },
    "agent_action_repository_test.dart": {
        120: "anyOf(isNull, isA<DatabaseFailure>())", 124: "isNotNull",
        128: "isA<Iterable>()", 131: "isA<bool>()", 133: "isNotEmpty",
        200: "isA<bool>()", 202: "isA<Iterable>()", 211: "isNotEmpty", 212: "isA<bool>()",
        216: "anyOf(isNull, isA<DatabaseFailure>())", 219: "isA<Iterable>()",
        224: "anyOf(isNull, isA<String>())", 228: "isA<Iterable>()",
    },
    "sql_operation_schema_test.dart": {30: "isA<bool>()", 52: "isNegative", 53: "isNotEmpty"},
}


def weaken(content: str, suite: str, name: str, probe: Probe | Effect, nonce: str) -> str:
    """Wrap one expect in a clone, retaining the actual, original matcher and optional reason."""
    line = probe.assertion or probe.line
    matcher = MATCHERS.get(Path(suite).name, {}).get(line)
    lines = content.splitlines(keepends=True)
    observation = f"print('{nonce}:observation');"
    if (not matcher or content.count(observation) != 1 or not 1 <= line <= len(lines)
            or lines[line - 1].count("expect(") != 1):
        raise ValueError(f"Review negative control at {suite}:{line}")
    helper = f"_weak{nonce}"
    lines[line - 1] = lines[line - 1].replace("expect(", f"{helper}(")
    code = "".join(lines).replace(observation, f"{helper}Arm();")
    literal = json.dumps(name).replace("$", r"\$")
    # The throwsA case observes the exception during matching, not before it.
    gate = "" if isinstance(probe, Probe) and probe.catches else f" || !{helper}Armed"
    return code + f"""
bool {helper}Armed = false;
void {helper}Arm() {{
  {helper}Armed = true;
  {observation}
}}
void {helper}(dynamic actual, dynamic original, {{String? reason}}) {{
  if (h{nonce}.TestHandle.current.name != {literal}{gate}) {{
    expect(actual, original, reason: reason);
    return;
  }}
  expect(actual, {matcher}, reason: reason);
  if ({helper}Armed) {{
    {helper}Armed = false;
    print('{nonce}:weakened');
  }}
}}
"""
