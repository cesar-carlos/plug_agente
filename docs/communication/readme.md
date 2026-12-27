# Communication

[Documentation](../readme.md) · [OpenRPC](openrpc.json) · [JSON schemas](schemas/) · [Contract tests](#contract-validation)

Find implementation and tests by [agent identity](../implemente/index/identity.md),
[transport](../implemente/index/transport.md), [SQL](../implemente/index/sql.md)
or [actions](../implemente/index/actions.md).

## Connect the desktop agent

1. Verify the [hub base URL and HTTP login](socket_communication_standard.md#hub-url-and-authentication).
   Check for both tokens in the response without logging their values.
2. Confirm a WebSocket upgrade and an authenticated `/agents` connection.
   The agent sends `agent:register` on connect and negotiates the protocol
   from `agent:capabilities`. It sends `agent:ready` only when both peers
   advertise `extensions.protocolReadyAck=true`. In explicit mode the hub
   still waits for this event even if heartbeats succeed.
   See the [event map](socket_communication_standard.md#mapa-rapido-de-eventos)
   and [registration errors](socket_communication_standard.md#reasons-de-agentregister_error-wire-do-hub).
3. If registration succeeds but the session drops, check [heartbeat acknowledgments](socket_communication_standard.md#heartbeat-de-sessao)
   for matching trace IDs. Use the [hub integration scenarios](../testing/e2e_hub.md)
   to verify an actual deployment.

For a replacement installation, follow the [operator procedure](../install/installation_guide.md#recover-the-original-agent-id).
The [recovery contract](socket_communication_standard.md#agent-installation-recovery)
explains owner authentication, installation credentials and provisional cleanup.

## Integrate a client

1. Read the [Socket.IO standard](socket_communication_standard.md#navegacao)
   for registration, capability negotiation, readiness and error handling.
2. Follow the [binary client guide](socketio_client_binary_transport.md)
   for `PayloadFrame`, signing, compression, streaming and delivery.
3. Check the [method catalog](openrpc.json) and [schemas](schemas/).
   `rpc.discover` lists implemented methods. The current session still needs
   their negotiated extensions, feature flags and permissions.

| Task | Reference |
| --- | --- |
| Trace a relay request or distinguish relay batches from JSON-RPC arrays | [Relay correlation and batch delivery](socket_communication_standard.md#relay-correlation-and-batch-delivery) |
| Investigate a missing audit record after a relay response | [Hub audit diagnostics](../testing/e2e_hub.md#diagnosing-hub-audit-warnings) |
| Check whether the hub resumed audit delivery after an outage | [Recovery checks](../testing/e2e_hub.md#verify-automatic-recovery) |
| Verify the database and its structure | [Source discovery](source_discovery.md) and [structural inspection](source_discovery.md#structural-inspection-sourceschema-v1) |
| Execute or reconcile a durable transaction | [SQL operations](sql_operations.md) and [unknown outcomes](sql_operations.md#outcomes-and-cancellation) |
| Validate, start, inspect or cancel an approved action | [Remote actions](socket_agent_actions.md) |
| Read output or send input to a process | [Remote action I/O](action_io.md) and [manual verification](../testes_acao_remota/LEIA-ME.md) |
| Review delivered and outstanding changes | [Protocol roadmap](socket_communication_roadmap.md) and [backlog](socket_communication_backlog.md) |

<a id="validacao"></a>

## Contract validation

[Guarded query tests](../../test/infrastructure/validation/guarded_query_contract_test.dart)
check schema registration, exact version negotiation and closed metadata.
See [supported dialects](socket_communication_standard.md#guarded-select-v1).

After [native preparation](../testing/e2e_setup.md#executar), run the
[OpenRPC and wire fixture tests](../../test/docs/) from the repository root.
The [RPC samples](../../test/fixtures/rpc/) cover envelopes, parameters,
results and errors. The columnar fixture also checks typed rows against the
shared JSON representation.

Preserve SQL null cells and array positions in `rows`, including nested
`sql.executeBatch` items and multi-result responses. Check both outgoing
validation and cached replies. Optional envelope fields can still be omitted.

```powershell
flutter test --no-pub test/docs
```

### Focused agent checks

For legacy `sql.execute`, `sql.executeBatch` and `sql.bulkInsert`, check both
the published parameter schemas and request validation. The hub applies
additional admission limits. The agent still enforces [negotiated page and
batch limits](socket_communication_standard.md#limites-negociados-por-transporte)
on each connection. Keep [protected plans](sql_operations.md#protected-batch-v1)
separate from legacy commands and row arrays.

For [`sql.cancel`](socket_communication_standard.md#metodo-sqlcancel-via-feature-flag),
check both the framed request and the execution owner. A non-empty
`client_token`, `clientToken` or `auth` must reach the handler unchanged.
Older agents may reject those fields with `-32602`. Never retry without
the credential. With authorization enabled, a missing or mismatched
credential must prevent the abort.

```powershell
flutter test --no-pub test/infrastructure/validation/legacy_sql_contract_test.dart
flutter test --no-pub test/infrastructure/external_services/transport/rpc_inbound_handler_test.dart test/application/rpc/sql_cancel_handler_test.dart
flutter test test/application/rpc/sql_operation_contract_test.dart test/application/rpc/source_discovery_test.dart test/infrastructure/validation/sql_operation_schema_test.dart test/infrastructure/external_services/transport/sql_operation_capability_test.dart
flutter test test/infrastructure/external_services/transport/rpc_response_preparer_test.dart test/infrastructure/external_services/transport/rpc_response_delivery_coordinator_test.dart
flutter test test/infrastructure/external_services/odbc_source_schema_test.dart
flutter test test/application/services/agent_get_health_result_schema_test.dart
```

Source metadata tests use doubles. Follow the [engine matrix](sql_operations.md#mandatory-real-engine-matrix)
for real-driver acceptance. Lifecycle checks use controlled clocks and send
gates for workers, emitter expiry and identity, queue admission, heartbeat
preparation and ordered control decoding. Aggregate diagnostics must drain to zero.

### Cross-repository checks

The inbound fixture test covers plain, GZIP and HMAC payloads. Point
`PLUG_SERVER_FIXTURE_DIR` at the hub fixtures or use the sibling `plug_server`
checkout. Mandatory runs set `REQUIRE_PLUG_SERVER_CONTRACT=true` so a missing
catalog fails. [CI](../../.github/workflows/flutter_ci.yml) records both revisions.

```powershell
flutter test test/infrastructure/external_services/transport/hub_inbound_catalog_codec_test.dart
```

In the hub, `tests/contract/agent_communication_docs.contract.test.ts` compares all
published OpenRPC methods with the standard's implemented scope.
`remote_action_io_documentation.contract.test.ts` validates capability examples
and request/response pairs against runtime validators. Run these tests with both
repositories available; skipping because the agent is absent is not acceptance.

### Codec benchmarks

Set `AGENT_TRANSPORT_BENCH_OUTPUT` separately for the baseline and candidate.
Compare the same nine profiles with matching scenarios and configuration.

```powershell
flutter test test/infrastructure/codecs/transport_repeated_benchmark_test.dart
python tool/benchmarks/compare_transport_repetitions.py --base BASE.json --candidate CANDIDATE.json --output COMPARISON.json
```

The comparison allows a 5% p95 increase and requires at least 85% of baseline
throughput. Measure hub transport, real ODBC and Dart heap separately. RSS
alone cannot establish the heap result.

<a id="convencao-de-manutencao"></a>

## Maintenance

Keep implemented behavior in the standard and published wire definitions
in OpenRPC and the schemas. Keep proposals in the backlog. Once delivered,
move the history to the roadmap and link detailed guides from the standard.

## Documentation update — 2026-10-30

The main catalog includes faithful I/O, and the actions guide distinguishes its
guarantees from the legacy flow. Retry guidance requires proof of no dispatch or
reconciliation, not just a transient classification. The backlog separates process
I/O acceptance from pending SQL and shared transport acceptance.

## Review baseline

The [standard](socket_communication_standard.md) was reviewed on 2026-10-24
against local handlers, negotiation, OpenRPC and schemas. Version remains 2.11.2.
Known implementation/schema discrepancies and acceptance limits are in the
[backlog](socket_communication_backlog.md#contract-review-findings-2026-10-24).

<a id="inspeção-estrutural-sourceschema-v1"></a>

Structural inspection and its historical fixtures now live in
[source discovery](source_discovery.md#structural-inspection-sourceschema-v1).
