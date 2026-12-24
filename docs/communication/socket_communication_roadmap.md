# Socket Communication Roadmap (Delivered History)

## Objetivo

Este arquivo concentra o registro historico do que ja foi entregue no protocolo
Socket.IO / Plug JSON-RPC, alem dos criterios de rollout aplicaveis a novos
itens.

- Estado implementado atual:
  `docs/communication/socket_communication_standard.md`
- Itens pendentes (backlog ativo):
  `docs/communication/socket_communication_backlog.md`

## Itens concluidos

### Provisional cleanup after reconnect — 2026-12-16

[Hub revision 2ec5682a](https://github.com/cesar-carlos/plug_server/commit/2ec5682aa65ccde821df40ceacd883c9e238feb3)
was deployed on 2026-12-16. It distinguishes its own registration profile pull from a client
request and preserves verified provisional proof across refresh. The agent's
HTTP requests and Socket.IO frames are unchanged. See the
[recovery contract](socket_communication_standard.md#profile-synchronization-and-token-refresh)
and [PostgreSQL regression](../testing/e2e_hub.md#provisional-session-checks).
The [earlier manual test](../testing/e2e_hub.md#agent-installation-recovery)
used a different hub revision.

### Faithful action I/O v1 — development implementation, 2026-10-30

The additive `agentActions.io` v1 contract, dedicated method schemas/OpenRPC,
strict negotiation and method-specific validation are implemented. Both peers
execute identical request/result/error/capability fixtures. The saved-action
runtime connects durable admission, Windows pipes, bounded binary output and
REST/socket/relay clients; unknown effects are reconciled without replay.

Development implementation and planned acceptance are complete. The final
agent gate passes 1,373 contract and 264 UI tests; server lint/typecheck and
2,537 tests pass, with all 208 dedicated I/O tests executed without skips.
Native hub/desktop, visual and actual isolated-volume exhaustion evidence is
recorded in the [acceptance record](action_io.md).
The extension remains disabled by default and production gates remain unchanged.

Contract parity corrections (2026-10-24, profile **2.11.2**):

- `sql.describeSchema` requires explicit integer `offset` and `pageSize` in both
  schema and reader. Its schema rejects duplicate resources, unsafe database
  names and null schema names; the reader additionally checks offset against scope.
- Active source/operation schemas only advertise `postgres`, `mssql` and `sybase`,
  matching current runtime support. Historical Firebird evidence remains historical.
- Missing, unreadable or invalid required schemas now fail closed with
  `SCHEMA_UNAVAILABLE`. Inbound refusals use `-32603` and preserve the request ID;
  outbound successes requiring unavailable schemas become safe error responses.
  Availability checks run even above the payload validation size threshold.
- OpenRPC and schema descriptions distinguish character limits from runtime
  UTF-8 byte caps. Regression tests cover exact and overflowing SQL/plan limits,
  malformed pagination, engine scope, broken schema assets/references and framed
  requests. Runtime semantics, SQL admission and negotiated limits remain required.

The earlier compact-error correction and these parity fixes do not authorize
production activation or replace the live three-engine acceptance matrix.

Source/operation error correction (2026-10-24, profile **2.11.2**): the three
handlers now build schema-conformant structured errors, preserving request IDs,
safe failure codes and non-retryable semantics through unary and batch outgoing
validation. Regression tests cover refusals, parameter errors and exceptions.
No schema relaxation, write replay or production activation is introduced.

Documentation alignment (2026-10-24, profile **2.11.2**, no wire-version change):
source discovery/schema and SQL-operation methods are now indexed in the standard;
capability/opt-in gates, durable reconciliation, response-vs-request ACK behavior,
required nullable fields, always-bounded SQL budgets and examples are aligned
with local implementation and schemas. Obsolete five-parameter and unconditional
SQL Anywhere constraint-unknown descriptions were removed. Runtime discrepancies
remain in the [backlog](socket_communication_backlog.md#contract-review-findings-2026-10-24);
this review is not a release or extension-acceptance declaration.

Communication implementation corrections (2026-10-03, profile **2.11.2**):
active pool cancellation and fatal-worker handling; emitter expiry/identity;
bounded FIFO admission and one drain; nonoverlapping heartbeat preparation;
ordered asynchronous pull/ACK decoding and overload identity extraction.
The compatible hub normalizes columnar chunks for existing consumers. These
entries describe source implementation, not completed production rollout;
operational validation remains in the backlog.

| Item                                                              | Concluido em |
| ----------------------------------------------------------------- | ------------ |
| Extensoes de `agent.getHealth` (secure_storage, global_storage, streaming path/worker_hold, sql_queue por tipo de worker e timeouts_after_worker_started, direct_connections.by_operation_class, prepared/timeouts/diagnostics, sql_execution_by_mode, cancelamento cooperativo); `sql.cancel` com client_token e ownership; schemas alinhados | pos-v2.11.2 |
| Plug JSON-RPC `agent.action.*` remoto (incl. `validateRun` + `skipped`), OpenRPC `2.11.2`, fixtures `test/fixtures/rpc/` | v2.11.2 |
| `api_version` + `meta` response enrichment; recommended request metadata, accepted without it for compatibility | v2.1 |
| Semantica formal de notification JSON-RPC                         | v2.1         |
| Regras formais de batch (ordem, IDs, atomicidade)                 | v2.1         |
| Politica de versao e deprecacao                                   | v2.1         |
| Schema de params para sql.execute/batch/cancel                    | v2.1         |
| Schemas de streaming (chunk/complete/pull)                        | v2.1         |
| Limites negociados documentados (defaults)                        | v2.1         |
| Assinatura de payload especificada                                | v2.1         |
| Negociacao de limites no handshake (TransportLimits)              | v2.2         |
| Assinatura de payload implementada (hmac-sha256, PayloadSigner)   | v2.2         |
| Feature flags estaveis promovidas para mandatory                  | v2.2         |
| Transporte binario em `PayloadFrame` para eventos de aplicacao    | v2.4         |
| Compressao GZIP na borda de transporte com fallback por threshold | v2.4         |
| Rotacao manual de chaves por `key_id` e diagnostico de assinatura | pos-v2.8     |
| HMAC-SHA256 isolate offload from 64 KiB (`PayloadSigner.signFrameAsync`); current runtime uses reusable `TransportWorkPool` workers | pos-v2.11 |
| Reusable JSON/GZIP/HMAC worker pool, dedicated chunk thresholds, columnar wire chunks, and bounded decompression | pos-v2.11.2 |
| Stream emitter default 16, dynamic handler admission, distinct rate/concurrency/output reasons, and SQL response ACK bypass | pos-v2.11.2 |
| SQL authorization includes source reads in INSERT SELECT, DELETE JOIN, MERGE USING and view definitions | pos-v2.11.2 |
| `trace_id` em `agent:heartbeat` para correlacao de rastreamento distribuido | pos-v2.11 |
| `rpc:stream.pull` registrado para qualquer flag de streaming ativa (nao so backpressure) | pos-v2.11 |
| Codigos terminais vs recuperaveis de `agent:register_error` documentados e implementados | pos-v2.11 |
| Wire `agent:register_error` alinhado ao hub (`reason` canonico, `authentication_failed` / `session_active`; so `transient_failure`+`rate_limited` recuperaveis) + eventos `connection:ready` / `agent:session.superseded` / profile socket documentados | pos-v2.11.2 |
| Hub reconnect ownership L0→L1→L2 (`client_or_network` awaits Socket.IO; unreachable budget; `/health` via `hubHttpBaseUrl`) | pos-v2.11.2 |

## Criterio de rollout

- Framed application transport requires `PayloadFrame`; plain-JSON hub control
  events are documented exceptions, not a legacy RPC fallback. New clients follow
  [`socketio_client_binary_transport.md`](socketio_client_binary_transport.md).
- Liberar por feature flag, quando aplicavel.
- Promover para default apenas apos compatibilidade validada com clientes.

## Checklist de prontidao para cada item pendente

- Contrato/documentacao atualizado.
- Testes unitarios adicionados.
- Testes de integracao executados.
- Feature flag criada (quando aplicavel) e validada.
- Metricas e logs de observabilidade adicionados.
