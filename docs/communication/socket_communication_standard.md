# Socket Communication Standard (Current Implementation)

## Review scope — 2026-10-24

Reviewed against the local agent implementation at `eb1888b4`, the bundled
[OpenRPC](openrpc.json) and [schemas](schemas/). The protocol/API version remains
**2.11.2**; source and SQL-operation extensions negotiate their own version **1**.
This review covers registration/readiness, framing/signing, RPC routing and
schemas, authentication, streaming, delivery, errors, quotas and cancellation.
It does not certify a deployed hub or real-engine/installed-lifecycle acceptance.
For coordinated acceptance and build-specific exceptions, see the
[release guide](../install/release_guide.md#release-eligibility).

The catalog includes development methods whose execution is gated. `rpc.discover`
is a static contract catalog, not the session's enabled-method list. Known
implementation/schema discrepancies are recorded in the
[communication backlog](socket_communication_backlog.md#contract-review-findings-2026-10-24).

## Objetivo

Este documento descreve **somente o que ja esta implementado** no
projeto para comunicacao Socket.IO entre hub e agente.

O guia normativo para clientes que publicam ou consomem eventos no transporte
binario esta documentado em
`docs/communication/socketio_client_binary_transport.md`.

## Navegacao

Visao geral por tema (links externos para subdocs e ancoras internas):

- [Escopo atual](#escopo-atual-implementado) e
  [Status de implementacao](#status-de-implementacao)
- [Plug JSON-RPC Profile](#plug-json-rpc-profile)
- [Eventos Socket.IO](#eventos-socketio-ativos),
  [Mapa rapido de eventos](#mapa-rapido-de-eventos),
  [Camadas do transporte](#camadas-do-transporte)
- [Streaming chunked](#streaming-chunked-enablesocketstreamingchunks-default-on),
  [Garantia de entrega](#garantia-de-entrega-enablesocketdeliveryguarantees-default-on)
- [Notification JSON-RPC](#notification-json-rpc-contrato-formal),
  [Regras formais de batch](#regras-formais-de-batch-contrato),
  [`api_version` e `meta`](#api_version-e-meta-contrato-formal)
- [Contrato JSON-RPC 2.0 (v2)](#contrato-json-rpc-20-v2)
- [Source discovery and structural inspection](#source-discovery-and-structural-inspection),
  [Durable SQL operations](#durable-sql-operations)
- Metodos SQL: [`sql.cancel`](#metodo-sqlcancel-via-feature-flag),
  [`sql.executeBatch`](#batch-implementado),
  [`sql.bulkInsert`](#bulk-insert-nativo-implementado)
- [Catalogo de Erros](#catalogo-de-erros) e
  [Erros acionaveis](#erros-acionaveis-para-clientes)
- Metodos de agente: [`agent.getProfile`](#metodo-agentgetprofile),
  [`agent.getHealth`](#metodo-agentgethealth)
- **Metodos `agent.action.*` -> [socket_agent_actions.md](socket_agent_actions.md)**
  (run, validateRun, getExecution, cancel, policy metadata, auditoria remota)
- [Remote process I/O](action_io.md) and [read cancellation](#faithful-action-read-cancellation-development-io-v1)
- [`client_token.getPolicy`](#metodo-client_tokengetpolicy),
  [`rpc.discover`](#metodo-rpcdiscover)
- [Contrato obrigatorio de erro](#contrato-obrigatorio-de-erro-errordata),
  [Catalogo de category/reason](#catalogo-oficial-de-category-e-reason),
  [Politica de erro](#politica-de-erro-para-ui-e-logs)
- [Capabilities](#capabilities-negociacao-atual),
  [Compatibilidade e Fallback](#compatibilidade-e-fallback)
- [Client Token Authorization](#client-token-authorization-implementado),
  [Observabilidade de autorizacao](#observabilidade-de-autorizacao-implementado)
- [Politica de versao e deprecacao](#politica-de-versao-e-deprecacao),
  [Limites negociados por transporte](#limites-negociados-por-transporte)
- [Assinatura opcional de transporte/payload](#assinatura-opcional-de-transportepayload),
  [Limites operacionais atuais](#limites-operacionais-atuais)
- [Limitacoes e observacoes](#limitacoes-e-observacoes-do-estado-atual),
  [Checklist de homologacao do cliente](#checklist-de-homologacao-do-cliente)
- [Schemas JSON](#schemas-json-contrato),
  [Referencias internas](#referencias-internas)

Cross-references:

- Cliente binario obrigatorio: [socketio_client_binary_transport.md](socketio_client_binary_transport.md)
- Backlog ativo de evolucao: [socket_communication_backlog.md](socket_communication_backlog.md)
- Changelog historico: [socket_communication_roadmap.md](socket_communication_roadmap.md)

## Escopo Atual (implementado)

- Protocolo principal: JSON-RPC 2.0 (`jsonrpc-v2`)
- Metodos RPC:
  - `sql.execute`
  - `sql.executeBatch`
  - `sql.bulkInsert`
  - `sql.cancel` (feature flag `enableSocketCancelMethod`)
  - `agent.getProfile`
  - `agent.getHealth`
  - `agent.action.run` (feature flag `enableRemoteAgentActions`)
  - `agent.action.validateRun` (feature flag `enableRemoteAgentActions`)
  - `agent.action.cancel` (feature flag `enableRemoteAgentActions`)
  - `agent.action.getExecution` (feature flag `enableRemoteAgentActions`)
  - `agent.action.sendInput`, `agent.action.closeInput`, `agent.action.getInputStatus`,
    `agent.action.readIo` and `agent.action.findExecution` require negotiated
    `agentActions.io` v1, local authorization and `enableActionIo` (default off).
  - `agent.action.listAvailable` also requires `agentActions.catalogVersion: 1`
    to page through authorized actions.
  - `client_token.getPolicy`
  - `rpc.discover`
  - [`sql.describeQuery` and `sql.execute` with `options.read_only`](#guarded-select-v1)
    (independent opt-ins, both disabled by default)
  - `sql.describeSource` (`sourceDiscovery: 1`, live database-bound token)
  - `sql.describeSchema` (`sourceSchema: 1` and `sourceIdentity: 1`)
  - `sql.operation.execute`, `sql.operation.get`, `sql.operation.cancel`
    (`sqlOperations` v1; `enableSqlOperations` defaults **off**)
- I/O fiel: [contrato, segurança e aceitação](action_io.md). `run`/`validateRun`
  aceitam `io` negociado; catálogo estático não concede autorização nem ativa a extensão.
- Catalogo padronizado de erros RPC
- Negociacao de capacidades

## Status de implementacao


| Item                                                                 | Status                                                                                                                     |
| -------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| JSON-RPC 2.0 (`rpc:request`/`rpc:response`)                          | implemented                                                                                                                |
| Metodo `sql.execute`                                                 | implemented                                                                                                                |
| Metodo `sql.executeBatch`                                            | implemented                                                                                                                |
| Metodo `sql.bulkInsert`                                              | implemented                                                                                                                |
| Metodo `agent.getProfile`                                            | implemented                                                                                                                |
| Metodo `agent.getHealth`                                             | implemented                                                                                                                |
| Metodo `agent.action.run`                                            | implemented (via feature flag `enableRemoteAgentActions`; enfileira apenas acao salva/aprovada, com idempotencia obrigatoria) |
| Metodo `agent.action.validateRun`                                    | implemented (via feature flag `enableRemoteAgentActions`; preflight remoto sem persistir execucao nem iniciar processo; mesma `idempotency_key` que `run`) |
| Metodo `agent.action.cancel`                                         | implemented (via feature flag `enableRemoteAgentActions`; cancela fila ou encerra a arvore de processo local quando houver Job Object) |
| Metodo `agent.action.getExecution`                                   | implemented (via feature flag `enableRemoteAgentActions`; leitura redigida de execucao de acao)                            |
| Metodo `client_token.getPolicy`                                      | implemented                                                                                                                |
| `sql.describeSource` / `sql.describeSchema` | implemented development extensions; explicit negotiation, non-null ID and live source authorization required |
| `sql.operation.execute` / `get` / `cancel` | implemented development extensions; durable journal, negotiated v1 and explicit opt-in; production acceptance pending |
| Catalogo de erros RPC                                                | implemented                                                                                                                |
| Negociacao de capacidades                                            | implemented                                                                                                                |
| Transporte binario em `PayloadFrame`                                 | implemented (obrigatorio; sem fallback para JSON cru)                                                                      |
| Compressao GZIP na borda de transporte                               | implemented (por threshold; fallback `cmp: none`)                                                                          |
| Compatibilidade de leitura para payload JSON cru                     | not supported in current runtime                                                                                           |
| `sql.cancel`                                                         | implemented (via feature flag)                                                                                             |
| Streaming chunked                                                    | implemented (`enableSocketStreamingChunks`; default **on**; acima de `streaming_row_threshold`, gated por `streamingResults` negociado)                         |
| Direct DB streaming | implemented (`enableSocketStreamingFromDb`; default **on**; eligible SELECTs support named parameters, and multi-result requests without named parameters have a dedicated path) |
| Backpressure                                                         | implemented (`enableSocketBackpressure`; default **on**; `window_size` em `rpc:stream.pull`)                               |
| Ack explicito de prontidao (`agent:ready`)                           | implemented (agent-side; opcional e retrocompativel)                                                                       |
| Notification JSON-RPC (sem resposta)                                 | implemented (via feature flag); contrato formal                                                                            |
| Regras estritas de batch (IDs unicos/ordem)                          | implemented (via feature flag); contrato formal                                                                            |
| Garantia de entrega por evento (ack/retry)                           | implemented (`enableSocketDeliveryGuarantees`; default **on**; acks coalescidos em janela de 5 ms)                          |
| Timeout por etapa (SQL, transporte, ack)                             | implemented (`enableSocketTimeoutByStage`; default **off**)                                                              |
| Idempotencia por `idempotency_key` (sql.execute/batch/bulkInsert + extensoes) | implemented (`enableSocketIdempotency`; default **off**; cache SQLite com TTL/LRU; chave `{method}:{key}`)        |
| Connection state recovery                                            | implemented (agent-side retry/backoff)                                                                                     |
| Politica de auth no reconnect                                        | implemented (agent-side)                                                                                                   |
| Rate limiting por evento                                             | implemented (agent-side)                                                                                                   |
| Schema JSON oficial de contrato                                      | implemented (envelope + params + streaming)                                                                                |
| Schema de params por metodo (sql.execute/batch/cancel)               | implemented (docs/communication/schemas/)                                                                                  |
| Schema de streaming (chunk/complete/pull)                            | implemented (docs/communication/schemas/)                                                                                  |
| Politica de versao e deprecacao                                      | implemented (neste documento)                                                                                              |
| Limites negociados por transporte                                    | implemented (negociacao via TransportLimits no handshake)                                                                  |
| Assinatura opcional de payload                                       | implemented (HMAC-SHA256; `enablePayloadSigning`; default **off**)                                                         |
| Validacao de schema na entrada (rpc:request)                         | implemented (via feature flag)                                                                                             |
| Validacao de contrato na saida (`rpc:response`, batch, streaming)    | implemented (via `enableSocketOutgoingContractValidation`; acima de ~2 MiB UTF-8 a validacao de saida e omitida por custo) |
| Resumo de payloads grandes no tracer Socket (`onMessage`)            | implemented (via `enableSocketSummarizeLargePayloadLogs`; limiar 8 KiB UTF-8 estimado)                                     |
| Client token authorization (opaco + hash lookup)                     | implemented (default on)                                                                                                   |
| Validacao criptografica de token (JWKS)                              | implemented (via feature flag; fallback)                                                                                   |
| Revogacao em sessao ativa                                            | implemented (via feature flag)                                                                                             |
| Observabilidade de autorizacao (collector allow/deny)                | implemented                                                                                                                |
| Logs de decisao de autorizacao no transporte (`AUTH`)                | implemented                                                                                                                |
| Resumo de autorizacao no dashboard (`WebSocketLogViewer`)            | implemented                                                                                                                |
| Refresh de auth em runtime (`token_revoked`/`authentication_failed`) | implemented                                                                                                                |
| Heartbeat de sessao (`agent:heartbeat`/`hub:heartbeat_ack`)          | implemented (agent-side)                                                                                                   |
| Recovery de conexao curta com retry/backoff                          | implemented (agent-side)                                                                                                   |
| Replay protection por janela de request ID                           | implemented (agent-side)                                                                                                   |
| Auditoria de token management                                        | implemented (via feature flag)                                                                                             |


### Agent defaults

**Implemented** indica codigo e contrato disponiveis no runtime, nao que a
funcionalidade esteja ativa em instalacao padrao. Flags abaixo iniciam
**desligadas** (`FeatureFlags` / preferencias do app):
`enablePayloadSigning`, `enableSocketIdempotency`,
`enableSocketTimeoutByStage`, `enableSqlOperations`, `enableRemoteAgentActions`.
Flags de protocolo maduro / performance
(ex.: `enableSocketBackpressure`, `enableSocketCancelMethod`,
`enableSocketSchemaValidation`, `enableClientTokenAuthorization`,
`enableSocketStreamingFromDb`, `enableSocketStreamingChunks`,
`enableSocketDeliveryGuarantees`, `enableParallelJsonRpcBatchDispatch`)
iniciam **ligadas**. Habilite ou desabilite cada flag nas configuracoes do
agente quando o hub exigir comportamento diferente do default.

## Plug JSON-RPC Profile

O transporte usa JSON-RPC 2.0 como base, mas o contrato operacional deste
projeto e o **Plug JSON-RPC Profile**.

Esse profile formaliza extensoes que nao fazem parte do JSON-RPC puro:

- compatibilidade opcional para notification com `id: null`
- batch com validacao estrita e ordenacao estavel de responses
- metadata operacional em `api_version` + `meta`
- payload de erro estruturado em `error.data`
- limites negociados no handshake
- paginacao por `page/page_size` e por `cursor`, sempre exigindo `ORDER BY`
explicito para estabilidade e reescrita gerenciada

As semanticas ativas podem ser anunciadas em `capabilities.extensions` no
handshake.

## Eventos Socket.IO Ativos

### Hub URL and authentication

Configure the hub base URL, for example `https://hub.example`. The
[URL helpers](../../lib/core/utils/url_utils.dart) append `/agents` for
Socket.IO, retain an existing `/agents` suffix and replace a trailing
`/consumers`. For HTTP they remove either namespace suffix, preserve an
earlier path prefix and map `wss` to `https` and `ws` to `http`.

The [authentication client](../../lib/infrastructure/external_services/auth_client.dart)
uses the following [routes](../../lib/core/constants/app_constants.dart)
in order. All requests use HTTP POST with a JSON body.

| Operation | Primary route | Compatibility routes in order | Body fields |
| --- | --- | --- | --- |
| Login before recovery | `/api/v1/auth/agent-login` | `/auth/agent-login`, then `/auth/login` | `username`, `password`, `agentId`. Only the primary route can receive `provisionalSecret`. The last route omits `agentId`. |
| Login after recovery | `/api/v1/auth/agent-login` | None | `username`, `password`, original `agentId`, `installationId`, `installationSecret` |
| Refresh | `/api/v1/auth/refresh` | `/auth/refresh` | `refreshToken` |

Where a fallback exists, only HTTP 404 or 405 advances to the next route.
For a 401, check credentials or token validity. For login and refresh, a successful HTTP 200
response must contain nonempty strings for `accessToken` (legacy alias
`token`) and `refreshToken`.

The [Socket.IO client](../../lib/infrastructure/datasources/socket_data_source.dart)
uses WebSocket transport only. It supplies the current access token in
`auth.token` on namespace connection and reads the token provider again
on reconnect. A reverse proxy must allow WebSocket upgrades. The `/agents`
namespace is separate from the HTTP login routes and the underlying
Engine.IO transport path. Keep the agent session token separate from
per-request [client authorization](#client-token-authorization-implementado).

### Agent installation recovery

The [recovery client](../../lib/infrastructure/external_services/installation_recovery_client.dart)
uses the normalized HTTPS base URL. Plain HTTP is restricted to `localhost`,
`127.0.0.1` or `::1` for local tests. Keep passwords and installation secrets
out of Socket.IO payloads, logs and support bundles.

| Step | HTTP request | Required checks |
| --- | --- | --- |
| Authenticate the owner | `POST /api/v1/auth/login` | Send `email` or `username` and `password`. The hub resolves both fields by email. Use the owner's access token as Bearer for the next three requests. |
| Discover | `GET /api/v1/me/agents` | Without pagination parameters the current hub returns the full list. Every item needs a nonnegative integer `installationVersion`. Offer active records with a document for explicit selection and confirmation. |
| Check the selected profile | `GET /api/v1/agents/catalog/{agentId}` | Verify the original ID, document, `profileVersion` and [required profile fields](../../lib/domain/validation/agent_profile_schema.dart). The hub can return incomplete records that the desktop cannot import. |
| Replace the installation | `POST /api/v1/agents/{agentId}/recover-installation` | Send `password`, `expectedInstallationVersion`, `installationId`, `installationSecret` and optionally [`provisional`](#provisional-registration-cleanup). Expect HTTP 200 with both matching IDs and `installationVersion` incremented by one. |
| Restore the session | `POST /api/v1/auth/agent-login`, then the catalog GET | Use the new installation credential for login and the agent token for the second profile check. Disconnect the provisional session and replace its tokens before connecting the original ID. |

The [recovery use case](../../lib/application/use_cases/recover_agent_installation.dart)
checks the catalog twice. Failure on the first read stops the POST. Failure on
the second can occur after the hub has already replaced the installation.
Check the recovery audit event before diagnosing a failed transfer.
`installationVersion` tracks access to the ID independently of `profileVersion`.

Before the recovery POST, the [secure store](../../lib/infrastructure/stores/installation_credential_store.dart)
stages a UUID v4 and a random 32-byte secret encoded as 64 lowercase hex
characters for the hub and original ID. On timeout or a server error, the
agent checks the ID, document and expected new version in a fresh list and
requires successful login with the staged credential. On restart, a matching
active or pending version allows verification by login when the operator resumes
recovery. The hub accepts an authenticated replay with the same installation
pair while the current version equals the expected version plus one. The desktop
does not automatically replay the POST. Reusing a credential does not schedule
another cleanup.

HTTP 409 `SESSION_ACTIVE` blocks replacement while the original session is
live. For 409 `INSTALLATION_CHANGED`, refresh the list. For 403, verify
ownership and credentials. See the [operator procedure](../install/installation_guide.md#recover-the-original-agent-id).

### Provisional registration cleanup

Recovery works without cleanup support. If the hub omits
`supportsProvisionalCleanup` or returns `false`, the agent omits
`provisional` from the recovery request. A missing `installationVersion`
blocks recovery itself.

1. Before login with a new UUID v4, the agent stores and verifies a separate
   random 32-byte secret for that hub and UUID. It reuses `provisionalSecret`
   on primary login. If storage fails, login can continue without cleanup.
   The hub records the proof hash only when registration creates the record.
2. The recovery request can include `provisional: {agentId, secret}` only for
   the current, distinct ID. Its unique owner-list entry must advertise
   `supportsProvisionalCleanup: true`, be active at installation version zero,
   have the default name `Agent <UUID>` and have no document. The
   [controller](../../lib/presentation/pages/websocket_settings/installation_recovery_controller.dart)
   requires the same hub, one local configuration for that ID and no saved hub
   profile version. A client token for that ID or without an ID, a failed token
   lookup or missing proof skips cleanup.
3. On successful registration of the recovered ID, the PostgreSQL hub can
   claim the request once within ten minutes of the identity update. The
   service checks immediately and can wait another 150 ms and then 500 ms
   for the provisional session to clear. Pending REST or relay work stops the
   attempt. It checks ownership, proof, an empty profile, sessions, RPC activity,
   client links or requests, revisions, idempotency records, diagnostics and
   latency traces.
4. The hub retires an eligible UUID and records `agent.provisional.retired`
   in the same transaction. Otherwise it preserves the record. There is no
   separate delete request or retroactive cleanup.

#### Profile synchronization and token refresh

`supportsProvisionalCleanup` advertises the feature. It cannot confirm
eligibility for a particular ID or distinguish older hubs with incomplete
refresh support. Verify the [PostgreSQL regression](../testing/e2e_hub.md#provisional-session-checks)
on the target build.

- **Automatic sync.** When the [registration profile](../../lib/application/services/agent_register_profile_provider.dart)
  is missing, the hub can request `agent.getProfile` after `agent:ready`.
  The corrected hub recognizes its own local registration request and retries
  of that frame. A client request counts as use even for the same method.
  A profile that was actually saved also prevents removal.
- **Refresh after registration.** The [startup session coordinator](../../lib/application/services/hub_session_coordinator.dart)
  tries refresh first. The corrected hub carries `provisional_hash` in signed
  tokens for a provisional login. It only forwards the hash on refresh for
  the same owner and version-zero ID with a matching stored proof. The agent
  still sends only `refreshToken` to the refresh endpoint.
- **Older sessions.** A refresh token without the claim cannot supply proof
  for a new registration. A missing, different or revoked proof cannot be
  recovered from an ID or account. Updating the hub does not retroactively
  qualify old records for deletion.

### Handshake / negociacao

- `connection:ready`
  - hub -> agente, apos autenticacao do namespace
  - **PayloadFrame** in the documented hub contract. The legacy hub `raw_json`
    compatibility deadline was 2026-09-30; the current agent has no listener for
    this informational event. Deployment-side removal of that hub mode has not
    been verified by this repository review.
  - informativo para o agente atual: o runtime emite `agent:register` no `connect` Socket.IO; nao bloqueia o handshake no `connection:ready`
- `agent:register`
  - enviado pelo agente na conexao
  - inclui identificacao, capacidades e `profile` opcional quando o cadastro do agente estiver completo
- `agent:capabilities`
  - recebido do hub para definir protocolo efetivo
- `agent:register_error`
  - hub -> agente em **JSON puro** (nao `PayloadFrame`) quando o register e rejeitado
- `agent:ready`
  - enviado após a negociação quando ambos os lados anunciam
    `extensions.protocolReadyAck=true`. Enquanto o hub aguarda esse evento
    em modo explícito, o heartbeat mantém a sessão ativa sem liberar RPCs.
- `agent:session.superseded`
  - hub -> agente (socket antigo) em **JSON puro** quando outra sessao assume o mesmo `agentId`
    (`SOCKET_AGENT_SESSION_POLICY=takeover_disconnect_previous`); antecede `disconnect`

### Heartbeat de sessao

- `agent:heartbeat`
  - enviado periodicamente pelo agente quando protocolo efetivo e v2
  - payload: `{ agent_id, timestamp, protocol, trace_id }` onde `trace_id` e
    um identificador unico gerado por emissao para correlacao em rastreamento
    distribuido
- `hub:heartbeat_ack`
  - recebido do hub como confirmacao de heartbeat
  - o hub deve espelhar o `trace_id` recebido no ack quando presente, permitindo
    correlacionar emissao e confirmacao sem relogio sincronizado
  - o agente aceita o ACK somente quando o `trace_id` e a epoca da sessao
    ativa coincidem; ACK ausente, duplicado, atrasado ou de sessao anterior e
    descartado e nao reinicia o contador de liveness
  - na ausencia de `ack` por janelas consecutivas, o agente marca conexao como
  stale e aciona fluxo de reconexao

### Perfil (canal socket opcional)

- `agent:profile.update` / `agent:profile.updated`
  - self-service de cadastro via socket no hub (`PayloadFrame`)
  - The [desktop REST client](../../lib/infrastructure/external_services/agent_hub_profile_rest_client.dart)
    writes with `PATCH /api/v1/agents/{agentId}/profile` and reloads with
    `GET /api/v1/agents/catalog/{agentId}`.
  - A PATCH returning HTTP 409 `AGENT_DOCUMENT_CONFLICT` offers correction or
    [installation recovery](#agent-installation-recovery). Other profile
    conflicts offer [field comparison](../install/installation_guide.md#compare-and-merge-the-agent-profile).
  - Reconciliation reads only the authenticated agent's catalog entry.
    The desktop checks the selected configuration, server and agent ID,
    including persisted metadata. Choosing the server rechecks version
    and content without writing to the hub. A validated merge sends
    `expectedProfileVersion` from the comparison, including explicit
    nulls for cleared optional fields. Another conflict requires a fresh
    comparison. The desktop checks the acknowledged revision and content
    against a new GET before storing them together in Drift. The local
    transaction refuses a stale snapshot and never updates credentials,
    links or installation identity. Successful changes invalidate the
    registration snapshot and metadata cache.

### Requisicoes de execucao

- request: `rpc:request`
- response: `rpc:response`

## Mapa rapido de eventos

[Protected SQL diagnostics](#guarded-select-v1) use the current negotiated
session only. Disconnect invalidates that session. Testing adds no socket event.

For Action I/O, distinguish the [clock probe](socketio_client_binary_transport.md#action-io-clock-probe)
from [read cancellation](#faithful-action-read-cancellation-development-io-v1).
Both are Socket.IO controls outside the JSON-RPC method catalog.


| Evento                     | Direcao       | Payload esperado                                                        | Resposta                                                                                                                                                   |
| -------------------------- | ------------- | ----------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `connection:ready`         | hub -> agente | `PayloadFrame<{ id, message, user? }>` | Informational hub event; current agent does not consume it and registers on Socket.IO `connect`. |
| `agent:register`           | agente -> hub | `PayloadFrame<{ agentId, timestamp, capabilities, profile?, profile_version?, profile_updated_at? }>` | `agent:capabilities` ou `agent:register_error`                                                                                                             |
| `agent:capabilities`       | hub -> agente | `PayloadFrame<{ capabilities }>`                                        | define protocolo efetivo                                                                                                                                   |
| `agent:register_error`     | hub -> agente | `{ code: number, reason: string, message, details? }` (JSON, NAO PayloadFrame) | rejeicao de `agent:register`. Ver tabela de reasons abaixo.                                                                                          |
| `agent:session.superseded` | hub -> agente | `{ reason: "session_superseded", message, policy }` (JSON, NAO PayloadFrame) | sessao substituida; hub desliga o socket em seguida                                                                                                        |
| `agent:ready`              | agente -> hub | `PayloadFrame<{ agent_id, timestamp, protocol }>`                       | sinal opcional de prontidao explicita para hubs que anunciam `extensions.protocolReadyAck`                                                                 |
| `agent:heartbeat`          | agente -> hub | `PayloadFrame<{ agent_id, timestamp, protocol, trace_id }>`             | liveness periodico (v2); hub responde com `hub:heartbeat_ack` espelhando `trace_id` quando presente                                                        |
| `hub:heartbeat_ack`        | hub -> agente | `PayloadFrame<{ agent_id, timestamp, status: "ok", trace_id? }>` | O hub espelha o `trace_id` quando recebido. O agente exige o ID do heartbeat pendente na sessão atual. |
| `agent:profile.update`     | agente -> hub | `PayloadFrame` (patch parcial snake_case)                               | `agent:profile.updated` (ack); canal opcional — agente atual usa REST                                                                                      |
| `agent:profile.updated`    | hub -> agente | `PayloadFrame` (ack / erro estruturado)                                 | confirmacao do update                                                                                                                                      |
| `rpc:clock.probe` | hub -> agente | Plain JSON `{"version":1}` with Socket.IO ACK | Requires negotiated `agentActions.deadlineClock: 1`. Returns the current session clock ID and monotonic time. |
| `rpc:read.cancel` | hub -> agente | `PayloadFrame<{ version, request_id }>` | Cancels a unary Action I/O read wait. The underlying process continues. |
| `rpc:request` | hub -> agente | `PayloadFrame<JSON-RPC 2.0 request or batch>` | `rpc:response` for calls with IDs. Receipt ACKs and streaming depend on session settings. |
| `rpc:response`             | agente -> hub | `PayloadFrame<JSON-RPC 2.0 response>`                                   | resposta unica ou erro; resultados grandes podem usar `rpc:chunk`/`rpc:complete`                                                                           |
| `rpc:request_ack`          | agente -> hub | `PayloadFrame<{ request_id, received_at }>`                             | (quando `enableSocketDeliveryGuarantees`)                                                                                                                  |
| `rpc:batch_ack`            | agente -> hub | `PayloadFrame<{ request_ids, received_at }>`                            | (quando `enableSocketDeliveryGuarantees`)                                                                                                                  |
| `rpc:chunk`                | agente -> hub | `PayloadFrame<{ stream_id, request_id, chunk_index, rows }>`            | (quando `enableSocketStreamingChunks`)                                                                                                                     |
| `rpc:complete`             | agente -> hub | `PayloadFrame<{ stream_id, request_id, total_rows, terminal_status? }>` | (quando `enableSocketStreamingChunks`; `terminal_status` opcional `aborted`/`error` quando o stream termina sem sucesso completo — ver texto em streaming) |
| `rpc:stream.pull`          | hub -> agente | `PayloadFrame<{ stream_id, window_size }>`                              | registrado pelo agente quando qualquer flag de streaming estiver ativa (`enableSocketBackpressure`, `enableSocketStreamingChunks` ou `enableSocketStreamingFromDb`); `window_size` so e processado ativamente quando `enableSocketBackpressure` |

Em `disconnect` e no reconnect L0, o agente invalida a geracao da sessao antes
de novo `agent:register`. Capabilities, protocolo negociado, cache de pipeline,
ACKs inbound, timers e trabalhos pendentes da geracao anterior sao descartados;
`rpc:request` permanece bloqueado ate a chegada de capabilities novas. Respostas
de uma sessao perdida nunca sao reenviadas na sessao nova.


### Reasons de `agent:register_error` (wire do hub)

O hub emite **JSON puro** no shape
`{ code: <number JSON-RPC>, reason: <string>, message: <string>, details?: object }`.
O agente decide a estrategia pelo campo **`reason`** (nao pelo `code` numerico
sozinho: `-32603` cobre tanto `transient_failure` quanto `internal_error`).

| `reason` (hub) | `code` tipico | Comportamento do agente |
| -------------- | ------------- | ----------------------- |
| `transient_failure` | `-32603` | Recuperavel: agenda novo `agent:register` via timer de capabilities **sem** fechar o socket |
| `rate_limited` | `-32013` | Recuperavel: idem; aguarda nova tentativa apos ciclo de timeout de capabilities |
| `authentication_failed` | `-32001` | Terminal: fecha o socket e aciona reconexao completa com refresh / agent-login |
| `unauthorized` | `-32002` | Terminal: idem (ex.: `agentId` ja ligado a outro owner) |
| `session_active` | `-32014` | Terminal: outra sessao canonica ativa (`reject_active`); fechar no outro dispositivo ou aguardar; backoff com jitter antes de novo register |
| `invalid_payload` | `-32009` | Terminal: frame/assinatura invalidos — corrigir encoder e reconectar |
| `invalid_request` | `-32600` | Terminal: schema/payload invalido — corrigir e reconectar |
| `internal_error` | `-32603` | Terminal: forca reconexao (nao confundir com `transient_failure`) |
| qualquer outro `reason` / ausente | — | Terminal por padrao (alinhado ao hub: so `transient_failure` / `rate_limited` sao recuperaveis no mesmo socket) |

Alias legado somente no cliente: se um payload antigo colocar o token string em
`code` (ex. `"auth_failed"`, `"transient_failure"`) em vez de `reason`, o agente
ainda classifica por esse token. O wire canonico do hub usa **`reason`**.

O agente nunca envia resposta a `agent:register_error`; o evento e assimetrico.

**Timeout de capabilities:** Se o hub nao responder com `agent:capabilities` dentro
de `capabilitiesTimeoutMs` (default 8 s) apos `agent:register`, o agente reenvia
`agent:register` em ate `capabilitiesMaxReRegisterAttempts` ciclos extras
(default 2). O total e: 1 registro inicial + 2 re-registros = 3 emissoes maximas
de `agent:register` por handshake antes de o agente forçar reconexao.

**Readiness:** O hub nao deve enviar `rpc:request` antes de o agente ter recebido
`agent:capabilities`. O agente so considera o protocolo pronto apos a negociacao
completa. O `connect` pode retornar sucesso assim que o transporte Socket.IO
estabelece conexao; o agente envia `agent:register`, aguarda
`agent:capabilities` e, em seguida, emite `agent:ready` como ack explicito
retrocompativel para hubs que anunciam `extensions.protocolReadyAck`. Se o hub
enviar RPC antes disso, o agente rejeita a request com erro de contrato
(`invalid_request`, `reason: protocol_not_ready`).

## Camadas do transporte

Duas camadas: **payload logico** (JSON-RPC / handshake / streaming) e
**payload fisico** (`PayloadFrame` + GZIP opcional + assinatura).

Guia normativo completo (encode/decode, compressao, assinatura, exemplos de
cliente): [`socketio_client_binary_transport.md`](socketio_client_binary_transport.md).

Resumo no agente: serializar JSON UTF-8 → comprimir se `>= compressionThreshold`
→ montar frame → assinar quando `enablePayloadSigning` / sessao exigir → emitir.
Inbound: validar frame → verificar assinatura → descomprimir → parse → schema →
dispatch.

## Arquivos e payloads binarios de negocio

O `PayloadFrame` e o frame fisico da mensagem — **nao** existe API generica de
upload/download. Conteudo de arquivo deve ir no payload logico do metodo; a
mensagem inteira segue o mesmo pipeline. Cargas grandes: chunking no metodo de
negocio. Detalhes: [`socketio_client_binary_transport.md`](socketio_client_binary_transport.md).

## Streaming chunked (`enableSocketStreamingChunks`, default **on**)

Fluxo atual para resultados grandes:

1. Hub envia `rpc:request` com `sql.execute`.
2. The agent emits ordered `rpc:chunk` events while producing the result.
   Chunks may arrive **before** the `rpc:response` containing `stream_id`;
   clients must correlate by `request_id` and `stream_id` immediately.
3. The agent emits `rpc:complete` with `total_rows` and a summary, then returns
   the RPC result. Backpressure may delay buffered chunks/completion; clients
   must handle both arrival orders and must not wait for `rpc:response` to pull.
  Se o stream for interrompido por backpressure, erro ODBC ou falha de envio apos chunks parciais, o agente emite ainda `rpc:complete` com `terminal_status`: `aborted` (ex.: fila/backpressure) ou `error` (ex.: falha de execucao), para o hub fechar o stream de forma deterministica; o `rpc:response` associado pode ser erro.
4. Se `enableSocketBackpressure`: agente espera `rpc:stream.pull` antes de enviar
  proximos chunks; `window_size` controla quantos chunks enviar por pull.
5. **Overflow de buffer**: se a fila de chunks atingir o limite (`maxBackpressureChunkQueueSize`)
  e o hub nao enviar `rpc:stream.pull` a tempo, o agente **nao descarta** chunks silenciosamente.
   Em vez disso, cancela o stream e retorna erro RPC `resultTooLarge` (`-32105`) com
   `reason: result_too_large` (canonico) e `subreason: backpressure_overflow` (refinamento da causa).
   O hub deve consumir mais rapido ou aumentar `window_size`.

Quando `enableSocketBackpressure` esta ativo, o agente tambem anuncia em
`capabilities.extensions`:

- `recommendedStreamPullWindowSize`: `12` (default; sobreescrito por env
  `AGENT_STREAM_PULL_WINDOW_RECOMMENDED`, clamped em
  `[1..maxBackpressureChunkQueueSize]`). Valor maior reduz round-trip por chunk
  durante streaming sustentado.
- `maxStreamPullWindowSize`: `maxBackpressureChunkQueueSize` (limite superior recomendado ao hub)

Contratos: `RpcStreamChunk`, `RpcStreamComplete`, `RpcStreamPull` em
`lib/domain/protocol/rpc_stream.dart`.

Direct DB streaming supports eligible non-paginated SELECTs with named
parameters through the streaming parameter preparer. For `multi_result` without
named parameters or pagination the agent can fetch
ODBC batches directly. Flat chunks cannot convey all cursor boundaries and
ordered update counts. The agent returns one bounded response containing
`result_sets` and `items`. Empty results create no stream. Never replay a
statement after a delivery failure.

When `ODBC_STREAM_COLUMNAR_WIRE` is enabled, a chunk can carry `rows: []` and
`columnar: { row_count, columns: [{ name, type, values }] }`. Supported column
types are `int32`, `int64`, `float64`, and `object`. Preserve SQL nulls as
literal `null` entries in each `values` vector,
including numeric columns; numeric zero is a distinct value. The agent applies
the native null bitmap before JSON encoding and reuses numeric vectors only
when no in-range null bit is set. No bitmap field is added to the wire format.
Use `columnar.row_count`
and the column arrays to reconstruct rows; an empty `rows` array alone does
not mean an empty chunk. `ODBC_STREAM_WIRE_ONLY` overrides the negotiated
`columnarWireOnly` preference when explicitly configured. Columnar emission
alone can already omit row maps; this is not exclusive to wire-only mode.
The compatible hub normalizes columnar chunks into row maps before REST
materialization, `agents:command`, or relay delivery. Deploy that hub first,
then enable columnar emission gradually. Transport remains JSON UTF-8 inside
`PayloadFrame`; no new capability or profile version is introduced.

When both representations are present, nonempty `rows` take precedence without
duplication. The hub checks `row_count`, column types and vector lengths, and
the existing row/byte budgets before expansion. It removes `columnar` from
consumer chunks and reencodes/resigns transformed frames. Untransformed row-map
chunks retain their existing forwarding path. Typed codec fixtures cover
`int32`, `int64`, `float64`, `object`, nulls, Unicode and equivalent row maps.

## Garantia de entrega (`enableSocketDeliveryGuarantees`, default ON)

Receipt ACKs confirm admission/receipt, not SQL execution, commit or durable
completion. They do not provide exactly-once execution. Legacy SQL idempotency
is separately disabled by default; do not resend writes merely because an ACK
or response is missing. For `sql.operation.*`, reconcile using the durable
operation identity and `get`; never automatically resend `execute` after an
unknown outcome. The hub's operation request retry exclusion is separate from
the agent's response ACK policy described below.


| Tipo de evento                 | Garantia                   | Mecanismo                                                      |
| ------------------------------ | -------------------------- | -------------------------------------------------------------- |
| Telemetria/notification        | best effort                | sem ack                                                        |
| Request hub -> agent | Receipt acknowledgement only | `rpc:request_ack` / `rpc:batch_ack`; any retry must respect method-specific safety and journal reconciliation. |
| ACK-enabled response from agent to hub | Bounded redelivery, duplicates possible | `emitWithAck` with a 10 s timeout per attempt and up to 3 retries |

The response ACK policy has a runtime exception: `sql.execute` and
`sql.executeBatch` responses use plain Socket.IO `emit` even when delivery
guarantees are enabled. A JSON-RPC batch containing either method also bypasses
response ACKs. Other responses use one initial attempt plus three ACK retries,
then one final emission without ACK if the session is still current. ACK
delivery stops when the transport generation changes. This bypass set does not
include `sql.operation.*`: its **response frames**
can be redelivered by the ACK mechanism; that does not reexecute SQL. Inbound
request ACKs remain governed by the delivery-guarantee flag.

The [delivery coordinator](../../lib/infrastructure/external_services/transport/rpc_response_delivery_coordinator.dart)
accepts an empty Socket.IO callback. It uses its own [response timeout](../../lib/domain/protocol/delivery_guarantee.dart).
The final unacknowledged emission leaves delivery unconfirmed. A hub should
correlate duplicate responses with the original call and avoid repeating its effects.

Acks de inbound `rpc:request` sao coalescidos em janela de 5 ms (cap de 32 ids,
espelhando `HUB_MAX_BATCH_SIZE`). Bursts emitem um unico `rpc:batch_ack`;
requests isolados continuam emitindo `rpc:request_ack`. Ambas as formas sao
aceitas pelo hub sem mudanca de contrato.

## Notification JSON-RPC (contrato formal)

Uma **notification** e um request JSON-RPC 2.0 sem campo `id`. O agente
**nao deve** retornar response para notifications.

### Regras

- A request without `id` is a notification. Explicit `id: null` is accepted only
  when `notificationNullIdCompatibility` is negotiated; otherwise it is rejected.
- With the strict notification contract enabled, the agent emits no method
  response for an accepted notification. `agent.action.*`, `sql.describeSource`,
  `sql.describeSchema`, `sql.describeQuery`, read-only `sql.execute` and `sql.operation.*` require non-null IDs and refuse
  notifications before executing their work. Transport/schema rejection can
  still produce an error before the notification reaches dispatch.
- Notifications nao contam para idempotencia (`idempotency_key` ignorado).
- Notifications nao recebem `rpc:request_ack` (delivery guarantee = best effort).
- Em batch, notifications sao processadas mas nao geram item no array de response.
- Quando o request passa pelo `plug_server` (`POST /agents/commands` ou
  `agents:command`), o hub pode preencher `id` omitido com UUID para aguardar
  resposta; esta extensao e do hub, nao do contrato direto agente.
- Repetir um `command.id` string/number no hub dentro da janela process-local
  de 2 minutos por `agentId + tipo + valor` retorna JSON-RPC `-32014`
  (`replay_detected`) no envelope bridge, sem novo dispatch ao agente.

### Exemplo

```json
{
  "jsonrpc": "2.0",
  "method": "sql.execute",
  "params": {
    "sql": "INSERT INTO logs (msg) VALUES ('ping')"
  }
}
```

### Feature flag

- `enableSocketNotificationsContract` enables strict notification handling.
When disabled, notifications may produce a regular RPC response with `id: null`;
callers must not rely on an empty response.

## Regras formais de batch (contrato)

Reject the entire JSON-RPC array before dispatch if any item requests
`sql.describeQuery` or `read_only`, even when optional schema validation is off.

For eligible batches, [window admission](#rate-limiting-e-cota-de-concorrencia-agent-side)
is evaluated per item. Later items can extend an earlier wait. Never resend
the entire batch on a single admission failure.

### Limites


| Parametro              | Valor       | Descricao                                             |
| ---------------------- | ----------- | ----------------------------------------------------- |
| Max itens por batch    | 32          | Acima disso, retorna `-32600` (invalid request)       |
| IDs unicos             | obrigatorio | IDs duplicados retornam `-32600` (quando strict mode) |
| Ordem de processamento | sequencial por padrao; dispatch paralelo opcional para lotes read-only elegiveis quando `parallelBatchDispatch` e negociado e `feature_enable_parallel_json_rpc_batch_dispatch` esta ativo — respostas permanecem ordenadas por indice quando `orderedBatchResponses` e negociado |
| Notifications em batch | permitido   | Itens sem `id` nao geram response                     |


### Regras de validacao (strict mode)

Quando `enableSocketBatchStrictValidation` esta ativo:

1. Batch vazio: rejeitado com `-32600`.
2. Batch com mais de 32 itens: rejeitado com `-32600`.
3. IDs duplicados (excluindo notifications): rejeitado com `-32600`.
4. Cada item deve ser um objeto JSON-RPC 2.0 valido.

### Atomicidade

A JSON-RPC array and the `commands` array inside `sql.executeBatch` are different
contracts. The former has a negotiated 32-item default and invalid-request
rejections (`-32600`); an oversized `sql.executeBatch.commands` array is an
invalid-params error (`-32602`). Negotiation can lower either limit.
`agent.action.run` and `agent.action.cancel` are rejected inside JSON-RPC arrays.
Source/operation methods are not part of the parallel read-only allowlist;
use unary requests for durable-operation orchestration and reconciliation.

- Batch **nao** e atomico por padrao. Cada comando e executado independentemente.
- Para atomicidade, use `options.transaction: true` em `sql.executeBatch`.
Nesse modo, os comandos sao executados na **mesma conexao** e em
**transacao real de banco** (`begin/commit/rollback`).
- Se um item falha, os demais continuam sendo processados (exceto em modo transacional).

### Exemplo de batch com notification

```json
[
  {
    "jsonrpc": "2.0",
    "method": "sql.execute",
    "id": "q1",
    "params": { "sql": "SELECT 1" }
  },
  {
    "jsonrpc": "2.0",
    "method": "sql.execute",
    "params": { "sql": "INSERT INTO logs (msg) VALUES ('ok')" }
  },
  {
    "jsonrpc": "2.0",
    "method": "sql.execute",
    "id": "q2",
    "params": { "sql": "SELECT 2" }
  }
]
```

Response (notification nao gera item):

```json
[
  {
    "jsonrpc": "2.0",
    "id": "q1",
    "result": {
      "execution_id": "exec-1",
      "started_at": "2026-10-24T12:00:00Z",
      "finished_at": "2026-10-24T12:00:01Z",
      "rows": [{ "1": 1 }],
      "row_count": 1
    }
  },
  {
    "jsonrpc": "2.0",
    "id": "q2",
    "result": {
      "execution_id": "exec-2",
      "started_at": "2026-10-24T12:00:00Z",
      "finished_at": "2026-10-24T12:00:01Z",
      "rows": [{ "2": 2 }],
      "row_count": 1
    }
  }
]
```

## `api_version` e `meta` (contrato formal)

### Definicao


| Campo              | Tipo              | Obrigatorio    | Descricao                                                                                                                                                                                                 |
| ------------------ | ----------------- | -------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `api_version`      | string            | recomendado    | Current contract version: `"2.11.2"`. Requests may omit it for backward compatibility; responses use `ProtocolVersion.apiVersion` when `enableSocketApiVersionMeta` is enabled. |
| `meta.trace_id`    | string            | recomendado    | ID de rastreamento distribuido                                                                                                                                                                            |
| `meta.traceparent` | string            | recomendado    | W3C Trace Context principal                                                                                                                                                                               |
| `meta.tracestate`  | string            | opcional       | W3C Trace Context vendor-specific                                                                                                                                                                         |
| `meta.request_id`  | string            | recomendado    | ID unico do request (correlacao)                                                                                                                                                                          |
| `meta.agent_id`    | string            | sim (response) | Identificador do agente                                                                                                                                                                                   |
| `meta.timestamp`   | string (ISO-8601) | sim (response) | Instante UTC do envio. Em requests, e recomendado para rastreabilidade, mas nao exigido pelo runtime atual.                                                                                               |
| `meta.requestServerTimings` | boolean | optional (request) | Opt-in for phase diagnostics when the corresponding extension is negotiated. |
| `meta.agent_phases` | object | optional (response) | Agent phase durations in milliseconds when negotiated/requested. |
| `meta.health_snapshot` | object | optional (response) | Compact health piggyback when negotiated and sampled. |


### Notificacoes (`id` ausente)

- Pedidos **notification** (sem `id` no JSON-RPC) **nao** associam resposta nem correlacao por `id`.

### Nota operacional (largura de banda)

- A compressao outbound continua sendo controlada pela politica local do agente
e pela negociacao de capacidades (`compressions`, `compressionThreshold`,
`maxCompressedPayloadBytes` e afins). Nao existe, no runtime atual, override
por request via `meta`.

### Politica de obrigatoriedade

- Quando `enableSocketApiVersionMeta` esta ativo, `api_version` e `meta`
sao **incluidos automaticamente** pelo agente em toda response.
- Requests do hub **devem** incluir `api_version` e `meta` para rastreabilidade
quando o integrador quiser aderir ao profile v2.1+ completo.
- Se o hub envia request sem `api_version`, o agente aceita e trata como v2.0 implicito.
- Responses sempre incluem `api_version` e `meta` quando a feature flag esta ativa.
- `traceparent`/`tracestate` sao o formato recomendado para rastreamento
distribuido; `trace_id` permanece como compatibilidade legada.

### Exemplo completo (request + response)

Request:

```json
{
  "jsonrpc": "2.0",
  "method": "sql.execute",
  "id": "req-456",
  "params": { "sql": "SELECT 1", "client_token": "abc123" },
  "api_version": "2.11.2",
  "meta": {
    "trace_id": "trace-7f3a",
    "traceparent": "00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01",
    "tracestate": "vendor=value",
    "request_id": "req-456",
    "agent_id": "agent-01",
    "timestamp": "2026-10-24T12:00:00Z"
  }
}
```

Response:

```json
{
  "jsonrpc": "2.0",
  "id": "req-456",
  "result": {
      "execution_id": "exec-1",
      "started_at": "2026-10-24T12:00:00Z",
      "finished_at": "2026-10-24T12:00:01Z",
      "rows": [{ "1": 1 }],
      "row_count": 1
    },
  "api_version": "2.11.2",
  "meta": {
    "agent_id": "agent-01",
    "request_id": "req-456",
    "timestamp": "2026-10-24T12:00:01Z"
  }
}
```

## Contrato JSON-RPC 2.0 (v2)

Examples show logical payloads before framing. Supply a valid token wherever
method authorization requires one; examples omitting credentials do not bypass
authentication. JSON Schema defaults are annotations, not injected wire values.

### Fluxo completo (exemplo unico)

1. Hub recebe `agent:register`.
2. Hub responde `agent:capabilities`.
3. Hub envia `rpc:request` com `id: "req-123"`.
4. Agente executa SQL.
5. Agente retorna `rpc:response` de sucesso ou erro com o mesmo `id`.

### Guarded SELECT v1

In **Database → Protected SQL**, choose either or both options. Settings
are saved immediately per engine. Reconnect to renew the handshake. Existing
preferences and environment seeds keep their original scope (SQL Server
description and PostgreSQL read). New combinations default to off. The agent
advertises the union of enabled extensions. It checks the active engine setting
and the actual DBMS on each guarded request. An advertised extension is not a
permission or proof that a particular database supports it.

Save the active connection first. Enter an authorized local client token
and a trusted test table as `schema.table`. The local test uses the negotiated
hub session, dispatcher, policy and ODBC. It does not cover REST round trips.
The token is cleared on use. Description requests metadata for `SELECT *`.
The read probes a constant with TOP 1 or LIMIT 1, then rolls back. A successful
test is specific to that connection, table and account.

| Engine | `sql.describeQuery` · `sqlDescribeQuery: 1` | `sql.execute` with `options.read_only: true` · `sqlReadOnly: 1` |
| --- | --- | --- |
| SQL Anywhere 16/17 (test target) | Bind the text to [sa_describe_query](https://help.sap.com/docs/r/93079d4ba8e44920ae63ffb4def91f5b/17.0.01/en-US/8174bd7b6ce21014b1c9f89d8beb41cb.html) without key expansion. Requires EXECUTE on that procedure. | Dedicated reader, quoted identifiers on, direct SELECT, public catalog and expanded role checks. Both operations require the [provisioned source marker](source_discovery.md#sql-anywhere-uuid-provisionado-pelo-dba). |
| SQL Server | Bind the statement in a fixed [metadata query](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-exec-describe-first-result-set-transact-sql). Legacy seed `ENABLE_SQL_DESCRIBE_QUERY=true`. | Dedicated reader, matching login and database username, effective database and object permission checks, visible source metadata. |
| PostgreSQL | Requires prepared query metadata (introduced in odbc_fast 5.2.0), the [pinned package and matching native engine](../runtime/odbc_pool_and_transactions.md#dependency-history) and Unicode psqlODBC on the verified connection. Enable explicitly, including after upgrading from a prototype. | Verify `transaction_read_only` before and after SELECT. Legacy seed `ENABLE_SQL_READ_ONLY=true`. |

SQL Anywhere and SQL Server require a separate account for reads even on
replicas. Use **Save account** after enabling the option. **Remove account**
deletes the encrypted reader entry. Do not use an administrator, the main
login, a custom connection string, surrounding spaces or ODBC delimiters
(`;`, `{`, `}`) in credentials. Use a simple username. The reader is bound
to the active agent, server and saved connection. Changing the target requires
saving the reader again. No grants or identity markers are created automatically.

On these engines the guard verifies restricted access to the **requested
table**, not a database-wide read-only transaction. Use a dedicated account
provisioned for read access only. SQL Anywhere accepts PUBLIC and its standard
dbo/SYS inheritance only. Grant direct SELECT without grant option on the test
table and the source marker. The SQL Anywhere check joins table grants
through `SYS.SYSTABLEPERM.stable_id` and column grants through
`SYS.SYSCOLPERM.table_id`. A TRUNCATE grant, including one inherited
through PUBLIC, disqualifies the reader even if it has direct SELECT.
SQL Server rejects elevated identities and additional table privileges.
Use one qualified local base table without
computed columns. The agent reconstructs a quoted projection from simple
columns, optional AS aliases or *, optional TOP n, up to 32 comparisons
joined by AND and optional single-column ORDER BY. Each comparison takes
a named scalar binding on the right. Views, joins, OR, calls, expressions
and preserve mode remain unavailable on this path. Recheck permissions,
table identity and database mode before delivery, always attempt rollback.
An unverifiable condition suppresses the result.

Profile 2.11.2 is unchanged. The [description](schemas/rpc.params.sql-describe-query.schema.json)
accepts no options. Nonempty named filters also require negotiated
`sqlDescribeQueryParams: 1` and the restricted grammar above on all three
engines. Reject missing or unused bindings. Only validated filter placeholders
become NULL for metadata discovery. This describes the projection without
executing caller SQL or proving that a particular bound value will convert.
The [read](schemas/rpc.params.sql-execute.schema.json)
rejects `multi_result: true` and `prefer_db_streaming: true`.

Negotiate `sqlGuardedPagination: 1` with `sqlReadOnly: 1` for bound
continuations. SQL Anywhere and SQL Server require both for managed
protected pages. Select one unique, non-null ordering key explicitly,
omit TOP and use `page` and `page_size` for the first request. SQL Anywhere
uses TOP and START AT, SQL Server uses OFFSET and FETCH. Both request one
extra row and can seek from the last key using a driver binding. The caller
must ensure key uniqueness. Pages across separate transactions do not
constitute a snapshot. PostgreSQL keeps its previous paging behavior for
peers without the new extension.

For Datasets, keep `options.max_rows` equal to the validated page size on
every request. Start with `page`, `page_size`, `max_rows` and `read_only`.
Continue with `cursor`, the same `max_rows` and `read_only: true`. The
cursor controls position. The agent checks the materialization budget
independently. With streaming negotiated, omitting `max_rows` can select
the transport limit (50,000 by default) and exceed the default 10,000-row
materialization limit before opening an ODBC connection.

Return `next_cursor` unchanged in `options.cursor`. The agent authenticates
the continuation against the agent ID and the request parameters outside
`options`, including the token, SQL, database, bound values and any source
or structure proof. A cursor expires after ten minutes or dispatcher restart.
The signature protects integrity only. Keep cursors out of logs. Recheck
the current authorization on every page. The hub owns publication, channel
access and business filters. It must reject an unavailable capability and
must never retry through unguarded SQL.

Availability is conditional on the actual connection. Test the selected driver before rollout.
The agent owns the wire limits of 1–1024 columns and 1–256 characters
per name. Signed ODBC SQL types use `type_system: odbc`. Unknown types
omit both fields. Never substitute internal result type codes.
PostgreSQL description and protected read are independent. Reconnect
after changing either flag. The description probe prepares the SELECT
in a verified read-only transaction. It returns column metadata only.
The [isolated PostgreSQL test](../../test/integration/odbc_postgresql_description_live_test.dart)
exercises the dispatcher with synthetic authorization and a dedicated
loopback DSN. Follow the [fixture setup and server log checks](../testing/e2e_odbc.md#descrição-no-postgresql).
It does not connect to a remote hub or grant production acceptance.

```json
{"jsonrpc":"2.0","id":"d1","method":"sql.describeQuery","params":{"contractVersion":1,"database":"fixture","client_token":"<token>","sql":"SELECT id FROM dbo.orders"}}
```

The closed [description result](schemas/rpc.result.sql-describe-query.schema.json)
contains only `contractVersion: 1` and `column_metadata` with 1–1024 ordered
columns. Each has a name (1–256 characters) and a one-based ordinal.
SQL Server reports `native_type`, byte `size` (omit -1), `precision` and `scale`
when available. Only emit `nullable: false` for a proven non-nullable column.
The positive flag also covers uncertainty. Never invent a native ODBC code.
If present, `odbc_type` and `type_system` must occur together in descriptions.
Legacy metadata adds optional ordinals and retains existing type namespaces.

```json
{"jsonrpc":"2.0","id":"r1","method":"sql.execute","params":{"database":"fixture","client_token":"<token>","sql":"SELECT id FROM public.orders WHERE id = :id","params":{"id":7},"options":{"read_only":true,"max_rows":10}}}
```

The read returns a materialized execution result with `rows`, `row_count` and
boolean `truncated`. No affected-row count. Both modes require a single non-null
ID, explicit database, canonical client token and exact resource permission
bound to this agent and database. Recheck policy before delivery. No token
aliases, batch, notification, idempotency key, result cache, pooling, replay
or fallback. Source identity probes must succeed on the same connection.
Optional `expectedSource` and `expectedStructure` retain all existing negotiation
and proof requirements. Refusal is non-retryable. Never resend as legacy SQL.

V1 accepts a conservative SELECT subset with one FROM source
(`table` or `schema.table`), no joins and simple unquoted names.
Use bound values for PostgreSQL reads. No strings in SQL, comments, CTEs,
function calls, locks, transaction control or multiple statements. Use a
least-privileged account and audited views. [PostgreSQL read-only transactions](https://www.postgresql.org/docs/current/sql-set-transaction.html)
do not isolate external side effects. Driver, permissions and real database
acceptance are pending. Coverage uses simulated ODBC and RPC contract tests.

### Request (`sql.execute`)

For opt-in protected reads see [Guarded SELECT v1](#guarded-select-v1).
When protection is not requested, omit `options.read_only`.
With `sqlGuardedPagination: 1`, keep the SQL text, database, bound values,
client token and source expectations identical on subsequent pages.
Replace the initial page controls with the authenticated cursor.

```json
{
  "jsonrpc": "2.0",
  "method": "sql.execute",
  "id": "req-123",
  "params": {
    "sql": "SELECT * FROM users WHERE id = :id ORDER BY id",
    "params": { "id": 1 },
    "client_token": "a1b2c3d4e5f6...",
    "options": {
      "timeout_ms": 30000,
      "max_rows": 50000,
      "page": 1,
      "page_size": 100
    }
  }
}
```

- `client_token` (ou `clientToken` ou `auth`): obrigatorio quando `enableClientTokenAuthorization`
esta ativo. Token opaco (hex) criado no agente ou JWT para fallback externo.
- `options.timeout_ms` caps ODBC execution. Internal budgets also apply when
`enableSocketTimeoutByStage` is **off**: `sql.execute` establishes a 65 s total
budget and applies the remaining time and query-stage cap. The flag controls
stage-specific error mapping; it does not make an unbounded request safe.
- Single-result DB streaming honors an explicit `options.max_rows` without
  changing SQL. The first excess row sets `truncated: true` on the opening
  result. Without an explicit limit the legacy stream remains uncapped by
  the unary default. `rpc:complete` counts the transmitted rows.
- SQL integers outside ±9007199254740991 use decimal strings in both wire
  shapes to preserve precision. Parameters and request IDs are unchanged.
  Repeated labels use the first free suffix starting at `_2`, reserving
  original names. Managed metadata follows the returned keys. If filtering
  would erase a nonempty name, its original label survives.
- `options.page` e `options.page_size`: habilitam paginacao server-side para
`SELECT`/`WITH`. Ambos devem ser enviados juntos, `page_size` deve respeitar
o limite negociado de `max_rows` e a query precisa declarar `ORDER BY`
explicito.
- **Dialeto da SQL gerada (paginacao gerenciada):** o agente reescreve a query
conforme o driver configurado — **PostgreSQL** usa `LIMIT`/`OFFSET` no
envelope; **SQL Server** usa `OFFSET ... ROWS FETCH NEXT ... ROWS ONLY`;
**SQL Anywhere** usa `TOP n START AT m` (nao suporta `OFFSET`/`FETCH` do
SQL Server). Integradores (ex.: plug_server) devem enviar apenas `sql` +
`options`; nao dependem da forma literal da SQL final.
- `options.execution_mode`: controla como o agente trata a SQL. `managed`
(default) permite reescrita gerenciada para paginacao quando aplicavel.
`preserve` executa a SQL exatamente como foi enviada e nao aplica reescrita
gerenciada para paginacao. Nao pode ser combinado com `page`, `page_size`
ou `cursor`.
- `options.preserve_sql`: alias legado para `execution_mode: "preserve"`.
Managed normalization preserves original column names in a row when two
names would map to the same key. The direct multi-result path keeps original
names and whitespace, converts dates to ISO 8601 and binary cells to Base64.
It applies `max_rows` per cursor and marks truncation. Exceeding the aggregate
materialization budget, the decoded size limit or the schema limits of 32
sets and 64 items fails delivery. The statement may already have run.

- `options.multi_result`: habilita retorno explicito de multiplos result sets
e row counts em `result.result_sets` e `result.items`. Nao pode ser combinado
com paginacao nem com `params` nomeados. Com autorizacao por token ativa, cada
statement separado por `;` e avaliado isoladamente (mesmo modelo que
`sql.executeBatch`). O agente detecta multiplos statements com um scanner
leve (strings `'...'`, `"..."`, `[...]`, comentarios `--` e `/* */`), nao com
parser SQL completo: nao cobre backticks estilo MySQL, dollar-quoting
PostgreSQL (`$$`), nem delimitadores tipo `GO` (SQL Server).
- Named parameters are a map bound through `odbc_fast`'s named-parameter parser.
There is no published five-parameter count gate in the current schemas or agent
validators; the old five-parameter limit was obsolete. Driver and payload limits
still apply, and missing bindings are refused.
- `params.database`: override opcional do banco alvo para a request atual.
Quando `payload.database` estiver presente na politica resolvida do token,
este campo passa a ser obrigatorio e deve coincidir com o valor configurado
apos normalizacao simples (`trim` + case-insensitive).
- `idempotency_key`: deduplicacao **por metodo RPC**. O agente persiste o cache
  como `{method}:{idempotency_key.trim()}` (ex.: `sql.execute:minha-chave`), de
  modo que a mesma string em **outro** `method` nao reutiliza entrada de cache.
  Isso e independente de `request.id` (correlacao JSON-RPC 2.0 no envelope da
  resposta) e de `meta.request_id` (rastreio operacional no `meta` da resposta).
  No bridge do `plug_server`, `command.id` repetido tambem passa por replay guard;
  `idempotency_key` nao substitui `command.id` e deve ser usada para deduplicacao
  de negocio/execucao quando aplicavel.
- Reuso no **mesmo** `method` com `params` diferentes: rejeitado com `invalid_params`
  (fingerprint mismatch).
- Com `enableSocketIdempotency` ativo, o cache fica em SQLite local (tabela
  `rpc_idempotency_cache_table`) com TTL por entrada (padrao 300 s; env
  `RPC_IDEMPOTENCY_CACHE_TTL_SECONDS`, limitado entre 60 s e 24 h) e LRU
  (limite tipico 8192 entradas; eviction por `updated_at`); purge best-effort de
  expirados no bootstrap, depois em intervalo fixo durante a execucao do app
  (padrao 15 minutos, `ConnectionConstants.rpcIdempotencyExpiredPurgeInterval`;
  o timer e cancelado em `shutdownApp` antes do fechamento do Drift); linhas
  expiradas tambem sao removidas em leituras.
- Cache de decisoes de autorizacao SQL e cache de politica de token (em memoria)
usam LRU com limite de entradas (padrao 8192 e 2048; configuravel via
`AUTH_DECISION_CACHE_MAX_ENTRIES` e `AUTH_POLICY_CACHE_MAX_ENTRIES` no `.env`)
alem de TTL por entrada. Invalidacao apos alterar token afeta apenas o hash da
credencial afetada quando o segredo e resolvido; caso contrario o agente faz
flush completo desses caches. Contadores de evento no `MetricsCollector`:
`auth_decision_cache_hit`, `auth_decision_cache_miss`, `auth_policy_cache_hit`,
`auth_policy_cache_miss`. Resolucao concorrente da mesma credencial usa
**single-flight**: uma unica consulta SQLite/JWKS e compartilhada entre os
chamadores. Revogacao, rotacao ou alteracao de politica invalida cache e a
resolucao pendente; um resultado antigo nao pode repopular a politica.
Para `sql.execute`, contadores de caminho de resposta:
`rpc_sql_execute_streaming_chunks_response`, `rpc_sql_execute_streaming_from_db_response`,
`rpc_sql_execute_auto_streaming_from_db_response`,
`rpc_sql_execute_prefer_db_streaming_response`,
`rpc_sql_execute_allowlist_db_streaming_response`,
`rpc_sql_execute_materialized_response`, `rpc_stream_terminal_complete_emitted`,
`rpc_stream_terminal_complete_failed`, `rpc_response_ack_retry`,
`rpc_response_ack_fallback_without_ack`.
- Requests paginadas seguem o caminho request/response tradicional; nao usam
streaming direto do banco mesmo quando `enableSocketStreamingFromDb` estiver ativo.
- `options.cursor`: token opaco de continuacao retornado em
`result.pagination.next_cursor`. Quando presente, nao deve ser combinado com
`page` ou `page_size`, e carrega fingerprint da query + chave(s) do
`ORDER BY` para continuacao keyset.

Na navegação por número de página, mantenha o SQL, os parâmetros e o tamanho
efetivo retornado em `result.pagination.page_size`. Avance quando
`has_next_page` for verdadeiro. Para voltar, use a página anterior quando
`has_previous_page` for verdadeiro. Ao trocar o filtro, envie os novos
parâmetros com `options.page: 1` e `options.page_size`, sem reaproveitar o
cursor anterior. Para consultas com CTE, veja as
[regras de ordenação por alias](sql_operations.md#managed-pagination-output-aliases).

Cursor decoding accepts legacy v1 offset tokens and complete v2 keyset tokens.
Malformed field types, unsupported versions, nonpositive page sizes/pages,
negative offsets and incomplete v2 ordering/key values are rejected before SQL
preparation; malformed v2 tokens never fall back to offset pagination.
Invalid explicit page options are rejected rather than treated as absent.
Pagination bounds must leave room for look-ahead and end-offset arithmetic in
native signed 64-bit integers; overflowing offsets are rejected before SQL.
Independent page requests do not provide snapshot isolation from concurrent
writes; callers must use a unique ordering for reliable keyset continuation.

Exemplo de continuacao por cursor:

```json
{
  "jsonrpc": "2.0",
  "method": "sql.execute",
  "id": "req-124",
  "params": {
    "sql": "SELECT * FROM users ORDER BY id",
    "options": {
      "cursor": "eyJ2IjoyLCJwYWdlIjoyLCJwYWdlX3NpemUiOjEwMCwicXVlcnlfaGFzaCI6Ii4uLiIsIm9yZGVyX2J5IjpbeyJleHByZXNzaW9uIjoiaWQiLCJsb29rdXBfa2V5IjoiaWQiLCJkZXNjZW5kaW5nIjpmYWxzZX1dLCJsYXN0X3Jvd192YWx1ZXMiOlsxMDBdfQ"
    }
  }
}
```

Exemplo de passthrough sem reescrita:

```json
{
  "jsonrpc": "2.0",
  "method": "sql.execute",
  "id": "req-125",
  "params": {
    "sql": "SELECT * FROM users LIMIT 10",
    "options": {
      "execution_mode": "preserve"
    }
  }
}
```

Com extensao v2.1 (quando `enableSocketApiVersionMeta` ativo):

```json
{
  "jsonrpc": "2.0",
  "method": "sql.execute",
  "id": "req-123",
  "params": { "sql": "SELECT 1", "params": {} },
  "api_version": "2.11.2",
  "meta": {
    "trace_id": "t-abc",
    "request_id": "req-123",
    "agent_id": "agent-01",
    "timestamp": "2026-03-12T10:00:00Z"
  }
}
```

### Response de sucesso

```json
{
  "jsonrpc": "2.0",
  "id": "req-123",
  "result": {
    "execution_id": "exec-456",
    "started_at": "2026-03-12T10:00:00Z",
    "finished_at": "2026-03-12T10:00:01Z",
    "sql_handling_mode": "managed",
    "max_rows_handling": "response_truncation",
    "rows": [],
    "row_count": 0,
    "affected_rows": 0,
    "column_metadata": [],
    "multi_result": true,
    "result_set_count": 2,
    "item_count": 3,
    "result_sets": [
      {
        "index": 0,
        "rows": [{ "id": 1, "name": "Alice" }],
        "row_count": 1,
        "column_metadata": [{ "name": "id" }, { "name": "name" }]
      },
      {
        "index": 1,
        "rows": [{ "orders_count": 2 }],
        "row_count": 1,
        "column_metadata": [{ "name": "orders_count" }]
      }
    ],
    "items": [
      {
        "type": "result_set",
        "index": 0,
        "result_set_index": 0,
        "rows": [{ "id": 1, "name": "Alice" }],
        "row_count": 1
      },
      {
        "type": "row_count",
        "index": 1,
        "affected_rows": 1
      },
      {
        "type": "result_set",
        "index": 2,
        "result_set_index": 1,
        "rows": [{ "orders_count": 2 }],
        "row_count": 1
      }
    ]
  }
}
```

- `pagination` e retornado apenas quando a request inclui
`options.page` + `options.page_size` ou `options.cursor`.
- Requests com `options.execution_mode: "preserve"` nao recebem
`result.pagination`, porque o agente nao gerencia a SQL nem o
cursor/paginacao do comando.
- `result.sql_handling_mode` expone o modo efetivamente usado (`managed` ou
`preserve`).
- `result.max_rows_handling` informa a politica ativa para `max_rows`.
No estado atual, o valor e `response_truncation`.
- `result.effective_max_rows` expoe o limite efetivo de linhas aplicado apos a
negociacao (min entre o solicitado e o limite do transporte). Facilita debug
e suporte.
- `result_sets` e `items` aparecem apenas quando a execucao retorna multiplos
result sets ou row counts no mesmo comando.
- Quando `item_count` ou `result_set_count` estao presentes, devem coincidir com
o comprimento de `items` e de `result_sets`, respetivamente (validacao
outbound no agente).
- `current_cursor` e `next_cursor` podem aparecer quando o fluxo de
continuacao por cursor estiver em uso.
- `next_cursor` e gerado a partir da ultima linha retornada e pressupoe
`ORDER BY` deterministico; para resultados estaveis, a ordenacao deve ser
unica no conjunto consultado.

### Response de erro

```json
{
  "jsonrpc": "2.0",
  "id": "req-123",
  "error": {
    "code": -32102,
    "message": "SQL execution failed",
    "data": {
      "reason": "sql_execution_failed",
      "category": "sql",
      "retryable": false,
      "user_message": "Nao foi possivel executar a consulta.",
      "technical_message": "Database driver returned an execution error.",
      "correlation_id": "corr-req-123",
      "timestamp": "2026-03-12T10:00:01Z"
    }
  }
}
```

Com extensao v2.1 (quando `enableSocketApiVersionMeta` ativo):

```json
{
  "jsonrpc": "2.0",
  "id": "req-123",
  "error": {
    "code": -32102,
    "message": "SQL execution failed",
    "data": {
      "reason": "sql_execution_failed",
      "category": "sql",
      "retryable": false,
      "user_message": "Nao foi possivel executar a consulta.",
      "technical_message": "Database driver returned an execution error.",
      "correlation_id": "corr-req-123",
      "timestamp": "2026-03-12T10:00:01Z"
    }
  },
  "api_version": "2.11.2",
  "meta": {
    "agent_id": "agent-01",
    "request_id": "req-123",
    "timestamp": "2026-03-12T10:00:01Z"
  }
}
```

## Batch (implementado)

### Protected SQL batch variants

For the opt-in journaled forms of `sql.executeBatch` and `sql.bulkInsert`,
see [Protected batch v1](sql_operations.md#protected-batch-v1). They require
a single request, a bound operation plan and a durable receipt. The examples
below use the legacy command and native bulk formats.

### Request (`sql.executeBatch`)

```json
{
  "jsonrpc": "2.0",
  "method": "sql.executeBatch",
  "id": "batch-001",
  "params": {
    "commands": [
      { "sql": "SELECT * FROM users", "execution_order": 2 },
      { "sql": "SELECT COUNT(*) AS total FROM orders", "execution_order": 1 }
    ],
    "client_token": "a1b2c3d4e5f6...",
    "options": {
      "timeout_ms": 30000,
      "max_rows": 50000,
      "transaction": false
    }
  }
}
```

- `client_token` (ou `clientToken` ou `auth`): obrigatorio quando `enableClientTokenAuthorization`
esta ativo.
- `options.timeout_ms` caps ODBC execution together with the remaining batch
budget. The handler establishes a 45 s total budget and a 35 s execution-stage
cap independently of `enableSocketTimeoutByStage`. Sequential nontransactional
commands consume the remaining shared budget.
- `commands[*].execution_order` e opcional (inteiro `>= 0`).
- Quando `execution_order` nao e enviado, o comando segue a ordem da lista
recebida (comportamento atual).
- Quando o batch mistura comandos com e sem `execution_order`, os comandos com
`execution_order` sao executados primeiro (ordem crescente), e os sem ordem
explicita sao executados depois, mantendo a ordem original da lista.
- Quando ha empate de `execution_order`, o desempate usa a ordem original da
lista.
- `result.items[*].index` continua representando o indice original do comando
no array `commands`.
- Cada `commands[*].sql` deve conter **exatamente um statement SQL de topo**.
Para scripts com multiplos statements/result sets na mesma execucao, use
`sql.execute` com `options.multi_result: true`.
- Named parameter binding follows the same rules as `sql.execute`; no fixed five-parameter cap is enforced.
- `params.database`: override opcional do banco alvo para o batch atual.
Quando `payload.database` estiver presente na politica resolvida do token,
este campo passa a ser obrigatorio e deve coincidir com o valor configurado
apos normalizacao simples (`trim` + case-insensitive).
- `idempotency_key`: deduplicacao **por metodo RPC**. O agente persiste o cache
  como `{method}:{idempotency_key.trim()}` (ex.: `sql.execute:minha-chave`), de
  modo que a mesma string em **outro** `method` nao reutiliza entrada de cache.
  Isso e independente de `request.id` (correlacao JSON-RPC 2.0 no envelope da
  resposta) e de `meta.request_id` (rastreio operacional no `meta` da resposta).
- Reuso no **mesmo** `method` com `params` diferentes: rejeitado com `invalid_params`
  (fingerprint mismatch).
- Com `enableSocketIdempotency` ativo, o cache fica em SQLite local (tabela
  `rpc_idempotency_cache_table`) com TTL por entrada (padrao 300 s; env
  `RPC_IDEMPOTENCY_CACHE_TTL_SECONDS`, limitado entre 60 s e 24 h) e LRU
  (limite tipico 8192 entradas; eviction por `updated_at`); purge best-effort de
  expirados no bootstrap, depois em intervalo fixo durante a execucao do app
  (padrao 15 minutos, `ConnectionConstants.rpcIdempotencyExpiredPurgeInterval`;
  o timer e cancelado em `shutdownApp` antes do fechamento do Drift); linhas
  expiradas tambem sao removidas em leituras.

### Response de batch (exemplo)

```json
{
  "jsonrpc": "2.0",
  "id": "batch-001",
  "result": {
    "execution_id": "batch-789",
    "started_at": "2026-03-12T10:00:00Z",
    "finished_at": "2026-03-12T10:00:02Z",
    "items": [
      { "index": 0, "ok": true, "rows": [], "row_count": 0 },
      { "index": 1, "ok": true, "rows": [{ "total": 0 }], "row_count": 1 }
    ],
    "total_commands": 2,
    "successful_commands": 2,
    "failed_commands": 0
  }
}
```

## Bulk insert nativo (implementado)

### Request (`sql.bulkInsert`)

```json
{
  "jsonrpc": "2.0",
  "method": "sql.bulkInsert",
  "id": "bulk-001",
  "params": {
    "table": "sales.orders",
    "columns": [
      { "name": "id", "type": "i32" },
      { "name": "code", "type": "text", "max_len": 40 },
      { "name": "created_at", "type": "timestamp" }
    ],
    "rows": [
      [1, "A001", "2026-05-14T10:00:00Z"],
      [2, "A002", "2026-05-14T10:00:01Z"]
    ],
    "options": {
      "timeout_ms": 30000
    }
  }
}
```

- Usa o bulk insert nativo do `odbc_fast`, indicado para cargas grandes que
  seriam ineficientes como milhares de comandos em `sql.executeBatch`.
- Chunked `executeDirect` is **atomic** (begin/commit). Parallel/BCP are
  **not** used when atomicity is required. A parallel/BCP failure is a
  `Failure` and may leave partial writes; callers should inspect the table
  before retrying.
- `table` e `columns[*].name` aceitam caminhos simples de identificador
  (`tabela` ou `schema.tabela`); nomes com quoting especial devem continuar no
  caminho SQL tradicional ate haver contrato explicito para quoting.
- `columns[*].type`: `i32`, `i64`, `text`, `decimal`, `binary`, `timestamp`.
- `rows.length` respeita o limite negociado `max_rows`.
- Autorizacao por `client_token` usa um SQL representativo
  `INSERT INTO <table> (...) VALUES (...)`, preservando a mesma politica por
  tabela do restante do protocolo.

### Response (`sql.bulkInsert`)

```json
{
  "jsonrpc": "2.0",
  "id": "bulk-001",
  "result": {
    "execution_id": "bulk-789",
    "started_at": "2026-05-14T10:00:00Z",
    "finished_at": "2026-05-14T10:00:01Z",
    "table": "sales.orders",
    "row_count": 2,
    "inserted_rows": 2
  }
}
```

- **Ordem do array em batch JSON-RPC:** o agente monta o array de respostas na
ordem crescente do indice do request no batch (mesma ordem de iteracao do
processamento). Notifications nao geram entrada; correlacione cada resposta
pelo `id` JSON-RPC.

## Source discovery and structural inspection

These methods are registered by
[bootstrap_dependency_registrar_rpc.dart](../../lib/bootstrap/bootstrap_dependency_registrar_rpc.dart)
in addition to the default handler registry. Both require a non-null JSON-RPC
ID and a live token bound to the agent and requested database, even when legacy
SQL authorization is disabled. Their closed params accept `client_token`, not
`clientToken`/`auth`. Schemas make the token property optional, but the transport
extracts it from params and the handlers require it; clients must supply it.

| Method | Negotiation | Params and result |
| --- | --- | --- |
| `sql.describeSource` | `sourceDiscovery: 1` | `contractVersion: 1`, `database`, `client_token`; returns database, dialect, identity hash/kind, engine version and verification time. |
| `sql.describeSchema` | `sourceSchema: 1`, `sourceIdentity: 1` | `contractVersion: 1`, `database`, `client_token`, `expectedSource`, `resources`, `offset`, `pageSize`; returns identity, resource observations and `metadataPage`. |

Send explicit integer `offset` (starting at 0) and `pageSize` (1..4): both the
published schema and domain reader require them without defaults. Resource scope is
1..16 unique entries with explicit schema/name/type; offset must be inside that
scope. Metadata pagination is independent of SQL row pagination. Missing metadata
is not proof that a resource or constraint does not exist.

Current dialects are `postgres`, `mssql` and `sybase` in the published schemas
and runtime. `firebird` is rejected; earlier evidence is historical only. SQL Anywhere source identity requires a DBA-provisioned marker;
queries never create or repair it. SQL Anywhere **16** can report constraint
status from scoped public-catalog evidence; unsupported or incomplete evidence
remains `unknown`. See [source discovery](source_discovery.md) and
[SQL Anywhere constraint proof](sql_operations.md#sql-anywhere-16-constraint-proof).

### Verified SELECTs

`sql.execute.params.expectedSource` contains `{version: 1, dialect, identityHash}`
and requires `sourceIdentity: 1`, a database and live token. It forbids
`multi_result`, `idempotency_key` and explicit `prefer_db_streaming: true`.
The verified path uses one dedicated connection, checks identity before/after
SELECT and does not reconnect/retry or stream from the database. Its 16 MiB
materialization ceiling does not override a smaller negotiated frame limit.

`expectedStructure` additionally requires `expectedSource` and `sourceSchema: 1`;
constraint expectations require `sourceConstraints: 1`. Structure/identity
mismatch discards the result. Managed pagination must use verified output names
and unambiguous projection mappings; the hub does not rewrite business SQL.
Detailed shapes and narrow grammar belong to [source discovery](source_discovery.md)
and [SQL operations](sql_operations.md#managed-pagination-output-aliases).

SQL null cells, required nullable source metadata and
`directlyAffectedRows: null` are significant values, not omitted fields. Binary
column metadata distinguishes ODBC-native codes from `odbc_fast` discriminants
using `type_system`; unknown types do not authorize binary delivery.

## Durable SQL operations

`sql.operation.execute`, `sql.operation.get` and `sql.operation.cancel` share
[SqlOperationRpcHandler](../../lib/application/rpc/sql_operation_rpc_handler.dart).
They require non-null IDs, live database-bound credentials and negotiated
`sqlOperations` v1; the live `enableSqlOperations` flag defaults **off** and is
rechecked per call. `ENABLE_SQL_OPERATIONS=true` seeds an unset preference only.
Reconnect after changing the flag to refresh the capability snapshot.

All three take `contractVersion: 1`, `operationId` (UUID), `fingerprint` and
`sourcePhysicalId` (64 lowercase hex characters), `database` and a token alias.
Aliases may not conflict. `expectedSource` is optional in the v1 wire shape but
requires `sourceIdentity: 1` when supplied; the verified MCP flow requires it.

`execute` additionally requires `steps`, `maxAffectedRows` and `timeoutMs`.
The effective negotiated ceilings are 32 steps, 100000 directly affected rows
and 300000 ms. The strict reader also caps the plan at 2 MiB UTF-8 and each SQL
statement at 1 MiB. The plan cap measures `jsonEncode(params)`, including credential
aliases, in UTF-8 bytes; schema `maxLength` counts characters and cannot replace
this check. Internal metadata/count queries consume the native statement budget. Plans require at least one write, explicit row bounds and typed values
or references to outputs of preceding steps. These semantic checks go beyond
JSON Schema. Use the [operation guide](sql_operations.md) for the supported SQL
subset, authorization, journal lifecycle and uncertain-result reconciliation.

Optional `expectedStructure` on `execute` requires `expectedSource`, negotiated
`sqlOperations.structureGuard: 1`, `sourceSchema: 1`, `sourceIdentity: 1`, and
`sourceConstraints: 1` when constraints are included. Checks execute on the same
connection before beginning the write transaction. The content hash is computed
locally; clients cannot replace it with the supplied fingerprint.

All three methods return journal metadata, not business row sets:
`operationId`, `fingerprint`, `executionId`, `state`, `directlyAffectedRows` and
`updatedAt`. `completedAt` appears for terminal records; it does not prove commit.
Wire states are `executando`, `cancelamento_solicitado`, `concluida`,
`rollback_confirmado`, `resultado_desconhecido`, `cancelada`. Optional `failureCode`
is a safe durable category on failure terminal states; old records can omit it.
`get` and `cancel` keep the exact original identity/fingerprint/source binding.

Cancellation acceptance is not rollback. An unknown outcome must never trigger
another `execute`, a new operation ID or a fallback to `sql.executeBatch`.
Use `get` and authorized reconciliation. The operation journal is distinct from
the optional legacy RPC idempotency cache and from transport replay windows.

## Catalogo de Erros

### JSON-RPC padrao

- `-32700`: Parse error
- `-32600`: Invalid request
- `-32601`: Method not found
- `-32602`: Invalid params
- `-32603`: Internal error

### Transporte

- `-32001`: Authentication failed
- `-32002`: Unauthorized
- `-32008`: Timeout
- `-32009`: Invalid payload
- `-32010`: Decoding failed
- `-32011`: Compression failed
- `-32012`: Network error
- `-32013`: Rate limit exceeded
- `-32014`: Replay detected
- `-32015`: Agent actions temporarily unavailable (starting, draining, maintenance, degraded runner)

### Dominio acoes (MVP 3 — codigos compartilhados + `category: action`)

No MVP, falhas de `agent.action.*` **nao** usam faixa numerica propria. O agente reutiliza
codigos de transporte/autorizacao/validacao ja existentes e distingue o dominio por:

- `error.data.category`: `action`
- `error.data.reason`: identificador estavel (`agent_action_permission_denied`,
  `agent_actions_remote_disabled`, `remote_idempotency_required`, codigos de
  `AgentActionFailureCode`, etc.)
- `error.data.failure_code`: codigo tipado do dominio quando a falha veio de use case

Faixa **reservada** para codigos dedicados futuros: `-32299` .. `-32200` (sem uso no MVP;
nao colide com SQL `-321xx`). Quando um codigo dedicado for introduzido, sera documentado
com bump de versao de protocolo.

| Codigo RPC tipico | Cenario agente | `reason` exemplo |
| --- | --- | --- |
| `-32602` | params/schema | `remote_idempotency_required`, `remote_context_not_supported` |
| `-32001` | token ausente/invalido | `missing_client_token` |
| `-32002` | gate remoto ou policy | `agent_actions_remote_disabled`, `agent_action_permission_denied` |
| `-32013` | rate limit remoto | `agent_action_remote_rate_limited` |
| `-32015` | subsistema indisponivel | `agent_actions_draining`, `agent_actions_maintenance_mode`, `queue_disposed` |
| `-32109` | execucao de acao nao encontrada | `execution_not_found` (reuso do codigo SQL) |

### Dominio SQL

- `-32101`: SQL validation failed
- `-32102`: SQL execution failed
- `-32103`: Transaction failed
- `-32104`: Connection pool exhausted
- `-32105`: Result too large
- `-32106`: Database connection failed
- `-32107`: Query timeout
- `-32108`: Invalid database config
- `-32109`: Execution not found (sql.cancel)
- `-32110`: Execution cancelled

## Erros acionaveis para clientes


| Codigo   | Cenario comum                                                                                      | Acao recomendada no cliente                                                                         |
| -------- | -------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------- |
| `-32700` | JSON malformado                                                                                    | corrigir serializacao JSON e reenviar                                                               |
| `-32600` | request invalida                                                                                   | validar contrato antes de enviar                                                                    |
| `-32601` | metodo inexistente                                                                                 | ajustar nome do metodo para um suportado                                                            |
| `-32602` | parametros invalidos                                                                               | corrigir payload antes de reenviar                                                                  |
| `-32603` | Internal error | Diagnose first; do not infer a safe replay of a write from this code. |
| `-32001` | falha de autenticacao ou token ausente                                                             | incluir `client_token` em params ou renovar credencial                                              |
| `-32002` | sem permissao (token revogado, nao encontrado, ou negado)                                          | ocultar acao na UI e orientar contato com admin                                                     |
| `-32008` | Timeout | Determine whether execution began; reconcile uncertain writes before any retry. |
| `-32009` | payload invalido                                                                                   | validar schema e encoding antes do envio                                                            |
| `-32010` | falha de decode                                                                                    | verificar content-type/encoding e compatibilidade                                                   |
| `-32011` | falha de compressao                                                                                | Sem reenvio automático: só corrigir compressão após comprovar recusa anterior ao dispatch; caso contrário, reconciliar a execução original.                                                 |
| `-32012` | Network error | Reconnect transport; do not automatically resend an uncertain write. |
| `-32013` | Window, concurrent-handler or outstanding-response admission limit | Use `reason` to choose time backoff (`rate_window_exceeded`), reduced parallelism (`concurrent_handlers_exceeded`), or output draining (`outbound_response_capacity_exceeded`). |
| `-32014` | Duplicate request/replay | Reconcile the original call; a new RPC ID is not evidence that repeating its side effects is safe. |


### Formato de erro

O objeto `error.data` segue um formato estruturado para UX e troubleshooting:

- `reason`: identificador estavel do motivo do erro
- `category`: classe do erro para automacao e roteamento
- `retryable`: indica se retry automatico faz sentido
- `user_message`: mensagem amigavel para exibicao
- `technical_message`: detalhe tecnico para logs e suporte
- `correlation_id`: identificador para correlacionar logs
- `timestamp`: instante UTC da falha
- `corrective_action`: token opcional e seguro com orientacao corretiva quando o
  erro vier do subsistema de acoes e ainda nao existir `execution` persistida

## Metodo `sql.cancel` (via feature flag)

Quando `enableSocketCancelMethod` esta ativo, o metodo `sql.cancel` permite
cancelar uma execucao em streaming ativa ou uma execucao ODBC materializada
ainda registrada no abort in-flight (nao-streaming).

### Request

```json
{
  "jsonrpc": "2.0",
  "method": "sql.cancel",
  "id": "req-cancel",
  "params": {
    "execution_id": "exec-123",
    "request_id": "req-1"
  }
}
```

Pelo menos um de `execution_id` ou `request_id` e obrigatorio.

Quando `enableClientTokenAuthorization` esta ativo, o cancelamento pode incluir
`client_token` (ou aliases `clientToken` / `auth`) com as mesmas regras de schema
que `sql.execute`. Para qualquer execucao SQL ativa rastreada (streaming,
materializada ou aguardando ODBC), `sql.cancel` deve reapresentar **o mesmo
token**; caso contrario o agente rejeita o pedido antes de sinalizar
cancelamento cooperativo ou ODBC.

### Propriedade do token (token ownership)

O runtime associa cada execucao SQL rastreada ao hash SHA-256 da credencial que
iniciou a request. O segredo nao permanece no estado da execucao. Um peer do
hub que nao possua a mesma credencial nao pode cancelar trabalho de outro
emissor, mesmo conhecendo `execution_id` ou `request_id`.

Com `enableClientTokenAuthorization` ativo, uma execucao sem proprietario
verificavel tambem nao pode ser cancelada via RPC; o cancelamento interno por
disconnect permanece best-effort e independente desse gate.

### Erro quando o token nao corresponde ao dono da execucao

```json
{
  "jsonrpc": "2.0",
  "id": "req-cancel-mismatch",
  "error": {
    "code": -32002,
    "message": "Unauthorized",
    "data": {
      "reason": "unauthorized",
      "category": "auth",
      "retryable": false,
      "user_message": "sql.cancel is not authorized for the active SQL request.",
      "technical_message": "sql.cancel is not authorized for the active SQL request.",
      "correlation_id": "corr-cancel-mismatch",
      "timestamp": "2026-03-12T10:00:04Z",
      "detail": "sql.cancel is not authorized for the active SQL request.",
      "subreason": "cancel_token_mismatch"
    }
  }
}
```

O dominio interno registra a causa estruturada `cancel_token_mismatch` para
correlacao em logs; o contrato publicado expõe `-32002` com `reason:
unauthorized` e `subreason` acionavel para o hub.

### Cancelamento cooperativo e tokens da fila SQL

`sql.cancel` sinaliza cancelamento cooperativo no `SqlStreamingCoordinator`
(local) e, quando aplicavel, no gateway de streaming ODBC. Execucoes que ainda
estao aguardando vaga na fila SQL (`sql_queue`) recebem um
`CancellationToken` cooperativo: timeouts de fila (`timeouts_total`,
`timeouts_after_worker_started_total` no health) cancelam esse token antes do
worker iniciar; apos o worker comecar, o ODBC pode continuar ate concluir ou
ate o driver observar o cancelamento cooperativo — o health expõe
`streaming_worker_hold_*` e `sql_queue.streaming_worker_hold_*` para medir esse
intervalo.

### Response de sucesso

```json
{
  "jsonrpc": "2.0",
  "id": "req-cancel",
  "result": {
    "cancelled": true,
    "execution_id": "exec-123",
    "request_id": "req-1"
  }
}
```

Quando o cancelamento aborta uma execucao ODBC materializada registrada
(in-flight, nao-streaming), o result inclui tambem
`"via_in_flight_abort": true`.

### Erro quando execucao nao encontrada

```json
{
  "jsonrpc": "2.0",
  "id": "req-cancel",
  "error": {
    "code": -32109,
    "message": "Execution not found",
    "data": {
      "reason": "execution_not_found",
      "category": "sql",
      "retryable": false,
      "user_message": "Execucao nao encontrada. Pode ter sido finalizada ou nunca iniciada.",
      "technical_message": "No in-flight execution found to cancel.",
      "correlation_id": "corr-cancel-req-1",
      "timestamp": "2026-03-12T10:00:03Z"
    }
  }
}
```

**Nota**: O cancelamento cobre (1) execucoes em streaming rastreadas pelo
`SqlStreamingCoordinator` e (2) execucoes ODBC materializadas ainda registradas
no abort in-flight, quando `enableSocketCancelMethod` esta ativo. O registro de
proprietario e reservado antes do dispatch e preserva somente o hash normalizado
da credencial; por isso o mesmo gate de `client_token` cobre streaming,
materializacao, batch e trabalho enfileirado. IDs desconhecidos continuam como
`-32109` / `execution_not_found`. Respostas chunked geradas apos materializacao
sem registro in-flight nao sao cancelaveis por este metodo.

Uma request SQL pode possuir varios handles ODBC, como em batch somente-leitura
paralelo. O cancelamento interno e por proprietario da request e tenta todos os
handles registrados; cancelamentos do driver continuam best-effort. Depois de
timeout, cancelamento ou handle incerto, o pool nativo entra em quarentena e o
runtime usa o caminho lease/direto ate a reciclagem segura do pool.

## Metodo `agent.getProfile`

- **Onde roda:** tratado no `RpcMethodDispatcher` como metodo de negocio normal.
- **Objetivo:** retornar os dados cadastrais atuais do agente para fluxos de
cadastro/conciliacao no servidor central, sem expor credenciais de auth ou
detalhes de conexao ODBC.
- **Params:** pode ser chamado sem `client_token` pelo hub autenticado na
sessao `/agents`. Chamadores externos podem informar `client_token` (ou aliases
`clientToken` / `auth`) para autorizacao agent-side adicional quando ativa.
`include_diagnostics: true` inclui diagnosticos ODBC; o default e `false` para
manter o sync de perfil barato.
- **Result:** inclui `agent_id`, bloco `profile`, `updated_at` e,
quando conhecido localmente, `profile_version` do catalogo no hub. Quando
`profile_version` existe, `updated_at` usa o timestamp de perfil retornado pelo
hub no ultimo sync, nao o timestamp local de persistencia de configuracao.
O bloco `odbc` so aparece quando `include_diagnostics` e `true`.
- **Erro esperado:** quando nao houver configuracao carregada, o metodo retorna
erro mapeado para o catalogo RPC padrao (via `FailureToRpcErrorMapper`).

## Metodo `agent.getHealth`

- **Onde roda:** tratado no `RpcMethodDispatcher` como metodo de negocio normal.
- **Objetivo:** retornar um snapshot operacional barato do processo do agente,
pool ODBC, fila SQL, metricas de queries e uptime para conciliacao e
observabilidade no hub.
- **Params:** aceita apenas `client_token` (ou aliases `clientToken` / `auth`)
quando a autorizacao por token esta ativa. Com auth ativa, token ausente ou
invalido segue o mesmo mapeamento de erro do fluxo SQL. Params extras sao
rejeitados pelo schema publicado.
- **Result:** objeto alinhado a
`docs/communication/schemas/rpc.result.agent-get-health.schema.json`. Campos
obrigatorios: `status`, `timestamp`, `version`, `pool`, `sql_queue`, `queries`
e `uptime_seconds`. Blocos opcionais documentados abaixo aparecem quando o
runtime os injeta.
- **Erros:** os mesmos cenarios de token invalido/ausente/revogado/nao
encontrado que o fluxo de autorizacao SQL, mapeados via
`FailureToRpcErrorMapper`.

`status` is `healthy` or `degraded`. Native circuit failures, SQL queue
saturation at 90%, unavailable secure storage, and recorded SQL queue timeouts
after worker startup can produce `degraded`.

### Bloco `secure_storage`

Availability of `flutter_secure_storage` per secret domain. When present,
the block includes `odbc_available`, `hub_auth_available`,
`client_tokens_available`, and `degraded`. When degraded, `unavailable` lists affected domains (`odbc`,
`hub_auth`, `client_tokens`) and can also include `runtime_probe` for a failed
canary write/read/delete check. Optional `runtime_probe_ok`, `last_probe_at`
and `last_probe_error` describe the latest probe. These are technical support
diagnostics; `last_probe_error` is not a user-facing message. The snapshot
sets `status` to `degraded` when `secure_storage.degraded` is true.

The optional `legacy_database_migration` block exposes `last_failure` when
the runtime has recorded a failure migrating the legacy local SQLite database.

### Bloco `global_storage`

Diagnostico do diretorio compartilhado em ProgramData para acesso multi-usuario:
`app_directory_path`, `acl_marker_present`, `acl_normalized_at`,
`acl_marker_outcome` e `acl_last_outcome`.

### Bloco `streaming`

Closed schema (`additionalProperties: false`) aligned with
`StreamingHealthSectionBuilder`: effective flags
(`enabled`, `gateway_available`, `db_streaming_flag_enabled`,
`chunk_streaming_flag_enabled`, `auto_db_streaming_policy_enabled`), response
routing counters (`from_db_responses_total`,
`auto_from_db_responses_total`, `prefer_from_db_responses_total`,
`allowlist_from_db_responses_total`, `from_db_skip_total`,
`from_db_skip_reasons`, `chunked_materialized_responses_total`,
`materialized_responses_total`), active streams, direct-limiter saturation
(`direct_limiter_*`), cancellations (`cancel_requests_total`,
`backpressure_cancels_total`), and native paths (`batched_path_total`,
`single_chunk_path_total`, `native_batched_path_observable`,
`native_path_inference`). Streaming worker hold times:
`worker_hold_avg_ms`, `worker_hold_p95_ms`, `worker_hold_max_recent_ms`,
`worker_hold_sample_count`.

### Bloco `direct_connections`

Limiter de conexoes ODBC diretas para streaming/fallback: ocupacao
(`active_count`, `max_concurrent`, `effective_cap`, `is_saturated`),
override (`override_requested`, `override_exceeds_pool`, `capacity_strategy`,
`pool_size_reference`), totais (`opened_total`, `closed_total`,
`acquire_timeouts_total`), amostras de espera (`wait_avg_ms`, `wait_p95_ms`,
`wait_p99_ms`, `wait_sample_count`) e `by_operation_class` (contagem por classe
de operacao).

### Bloco `sql_queue`

Schema fechado (`additionalProperties: false`) com `oneOf` para fila inativa ou
ativa. Quando a fila esta desabilitada: `{ "enabled": false }`. Quando ativa,
inclui
tamanho atual/maximo, workers por tipo (`active_*` / `max_*` para batch, long
query, streaming e non-query), `enqueue_timeout_seconds`, rejeicoes e timeouts
(`rejections_total`, `timeouts_total`, `timeouts_after_worker_started_total`),
tempos de espera na fila (`avg_wait_time_ms`, `p95_wait_time_ms`,
`max_recent_wait_time_ms`), espera no pool (`pool_wait_avg_time_ms`,
`pool_wait_p95_time_ms`, `pool_wait_timeouts_total`), tempos de conexao/execucao
(`connect_avg_time_ms`, `sql_execution_avg_time_ms`), saturacao
(`saturation_70_total`, `saturation_90_total`, `workers_equal_pool_total`) e
retencao de worker em streaming na fila (`streaming_worker_hold_*`).

### Bloco `prepared`

Cache de prepared statements: `reuse_total`, `cache_hit_total`,
`cache_miss_total`, `prepare_avg_ms`, `prepare_p95_ms`.

### Bloco `timeouts`

Guarded reads and descriptions use the SQL budget. A deadline cannot trigger
a second execution. A timed-out native call keeps its lease until cleanup.

Agregados de timeout e cancelamento por timeout: `sql_total`, `pool_total`,
`cancel_success_total`, `cancel_failure_total`.

### Bloco `diagnostics`

Razoes recentes de diagnostico ODBC/SQL: `top_recent_reasons` (mapa contagem) e
`recent_reasons` (lista ordenada).

Eventos ODBC recentes usam somente codigos estaveis, classe de comando e
duracao. O snapshot e os logs nao incluem SQL, parametros, connection strings,
IDs nativos ou mensagens brutas do driver. Diagnosticos de pool podem indicar
quarentena/reciclagem, e streaming pode indicar capacidade limitada de limpeza;
both can be transient, but safe execution retry still depends on the outcome of the original operation.

### Bloco `sql_execution_by_mode`

Mapa de modos de gateway (por exemplo `pooled`, `native_compatible`, `direct`,
`direct_non_query`, caminhos de batch) para amostras de tempo
(`avg_time_ms`, `p95_time_ms`, `p99_time_ms`, `max_recent_time_ms`,
`sample_count`, `ops_per_second`).

### Bloco `batch`

Paralelismo de batch somente-leitura, caminhos transacionais, recomendacao de
`sql.bulkInsert` (`bulk_insert_recommended_total`, `bulk_insert_routed_total`)
e amostras de espera global de paralelismo (`parallel_global_wait_*`).

### Bloco `agent_actions`

Seguro para o Hub: feature flags efetivas, estado operacional do subsistema,
tipos suportados/indisponiveis, contadores de fila/execucao/RPC remoto,
retencao e scheduler.

## Metodos `agent.action.*`

A descricao detalhada dos metodos `agent.action.run`, `validateRun`,
`getExecution` e `cancel`, alem dos metadados de policy de client token e da
auditoria remota append-only, foi extraida para
[socket_agent_actions.md](socket_agent_actions.md). O conteudo e parte do
contrato canonico publicado.

## Metodo `client_token.getPolicy`

- **Onde roda:** tratado no `RpcMethodDispatcher` como metodo de negocio normal.
- **Objetivo:** retornar a **politica de autorizacao** ja resolvida para o token
apresentado (mesmo pipeline que valida `sql.execute`: store local por hash,
cache, JWT/JWKS quando aplicavel, revogacao em sessao). Serve para introspecao
no hub (permissao por recurso, flags `all_tables` / `all_views`,
`global_permissions`, `all_permissions` legado derivado, regras `allow`/`deny`,
`payload` livre), sem executar SQL.
- **Params:** aceita apenas `client_token` (ou aliases `clientToken` / `auth`),
com as mesmas regras de schema que `agent.getProfile`. Quando
`enableClientTokenAuthorization` esta **desligado**, o metodo responde com erro
de parametros (`-32602`) com `reason` `client_token_authorization_disabled`.
Quando `enableClientTokenPolicyIntrospection` esta **desligado** (default
**true**), responde `-32602` com `reason` `client_token_introspection_disabled`.
- **Rate limit:** por escopo `agent_id` + hash do credential (mesmo minuto UTC);
limite configuravel por env `CLIENT_TOKEN_GET_POLICY_MAX_PER_MINUTE` (default
**1200**; **0** = sem limite). Para limitar crescimento do mapa interno com
muitos tokens distintos no mesmo minuto, use `CLIENT_TOKEN_GET_POLICY_MAX_SCOPE_KEYS`
(default **8192**; **0** = sem teto por quantidade de escopos). Excesso de
chamadas retorna `-32013` com `reason` `client_token_get_policy_rate_limited`
e, em `error.data`, `retry_after_ms` (milissegundos ate o proximo minuto UTC)
e `reset_at` (ISO 8601 do fim da janela).
- **Result:** objeto alinhado a `ClientTokenPolicy` (`client_id`, `agent_id`
opcional, `payload` com chaves sensiveis redigidas como `[REDACTED]`,
`all_tables`, `all_views`, `global_permissions`, `all_permissions`,
`is_revoked`, `rules` com `resource_type`, `resource`, `effect`, `read`,
`insert` (opcional), `update`, `delete`, `ddl`). Campos opcionais quando disponiveis: `token_id`
(id do registro local ou `jti` do JWT), `issued_at`, `updated_at` (ISO 8601).
`payload.database`, quando presente, oficializa uma restricao extra para
`sql.execute` e `sql.executeBatch`: a request deve informar o mesmo `database`.
**Nao** inclui o segredo do token nem `token_value`.
- **Diferenca vs `agent.getProfile`:** este metodo descreve **permissao do
token**; `agent.getProfile` descreve **cadastro do agente** em configuracao
local.
- **Diferenca vs `sql.execute`:** nao executa consulta no banco; apenas resolve e
devolve politica.
- **Erros:** os mesmos cenarios de token invalido/ausente/revogado/nao encontrado
que o fluxo de autorizacao SQL, mapeados via `FailureToRpcErrorMapper`
(por exemplo `-32001` autenticacao, `-32002` autorizacao com `reason` em
`error.data`).
- **Transporte:** com auth e introspecao ativos, o cliente de transporte registra
as decisoes para `sql.`* e `agent.action.`*. Somente `token_revoked` solicita
um refresh/reconexao por sessao; `authentication_failed` de client token e
registrado sem renovar a credencial do hub.
- **Observabilidade:** contadores `rpc_client_token_get_policy_`* no
`MetricsCollector` (sucesso, falha de resolucao agregada, falhas por tipo de
`Failure`, rate limit).

## Metodo `rpc.discover`

- **Onde roda:** despachado por `RpcMethodDispatcher` via `RpcDiscoverRpcHandler`;
nao passa por `sql.execute` nem exige `client_token`.
- **Resultado:** corpo do documento OpenRPC publicado (`docs/communication/openrpc.json`),
carregado por `OpenRpcDocumentLoader` (asset em runtime, fallback para disco em
`<cwd>/docs/communication/openrpc.json`). Se nenhuma fonte estiver disponivel, o
loader lanca `OpenRpcDocumentLoadException`; nao ha documento OpenRPC minimo
embutido.
- **Availability:** the document is not filtered by feature flags, token policy
or negotiated capabilities. Inspect those gates separately before dispatch.
- **Batch:** cada item de batch com `method: "rpc.discover"` e processado pelo
dispatcher como qualquer outro metodo RPC.
- **Notifications e contrato estrito:** com `enableSocketNotificationsContract`
ativo, um pedido **sem** `id` (notification JSON-RPC) **nao** recebe
`rpc:response` — regra geral de notifications. Para obter o OpenRPC, o hub deve
enviar `rpc.discover` com `id` definido.

## Contrato obrigatorio de erro (`error.data`)

Source/operation refusals use the standard structured error builder, retain the
original JSON-RPC ID and safe `failure_code`, and explicitly set `retryable: false`.
`correlation_id` uses `meta.request_id` when supplied, otherwise the string form
of the RPC ID (or a generated identifier when no ID exists). Unary and mixed-batch
responses pass the outgoing schemas without replacement. Native exception text
and failure context are not exposed. The earlier compact-error defect is recorded
as resolved in the [review findings](socket_communication_backlog.md#contract-review-findings-2026-10-24).
An error does not prove rollback or authorize replay of an unknown operation.

Para padronizar UX e troubleshooting, toda resposta de erro deve incluir:

- `reason`: motivo estruturado do erro (enum estavel para automacao)
- `category`: error class (`validation`, `auth`, `network`, `transport`, `sql`, `database`, `internal`, `action`)
- `retryable`: boolean indicando se retry automatico faz sentido
- `user_message`: mensagem amigavel para exibicao na UI
- `technical_message`: detalhe tecnico para log
- `correlation_id`: id para suporte cruzar logs
- `timestamp`: instante UTC no formato ISO-8601

Exemplo:

```json
{
  "jsonrpc": "2.0",
  "id": "req-123",
  "error": {
    "code": -32012,
    "message": "Network error",
    "data": {
      "reason": "socket_disconnected",
      "category": "network",
      "retryable": true,
      "user_message": "Conexao com o hub foi perdida. Tente novamente.",
      "technical_message": "Socket disconnected during rpc:request handling",
      "correlation_id": "corr-3f7d7f25",
      "timestamp": "2026-03-12T12:00:00Z"
    }
  }
}
```

## Catalogo oficial de `category` e `reason`

Os valores abaixo devem ser tratados como o conjunto oficial inicial para
implementacao. Novos valores devem ser adicionados de forma versionada.

### `category`


| Valor        | Uso                                    |
| ------------ | -------------------------------------- |
| `validation` | erro de contrato, parametro ou formato |
| `auth`       | autenticacao, autorizacao ou token     |
| `network`    | conectividade, socket, handshake       |
| `transport`  | payload, encoding, compressao, framing |
| `sql`        | validacao ou execucao SQL              |
| `database`   | conectividade/configuracao do banco    |
| `internal`   | falha interna nao categorizada         |
| `action`     | Typed agent-action domain failures; shared auth/validation/transport gates may retain their own categories. |


### `reason`


| Codigo   | `reason` recomendado                                                                                                           |
| -------- | ------------------------------------------------------------------------------------------------------------------------------ |
| `-32700` | `json_parse_error`                                                                                                             |
| `-32600` | `invalid_request` ou `protocol_not_ready`                                                                                      |
| `-32601` | `method_not_found`                                                                                                             |
| `-32602` | `invalid_params`                                                                                                               |
| `-32603` | `internal_error`                                                                                                               |
| `-32001` | `authentication_failed`, `missing_client_token` ou `invalid_signature` (falha de HMAC no `PayloadFrame` ou no envelope logico) |
| `-32002` | `unauthorized` (ex.: `token_revoked`, `token_not_found`)                                                                       |
| `-32008` | `timeout`                                                                                                                      |
| `-32009` | `invalid_payload`                                                                                                              |
| `-32010` | `decoding_failed`                                                                                                              |
| `-32011` | `compression_failed`                                                                                                           |
| `-32012` | `network_error`                                                                                                                |
| `-32013` | `rate_limited`, `rate_window_exceeded`, `concurrent_handlers_exceeded`, `outbound_response_capacity_exceeded`, `client_token_get_policy_rate_limited`, `agent_action_remote_rate_limited` |
| `-32014` | `replay_detected`                                                                                                              |
| `-32015` | Agent-action availability reasons, including `agent_actions_starting`, `agent_actions_draining`, `agent_actions_maintenance_mode` and `queue_disposed` |
| `-32101` | `sql_validation_failed`                                                                                                        |
| `-32102` | `sql_execution_failed`                                                                                                         |
| `-32103` | `transaction_failed`                                                                                                           |
| `-32104` | `connection_pool_exhausted`                                                                                                    |
| `-32105` | `result_too_large`                                                                                                             |
| `-32106` | `database_connection_failed`                                                                                                   |
| `-32107` | `query_timeout`                                                                                                                |
| `-32108` | `invalid_database_config`                                                                                                      |
| `-32109` | `execution_not_found` |
| `-32110` | `execution_cancelled` |


Regras:

- `reason` deve ser estavel e orientado a automacao.
- `message` pode variar menos, mas `reason` e o identificador principal.
- `user_message` pode ser localizado; `reason` nao.
- O campo opcional `odbc_reason` em `error.data` guarda um sub-motivo de dominio quando ele difere do `reason` canônico do código RPC (ex.: motivos ODBC como `connection_timeout`, `server_unreachable`, ou motivos de autorização como `missing_permission`, `token_revoked`). O identificador principal para automação continua sendo `reason`.
- Para falhas ODBC de conexao ou pool (`-32104`, `-32106`), o agente define `reason` no valor canônico da tabela acima (`connection_pool_exhausted`, `database_connection_failed`).
- Se a sessao cair durante a execucao SQL (ex.: SQLSTATE classe `08` / link de comunicacao), o erro pode ser classificado como `database_connection_failed` (`-32106`) com sub-motivo `connection_lost_during_query` em `odbc_reason` quando aplicavel.

## Politica de erro para UI e logs

### UX (exibicao ao usuario)

- Exibir apenas `user_message` em mensagens de erro.
- Opcionalmente exibir `correlation_id` para o usuario copiar e enviar ao suporte.
- Nunca exibir stack trace, `technical_message` ou detalhes de infraestrutura ao usuario final.
- Para erros `retryable=true`, oferecer acao de "Tentar novamente" na UI.

### Logs (diagnostico e suporte)

- Registrar `technical_message`, `code`, `reason`, `category`, `correlation_id`.
- Preservar contexto suficiente para cruzar logs entre agente, hub e cliente.
- Usar `correlation_id` como chave de correlacao em sistemas de log.

### Retry

- `retryable=true` is necessary, not sufficient, for automatic execution retry.
  The method must also be safe to repeat. A timeout, lost response or transport
  reconnect does not prove that a write rolled back. `sql.operation.*` unknown
  outcomes require `get`/reconciliation, never automatic execute replay.
- Aplicar backoff exponencial em retries automaticos.

## Politica de operacao e quotas

[Guarded SELECT](#guarded-select-v1) rejects idempotency keys before cache lookup.

### Reconnect e recovery

O agente usa tres camadas de recuperacao de transporte (nao apenas o
`ConnectionProvider`). Owners de orquestracao: `HubConnectionCoordinator` e
`HubRecoveryOrchestrator` (UI/estado via `ConnectionProvider`).

#### L0 — Socket.IO manager (transporte)

- Apos disconnect `client_or_network`, o app **nao** dispara burst imediatamente:
  o manager Socket.IO tenta reconectar sozinho.
- Tentativas internas: `ConnectionConstants.socketReconnectionAttempts` (**5**),
  delay inicial `socketReconnectionDelayMs` (5 s), teto
  `socketReconnectionDelayMaxMs` (60 s).
- Escolha de **5** (em vez de 15): caminho de transporte curto; depois disso o
  app assume ownership via L1/L2.
- Escalacao para o app (`onReconnectionNeeded`) quando:
  - `reconnect_failed`
  - falha de register pos-reconnect / negociacao
  - heartbeat stale
  - `io server disconnect` (o manager nao auto-reconecta; o lifecycle tambem
    pode dar kick imediato — um exclusive recovery gate coalesces duplicatas)

#### L1 — App burst

- Disparado por `onReconnectionNeeded` / kick de recovery (nao por todo
  `HubTransportDisconnected`).
- Ate **3** tentativas (`defaultHubRecoveryBurstMaxAttempts`), com backoff
  exponencial a partir de **5 s** (`AppConstants.reconnectIntervalSeconds`),
  multiplicador **2^(tentativa-1)**, teto **60 s**, jitter ±15%
  (`computeReconnectDelay`).
- Antes de cada tentativa de socket, o agente consulta reachability HTTP
  (`CheckHubAvailability` / `HubAvailabilityProbe` em `GET {hubHttpBaseUrl}/health`
  ou path de env). Qualquer resposta HTTP conta como reachable (nao e o mesmo
  que `healthPiggyback` nem `agent.getHealth`).

#### L2 — Persistent retry

- Apos o burst esgotar: timer periodico (`hubPersistentRetryInterval`, default
  **45 s**).
- Orcamentos separados:
  - `hub_unreachable`: `hubPersistentUnreachableMaxFailedTicks` (default **160**,
    ~2 h a 45 s; `0` = ilimitado). Override via Diagnostics, FeatureFlags ou env
    `HUB_PERSISTENT_UNREACHABLE_MAX_FAILED_TICKS`.
  - `socket_reconnect_failed`: `hubPersistentRetryMaxFailedTicks` (default **0** =
    ilimitado). Override via Diagnostics / env `HUB_PERSISTENT_RETRY_MAX_FAILED_TICKS`.
- Intervalo e orcamentos efetivos sao **congelados em cada**
  `HubPersistentRetryCoordinator.start()` (Diagnostics Apply vale no proximo
  start da retentativa persistente, sem reiniciar o app; mudancas mid-flight nao
  alteram o ciclo em andamento).

#### Auth / hard relogin

- Token expirado / refresh: via **auth bridge** (`IHubRecoveryAuthBridge`), nao
  acoplado diretamente a um `AuthProvider` de UI.
- Hard relogin automatico apos limiar de falhas consecutivas (default 3), com
  cooldown `hubHardReloginCooldown` (60 s) na faixa persistente.
- Refresh proativo de access JWT perto do `exp`
  (`hubAccessTokenProactiveRefreshMargin`).

#### Heartbeat

- Heartbeat interval: 20 s; ACK wait after successful emission: 8 s.
  Two missed acknowledgements trigger reconnection via `onReconnectionNeeded`.
  Preparation time is separate; failed sends do not start the ACK timer.

`healthPiggyback` and `agent.getHealth` serve socket-side diagnostics; they
are separate from the agent's HTTP `/health` reachability probe. Extension
defaults live in [TransportExtensionNegotiation](../../lib/domain/protocol/transport_extension_negotiation.dart).

### Rate limiting e cota de concorrencia (agent-side)


| Parametro                  | Valor padrao              | Descricao                                                              |
| -------------------------- | ------------------------- | ---------------------------------------------------------------------- |
| `rateLimitWindow`          | 1 minuto                  | Janela deslizante para contagem de eventos recebidos                   |
| `maxRequestsPerWindow`     | 1200                      | Maximo de eventos contados na janela antes do guard de taxa            |
| `maxConcurrentRpcHandlers` | `sqlQueueMaxWorkers + sqlQueueMaxSize + 96` (120 with defaults: 8 + 16 + 96) | Concurrent handler cap; positive `MAX_CONCURRENT_RPC_HANDLERS` overrides it. |
| Admission error code | `-32013` | Transient transport error; distinct `reason` values identify the admission limit. |


Code `-32013` is shared by sliding-window admission (`rate_window_exceeded`),
concurrent handlers (`concurrent_handlers_exceeded`), and outstanding-response
capacity (`outbound_response_capacity_exceeded`). Clients should branch on
`error.data.reason` rather than parse `technical_message`.

For `rate_window_exceeded`, the agent includes an optional positive
`error.data.retry_after_ms`. The window counts each RPC reaching the guard,
including batch items, non-SQL methods and rejected attempts. A request at
the exact cutoff still counts. The delay includes the first millisecond
past the cutoff for the next available slot, assuming no intervening
traffic. A new request may extend the wait. Other admission reasons do
not carry this window estimate.

Older agents omit this field. A Datasets client should respect the hub's
HTTP 429 and `Retry-After` in seconds, even when the hub throttles a page
before RPC dispatch. The field does not authorize replay of a command,
reuse of an expired cursor or a change in access scope.

Depois que uma request e aceita, o transporte tambem reserva capacidade para a
resposta ate encode/emissao terminar. Sob Hub lento, novas requests que ainda
nao iniciaram dispatch recebem o mesmo `-32013` com
`reason: outbound_response_capacity_exceeded`; respostas ja aceitas nao sao
descartadas. Occupancy, peak, wait samples, reservations, releases, rejections
and session resets are available in the detailed `MetricsCollector` snapshot
(`HealthService.getDetailedMetrics()`), rather than a dedicated block in the
published `agent.getHealth` result.

### Replay protection


| Parametro      | Valor padrao                 | Descricao                          |
| -------------- | ---------------------------- | ---------------------------------- |
| `replayWindow` | 2 minutos                    | Janela de validade de `request.id` |
| Codigo de erro | `-32014` (`replay_detected`) | Erro JSON-RPC; no bridge REST do hub permanece HTTP 200 |


### Codigos de erro finais (transport)


| Codigo   | `reason`          | `category` | `retryable` |
| -------- | ----------------- | ---------- | ----------- |
| `-32013` | `rate_window_exceeded`, `concurrent_handlers_exceeded`, `outbound_response_capacity_exceeded` | transport | true |
| `-32014` | `replay_detected` | transport  | false       |


## Compatibilidade de erro

O contrato ativo do transporte e `rpc:response`. Clientes devem tratar
erros exclusivamente pelo envelope JSON-RPC v2.

## Idioma e localizacao de erros

- `message`, `reason`, `technical_message`: manter em ingles estavel
(orientado a contrato e logs).
- `user_message`: texto amigavel localizavel (pt-BR na UI atual).
- Evitar mistura de idiomas no mesmo campo.

## Capabilities (negociacao atual)

Negotiate [sqlReadOnly and sqlDescribeQuery](#guarded-select-v1) separately.
Missing, boolean, fractional or unsupported versions grant neither mode.
The optional extensions `sqlGuardedPagination` and `sqlDescribeQueryParams`
also require integer 1 from both peers. Each supplements its respective
base capability. Neither enables protected SQL independently.

Exemplo de capacidades **anunciadas pelo agente** (alinhado a
`ProtocolCapabilities.defaultCapabilities` quando `binaryPayload` esta ativo).
O hub responde com o proprio anuncio em `agent:capabilities`; a negociacao
efetiva usa intersecao / minimo (ex.: hub anuncia
`paginationModes: ["page-offset","cursor-keyset"]` sem `cursor-offset`, entao
o modo efetivo perde `cursor-offset`).

```json
{
  "protocols": ["jsonrpc-v2"],
  "encodings": ["json"],
  "compressions": ["gzip", "none"],
  "extensions": {
    "sourceDiscovery": 1,
    "sourceIdentity": 1,
    "sourceSchema": 1,
    "sourceConstraints": 1,
    "batchSupport": true,
    "bulkInsert": true,
    "binaryPayload": true,
    "transportFrame": "payload-frame/1.0",
    "compressionThreshold": 4096,
    "protocolReadyAck": true,
    "maxInflationRatio": 10,
    "signatureRequired": false,
    "signatureScope": "transport-frame",
    "signatureAlgorithms": ["hmac-sha256"],
    "streamingResults": true,
    "recommendedStreamPullWindowSize": 12,
    "maxStreamPullWindowSize": 1000,
    "clientRequestIdEcho": "v1",
    "agentPhaseTimings": "v1",
    "healthPiggyback": {
      "intervalRequests": 50,
      "freshnessThresholdMs": 5000
    },
    "agentActions": {
      "enabled": true,
      "version": 1,
      "methods": [
        "agent.action.run",
        "agent.action.validateRun",
        "agent.action.cancel",
        "agent.action.getExecution"
      ],
      "supportedMethods": [
        "agent.action.run",
        "agent.action.validateRun",
        "agent.action.cancel",
        "agent.action.getExecution"
      ],
      "supportedTypes": ["executable", "script", "jar"],
      "supportsRun": true,
      "supportsValidateRun": true,
      "supportsDryRun": true,
      "supportsCancel": true,
      "supportsGetExecution": true,
      "supportsOutputPaging": true,
      "supportsContext": false,
      "requiresIdempotencyKey": true,
      "authorizationScopes": [
        "agent_actions.run",
        "agent_actions.validate_run",
        "agent_actions.cancel",
        "agent_actions.read_execution"
      ],
      "remoteAdHoc": false,
      "elevatedAllowed": false,
      "supportsElevated": false,
      "status": "ready",
      "maintenanceMode": false,
      "maintenanceStrictMode": false,
      "unavailableTypes": [],
      "defaultQueueLimits": {
        "maxConcurrent": 1,
        "maxQueued": 100,
        "queueTimeoutMs": 300000
      },
      "limits": {
        "maxConcurrentActions": 1,
        "maxQueuedActions": 100,
        "maxContextBytes": 262144,
        "defaultMaxOutputBytesPerStream": 65536,
        "maxMaxOutputBytesPerStream": 524288,
        "supportsOutputPaging": true,
        "maxReadMethodsPerBatch": 32
      },
      "batchPolicy": {
        "run": false,
        "cancel": false,
        "validateRun": true,
        "getExecution": true
      },
      "profile": "prod",
      "agentEnvironment": "prod"
    },
    "plugProfile": "plug-jsonrpc-profile/2.11.2",
    "orderedBatchResponses": true,
    "parallelBatchDispatch": {
      "enabled": true,
      "maxConcurrency": 4,
      "mixedReadOnlyMethods": true,
      "selectOnlySqlExecute": true
    },
    "notificationNullIdCompatibility": true,
    "paginationModes": ["page-offset", "cursor-keyset", "cursor-offset"],
    "traceContext": ["w3c-trace-context", "legacy-trace-id"],
    "errorFormat": "structured-error-data"
  }
}
```

This example includes optional remote actions for illustration: `agentActions`
is omitted unless both action flags are enabled. Signing algorithms are empty
when no signer is configured. `sqlOperations` is omitted by default. With
explicit operation opt-in, the agent advertises:

```json
{
  "enabled": true,
  "version": 1,
  "durableJournal": true,
  "singleSourceTransaction": true,
  "automaticReplay": false,
  "maxSteps": 32,
  "maxAffectedRows": 100000,
  "timeoutMs": 300000,
  "structureGuard": 1
}
```

Both peers must advertise compatible base fields and positive integer limits;
limits are their minima capped by the agent ceilings. `structureGuard: 1` is
negotiated only when both advertise it. The four source extension keys also
require version 1 on both peers. Neither `api_version` nor `rpc.discover` enables
these extensions implicitly.

### Relay correlation and batch delivery

For SQL responses with 32 to 2500 primary rows, a conservative upper
bound can prove the response fits the outgoing validation budget. Uncertain
sizes still use the exact UTF-8 counter. The same counter bounds retained
multi-result batches, including column metadata, and checks the full JSON
envelope without storing an encoded copy. Only the exact counter can trigger
the existing large-payload exception.

The dashboard keeps the stream and request IDs, chunk index and row count
before applying the log size limit. It omits cell data and reads
`columnar.row_count` for columnar chunks with empty `rows`. This summary
does not change the transmitted frame.

The relay assigns a hub request ID for routing. It replaces any caller-supplied
`meta.request_id` with that ID before dispatch. The negotiated extension
`clientRequestIdEcho: "v1"` determines the JSON-RPC body ID sent to the agent.

| Relay dispatch | JSON-RPC `id` at the agent | `meta.request_id` at the agent |
| --- | --- | --- |
| Echo negotiated, client ID available | Client ID normalized to a string | Hub request ID |
| Echo unavailable or client ID absent | Hub request ID | Hub request ID |

For example, a client ID of `42` becomes `"42"` on the negotiated relay path.
The agent echoes the received body ID in its response. The frame codec prefers
`meta.request_id` for routing. Keep these fields separate when tracing a call.
See [response correlation](socketio_client_binary_transport.md#correlacao-de-falhas-na-validacao-de-resposta).

REST and `agents:command` accept JSON-RPC arrays. A single `relay:rpc.request`
carries one correlatable request. The separate `relay:rpc.request.batch` event
requires the hub's `SOCKET_RELAY_BATCH_ENABLED` opt-in. It dispatches individual
requests. Correlate the `relay:rpc.batch_accepted` acknowledgment and per-item
`relay:rpc.response` events by ID, regardless of arrival order. The agent receives separate calls, so
its JSON-RPC batch ordering policy does not apply to this relay envelope.

### Timing and health extensions

`agentPhaseTimings: "v1"` enables `meta.agent_phases` when
`meta.requestServerTimings: true` is requested, and `healthPiggyback` samples a
compact `meta.health_snapshot` on unary responses (defaults: every 50 requests,
5000 ms freshness threshold). The snapshot contains `captured_at_ms`,
`freshness_threshold_ms`, `sql_queue_pressure`, `active_streams`,
`circuit_state`, and `status`. See
[TransportExtensionNegotiation](../../lib/domain/protocol/transport_extension_negotiation.dart)
and [RpcHealthPiggybackSampler](../../lib/infrastructure/external_services/transport/rpc_health_piggyback_sampler.dart).

`agentActions.supportedTypes` e uma fotografia filtrada dos adapters registrados
elegiveis para remoto e pode variar por instalacao. Ele nao substitui os gates
de admissao: `agent.action.validateRun` e a fonte de verdade para saber se uma
acao concreta pode ser iniciada. Em especial, `commandLine` permanece somente
local/manual e nunca e anunciado como tipo remoto.

Hints de backpressure (`recommendedStreamPullWindowSize`,
`maxStreamPullWindowSize`) tambem entram no anuncio padrao; o hub so usa
`window_size` ativamente quando `enableSocketBackpressure` esta ligado no
agente. O hub tambem pode ecoar esses hints no proprio `agent:capabilities`
para calibrar `rpc:stream.pull`.

O mapa `limits` negociado segue a secao "Limites negociados por transporte"; nao
e repetido neste exemplo.

O array `compressions` no handshake reflete o que o agente **anuncia** para o
hub (`gzip` + `none` quando compressao outbound nao esta desligada, ou apenas
`none` quando o modo outbound e `none`). O modo **automatico** de compressao
(`OutboundCompressionMode.auto`) nao adiciona um terceiro valor no fio: o frame
continua com `cmp: gzip` ou `cmp: none`. Quem recebe usa apenas esses campos
por mensagem; **nao** infere o modo local do emissor (Automatico vs Sempre GZIP).

## Compatibilidade e Fallback

- O agente transmite eventos de aplicacao em `PayloadFrame` binario.
- Framed application events reject raw logical JSON; clients must send
`PayloadFrame`. Hub control events `agent:register_error` and
`agent:session.superseded` use plain JSON. The negotiated `rpc:clock.probe`
also uses plain JSON with a Socket.IO callback.
- Eventos legados fora do contrato v2 continuam fora do escopo deste
documento.

## Client Token Authorization (implementado)

[Guarded SELECT](#guarded-select-v1) requires a live policy lookup on both
sides of the database operation, even when ordinary token checks are optional.
Neither cached decisions nor in-flight policy lookups can replace these checks.

### Insert and update permissions

Global permissions and resource rules support separate `insert` and `update`
booleans. When `insert` is absent, it inherits `update` to preserve existing
grants and denials. Equal flags retain the legacy wire shape. For new
credentials select each permission explicitly. A read-only credential must
have both off. Do not issue split JWT policies to older agents that cannot
interpret them. Local split policies use a versioned value in the existing
storage field so older readers reject the policy. Upgrade before using
split grants and reissue compatible policies before a downgrade.

Rule file permissions use `insert` for insertion only, `update_only` for
updates only and legacy `update` for both. INSERT with ON EXISTING UPDATE
or ON CONFLICT DO UPDATE needs both permissions. MERGE requires update
and the insert or delete permissions used by its actions. Write CTEs,
SELECT INTO and OUTPUT INTO are refused because their write targets
cannot be authorized as ordinary reads or single-target mutations.
Atomic steps use the same permission checks. These grants do not
enable SQL operations or authorize a dataset to write.

### Fluxo

1. Cliente envia token em `params.client_token` ou `params.clientToken` ou `params.auth`.
2. Agente normaliza (aceita `Bearer <token>` ou token direto).
3. Lookup local: hash SHA-256 do token -> SQLite -> politica (regras, all_tables, all_views, global_permissions e `all_permissions` legado derivado).
4. Se nao encontrado localmente: fallback opcional para JWKS (JWT) quando `enableSocketJwksValidation` ativo.
5. Politica define se a operacao SQL e permitida; deny tem precedencia sobre allow.
   `all_permissions` e o acesso SQL global derivado, nao um bypass: `payload.database`
   continua exigindo o database correspondente, SQL sem recurso classificavel continua
   bloqueado salvo [cálculos sobre constantes](#calculated-select) e metadados de
   `agent_actions` exigem seus proprios escopos/allowlist.

Authorization evaluates every classified resource with its required operation,
including source reads hidden inside writes: `INSERT ... SELECT`,
`DELETE ... JOIN`, `MERGE ... USING`, and view definitions require `read` on
their source tables in addition to the target permission. `denied_resources`
lists the refused resources; `user_message` groups them by operation when
multiple permission types are missing. SQL that cannot be safely classified
is rejected rather than treated as globally allowed.

### Calculated SELECT

With client token authorization enabled, an individual `sql.execute` can
calculate values without reading a table. An active token must grant
`read` globally on **both** tables and views. Write and DDL permissions
are unnecessary. The agent validates the token and its database constraint
on each request, without using the resource decision cache. There is no
synthetic table name to grant. Resource-only tokens receive
`missing_permission` for a recognized calculation.

For example, `SELECT 1` and the following statement qualify:

```sql
SELECT p.scenario,
       CASE WHEN p.kind IN ('DH', 'PIX')
            THEN p.amount / NULLIF(p.total, 0) * 20.0
            ELSE 0 END AS change_amount
FROM (SELECT 1 AS scenario, 'DH' AS kind, 100.0 AS amount, 100.0 AS total
      UNION ALL SELECT 2, 'CC', 50.0, 100.0) AS p
ORDER BY p.scenario
```

The [grammar](../../lib/application/services/calculated_select.dart) checks
the original statement. It accepts decimal numbers, simple single-quoted
ASCII strings, `NULL`, arithmetic, comparisons, `IN`, searched `CASE` and
`NULLIF`. Use `AS` for column aliases. One derived table may contain
equal-width `UNION ALL` rows. Qualify references and ordering columns with
its alias. Limits are 16,384 UTF-16 code units, 2,048 tokens and 16 nested
expression levels. Database syntax and numeric semantics still depend on
the selected driver and engine.

Unknown functions, variables, parameters, comments, scalar subqueries,
writes and extra statements cannot qualify. Unclassified SQL remains
`unsupported_sql`. Reads from actual tables still follow resource checks.
This exception does not apply to split multi-result SQL, batches, verified
sources, guarded reads, description or transactional operations. No wire
fields or default settings changed. Older agents may return
`unsupported_sql` even with full access. Do not disable authorization or
retry automatically.

The [dispatcher regression](../../test/integration/client_token_authorization_integration_test.dart)
checks that the six payment scenarios reach the simulated gateway exactly
once with unchanged SQL and that a resource-only grant cannot run a literal
query. The [authorization tests](../../test/application/use_cases/authorize_sql_operation_test.dart)
cover expiry, revocation, database mismatch and policy lookup failures.
To verify a particular engine, run the example on an isolated test source
with the matching database and global read scope. Expect rows `(1, 20)`
and `(2, 0)`. The simulated gateway does not certify driver behavior.

### Formato do token

- **Tokens criados no agente**: opacos (string hex aleatoria). Permissoes ficam no banco local, nao no token.
- **Rotacao de politica**: qualquer mudanca efetiva de permissao SQL,
  `payload.database`, escopo de `agent.action.*` ou allowlist de `action_ids`
  rotaciona o token opaco. Integracoes devem substituir imediatamente o valor
  exibido; campos de payload sem efeito autorizativo nao rotacionam a credencial.
- **Fallback externo**: JWT com payload `policy` quando JWKS ativo.

### Onde passar o token


| Protocolo          | Local                                                          |
| ------------------ | -------------------------------------------------------------- |
| v2 (`rpc:request`) | `params.client_token` ou `params.clientToken` ou `params.auth` |


### Feature flag

- `enableClientTokenAuthorization`: default **true**. Quando ativo, token vazio ou ausente retorna `-32001` (authentication failed) ou `-32002` (unauthorized).

### Resposta em caso de negacao de autorizacao

- Em `error.data` (codigo `-32002` / `unauthorized`), alem de `resource` (primeiro recurso negado, compatibilidade), o agente envia `denied_resources`: lista ordenada de nomes normalizados de tabelas/views sem permissao para a operacao naquela instrucao SQL. O campo `user_message` descreve a operacao e cita os recursos para facilitar pedidos de liberacao.

## Observabilidade de autorizacao (implementado)

- Coleta de metricas de autorizacao em memoria (allow/deny, por operacao, recurso e motivo).
- Logs estruturados no transporte para decisoes de autorizacao no fluxo RPC (`authorization.allowed` e `authorization.denied`).
- Exibicao de resumo de autorizacao no dashboard via `WebSocketLogViewer`.
- O transporte registra `authentication_failed` e `token_revoked`; somente
`token_revoked` dispara callback de refresh/reconexao, uma vez por sessao.
- Contadores operacionais em memoria para observabilidade de resiliencia:
`timeout_cancel_success`, `timeout_cancel_failure`,
`transaction_rollback_failure` e `idempotency_fingerprint_mismatch`.
- Decodificacao inbound do `PayloadFrame` (apos validacao do frame):
`transport_inbound_decode_sync` e `transport_inbound_decode_async`
(`MetricsCollector`), para distinguir caminho sincrono vs isolate em cargas
grandes ou gzip pesado.

## Politica de versao e deprecacao

### Versionamento


| Versao | Descricao                                                                                                             | Status |
| ------ | --------------------------------------------------------------------------------------------------------------------- | ------ |
| `2.0`  | JSON-RPC 2.0 base (sql.execute, sql.executeBatch, erros)                                                              | stable |
| `2.1`  | Extensoes: api_version, meta, client_token auth, notifications                                                        | stable |
| `2.2`  | Hardening de limites negociados e assinatura de payload                                                               | stable |
| `2.3`  | Profile formal, OpenRPC, observabilidade e cursor opaco                                                               | stable |
| `2.4`  | Cursor keyset, output validation e `rpc.discover`                                                                     | stable |
| `2.5`  | execution_mode preserve, alias legado e metadata de handling                                                          | stable |
| `2.6`  | Cadastro do agente no handshake e metodo `agent.getProfile`                                                           | stable |
| `2.7`  | Metodo `client_token.getPolicy` para introspecao de politica do token                                                 | stable |
| `2.8`  | `getPolicy`: metadata opcional, redacao de payload, rate limit, flag `enableClientTokenPolicyIntrospection`, metricas | stable |
| `2.9`  | Metodo `agent.getHealth` para saude do processo, pool ODBC, fila SQL e metricas de queries                           | stable |
| `2.10` | Metodo `sql.bulkInsert` para cargas grandes via bulk insert nativo ODBC                                              | stable |
| `2.11` | Metodos `agent.action.run`, `agent.action.cancel` e `agent.action.getExecution` para execucao remota conservadora   | experimental |
| `2.11.1` | Metodo `agent.action.validateRun` (preflight remoto sem side effect) e escopo `agent_actions.validate_run` | experimental |
| `2.11.2` | Status/flags explicitos de `skipped` em `agent.action.getExecution` e counters de health para terminais `skipped` | experimental |


### Regras de versionamento

- Contract versions use `major.minor.patch`; current version is `2.11.2`.
Major versions identify breaking changes; minor/patch versions identify
compatible extensions or refinements.
- `api_version` identifies the caller's contract version.
- Se o agente recebe uma `api_version` desconhecida, processa como a versao mais recente suportada e inclui sua propria `api_version` na response.
- Novas features sao introduzidas como **extensoes opcionais** (feature flags) e promovidas a default apos validacao.

### Deprecacao

- Uma versao e marcada como `deprecated` quando sua substituicao esta estavel.
- Periodo de deprecacao minimo: **90 dias** apos anuncio.
- Apos o periodo, a versao deprecated pode ser removida em uma release futura.
- The current runtime does not maintain a deprecated API-version registry or
emit version-specific WARN logs. The 90-day rule above is release policy.

### Ciclo de vida de feature flag

1. **Experimental**: flag desativado por default; funcionalidade disponivel para opt-in.
2. **Stable**: flag ativado por default; funcionalidade validada com clientes.
3. **Mandatory**: flag removido; funcionalidade sempre ativa.
4. **Deprecated flag**: flag ignorado; funcionalidade revertida ou absorvida.

## Limites negociados por transporte

`sql.describeQuery` uses the same default per-method concurrency limit as
`sql.execute` and returns at most 1024 columns.

### Limites do agente (defaults atuais)


| Parametro                 | Valor padrao | Descricao                                                                 |
| ------------------------- | ------------ | ------------------------------------------------------------------------- |
| `max_payload_bytes` | 10 MiB | Legacy alias for `max_compressed_payload_bytes`; read as a fallback when explicit byte limits are absent. |
| `max_compressed_payload_bytes` | 10 MiB | Maximum transmitted payload bytes before decompression. |
| `max_decoded_payload_bytes` | 10 MiB | Maximum decoded JSON UTF-8 bytes. |
| `max_rows`                | 50.000       | Unary row limit and ceiling for explicit streaming limits             |
| `max_batch_size`          | 32           | Maximo de comandos em `sql.executeBatch`                                  |
| `max_concurrent_streams` | 16 | Advertised default; effective emitter cap is the minimum negotiated with the hub and the transport hard ceiling (640). |
| `streaming_chunk_size`    | 500          | Linhas por chunk em streaming                                             |
| `streaming_row_threshold` | 500          | Acima deste limite negociado, resultado pode ser streamed automaticamente |


### Negociacao (implementado)

O agente anuncia limites em `agent:register` via campo `limits` dentro de `capabilities`:

```json
{
  "protocols": ["jsonrpc-v2"],
  "encodings": ["json"],
  "compressions": ["gzip", "none"],
  "extensions": { "batchSupport": true },
  "limits": {
    "max_payload_bytes": 10485760,
    "max_compressed_payload_bytes": 10485760,
    "max_decoded_payload_bytes": 10485760,
    "max_rows": 50000,
    "max_batch_size": 32,
    "max_concurrent_streams": 16,
    "streaming_chunk_size": 500,
    "streaming_row_threshold": 500
  }
}
```

- O hub responde com `agent:capabilities` incluindo limites ajustados
  (hub anuncia `max_rows` ate `1_000_000` como teto de bridge; o efetivo
  continua sendo o minimo com o agente, tipicamente `50_000`).
- O valor efetivo e o **minimo** entre o que o agente e o hub suportam (`TransportLimits.negotiateWith`).
- Os limites efetivos ficam armazenados em `ProtocolConfig.effectiveLimits`.
- Compat hub: `timestamp` / `extensions` / `limits` ausentes em `agent:register`
  ainda sao aceitos por agentes legados; o schema publicado e o runtime atual
  do agente enviam esses campos.

### Enforcement

- A frame exceeding either negotiated byte limit is rejected with `-32009`
(invalid payload); decompression also has a bounded inflation ratio.
- Response que excede `max_rows`: truncado ou streamed (conforme feature flags).
- A JSON-RPC batch exceeding `max_batch_size` is rejected with `-32600`.
An oversized `sql.executeBatch.commands` array is rejected with `-32602`.

## Assinatura opcional de transporte/payload

### Objetivo

Garantir integridade e autenticidade de payloads em transito entre hub e agente.

**Detalhe normativo de frame, canonicalizacao HMAC, exemplos e ordem de
verificacao:** [`socketio_client_binary_transport.md`](socketio_client_binary_transport.md)
(secao Assinatura e validacao logica). Vetores:
`test/fixtures/payload_signing_test_vectors.json`.

### Politica (contrato)

- **Opcional antes da negociacao obrigatoria**: o emissor pode omitir
  `signature`; o receptor aceita sem verificar enquanto a sessao nao exigir
  assinatura.
- **Verificacao**: quando presente, o receptor **deve** verificar. Assinatura
  invalida ou frame assinado sem chave local para verificar retorna `-32001`
  (`Authentication failed`) com `error.data.reason`: `invalid_signature`.
- **Politica negociada**: apos `agent:capabilities`, `signatureRequired` e
  autoritativo. Se o hub exigir assinatura e o agente nao tiver signer /
  algoritmo comum, a negociacao falha explicitamente.
- **Escopo negociado**: `signatureScope: transport-frame` — assinatura cobre o
  `PayloadFrame` (camada fisica). Assinatura no JSON logico e somente legado
  quando o transporte binario nao e usado; o runtime atual exige frames
  binarios.
- **Algoritmo**: `hmac-sha256` (inicial). Extensivel para `ed25519` no futuro.
- **Key management**: chaves em secure storage local; bootstrap legado via
  `PAYLOAD_SIGNING_KEY` / `PAYLOAD_SIGNING_KEY_ID`; multiplas chaves via
  `PAYLOAD_SIGNING_KEYS_JSON` ou `PAYLOAD_SIGNING_KEYS`; ativa via
  `PAYLOAD_SIGNING_ACTIVE_KEY_ID`.

### Feature flag

- `enablePayloadSigning` (default **off**): assina frames de saida quando houver
  signer e algoritmo compartilhado negociado. Antes de `agent:capabilities`,
  assinatura outbound opcional fica desativada salvo se a config local exigir
  assinaturas inbound.
- `requireIncomingPayloadSignatures`: exige assinatura inbound antes da
  negociacao; apos `agent:capabilities`, prevalece `signatureRequired`.

### Implementacao (agente)

- `PayloadSigner`, `payload_signing_canonicalizer.dart`,
  `PayloadSigningKeyResolver`, `PayloadSigningConfig` (rotacao local).
- Integrado ao `SocketIOTransportClientV2` (sign/verify de frames).
- Diagnostico no tracer: evento `payload_signing:diagnostic` (sem segredos).

## Limites operacionais atuais

- `options.timeout_ms` suportado em `sql.execute` e `sql.executeBatch`.
The effective batch ODBC timeout is the minimum of the remaining execution
budget and `options.timeout_ms`, including when the stage-timeout flag is off
(este ultimo age como teto por pedido). Em `sql.executeBatch` com
`transaction: false`, o agente aplica o **tempo restante** do orcamento a cada
comando em sequencia; se o orcamento esgotar antes de um comando, o batch
falha com contexto de timeout/budget (sem executar esse comando).
- `options.max_rows` suportado em `sql.execute` e `sql.executeBatch`.
- `options.max_parallel_read_only_batch_items` suportado em `sql.executeBatch`
  para lotes nao transacionais compostos apenas por `SELECT`; e opt-in e o
  agente aplica cap interno de seguranca baseado no pool ODBC. Esse cap e
  global por gateway, portanto batches simultaneos competem pelos mesmos tokens
  e nao multiplicam o consumo de conexoes do pool. O health expoe
  `batch.parallel_global_wait_avg_ms`, `parallel_global_wait_p95_ms`,
  `parallel_global_wait_p99_ms` e `parallel_global_wait_sample_count`.
- Grandes lotes homogeneos de `INSERT` em `sql.executeBatch` continuam
  suportados, mas o agente incrementa `batch.bulk_insert_recommended_total`
  para orientar migracao para `sql.bulkInsert`, que usa o bulk insert nativo
  ODBC.
- `ODBC_DIRECT_CONNECTION_MAX_CONCURRENT` pode sobrescrever o limite de
  conexoes ODBC diretas usadas por streaming/fallback. Sem override, o agente
  reserva metade do tamanho do pool para esses caminhos. Overrides maiores que
  o pool ODBC sao capados no tamanho do pool e aparecem no health como
  `direct_connections.override_exceeds_pool=true`. O health tambem expoe
  `direct_connections.wait_avg_ms`, `wait_p95_ms`, `wait_p99_ms` e
  `wait_sample_count` para diagnosticar saturacao desse limiter.
- `ODBC_NATIVE_COMPATIBLE_SQL_ALLOWLIST` permite habilitar o caminho
  native-compatible experimental para SQLs simples e conhecidas, separadas por
  `|`, por exemplo `select id from users|select name from departments`. O match
  e exato apos normalizacao simples de whitespace/case; consultas com
  `SELECT *` continuam fora desse caminho. A allowlist e cacheada por curto TTL
  e reprocessada quando o valor de ambiente muda.
- `options.page` e `options.page_size` suportados em `sql.execute`.
- `options.cursor` suportado em `sql.execute`.
- `options.execution_mode` suportado em `sql.execute`.
- `options.preserve_sql` suportado em `sql.execute` como alias legado.
- `options.prefer_db_streaming` supports eligible SELECTs without pagination,
  including named parameters, when DB streaming is enabled and negotiated.
- `sql.executeBatch` does not support `execution_mode`; commands use implicit
managed mode. Proposed extensions belong in the communication backlog.
- `options.multi_result` suportado em `sql.execute`.
- `commands[*].execution_order` suportado em `sql.executeBatch`.
- `result.pagination` retornado apenas para requests paginadas.
- `result.result_sets` e `result.items` retornados apenas para execucoes
multi-result.
- Para fluxos sem streaming, payload segue request/response unico.
- Requests paginadas nao usam o modo de streaming direto do banco.
- `options.execution_mode: "preserve"` mantem a SQL original; limites, auth,
schema e tratamento de erro continuam sendo aplicados normalmente.
- `max_rows` continua sendo aplicado como truncamento da response
(`response_truncation`). O agente nao reescreve a SQL para empurrar esse
limite ao banco quando `execution_mode` e `preserve`.
- Limites de transporte documentados na secao "Limites negociados" acima.

## Limitacoes e observacoes do estado atual

- O transporte ativo usa `PayloadFrame` binario como camada fisica padrao.
- O payload logico dentro do frame continua sendo **JSON UTF-8**; o frame
binario reduz overhead de transporte e suporta bytes/signature, mas **nao**
significa que o runtime atual use MessagePack, Protobuf ou outro codec
binario real.
- O runtime atual nao oferece fallback para payload logico JSON cru em eventos
de aplicacao.
- A compressao de **envio** (agente -> hub) segue o limiar negociado
`compressionThreshold`. No modo **automatico** (`OutboundCompressionMode.auto`
nas configuracoes do agente), o GZIP e aplicado apenas quando o bloco
comprimido e **menor** que o JSON UTF-8 bruto; caso contrario o frame usa
`cmp: none` (mesmo acima do limiar). No modo **sempre GZIP**, o emissor prefere
gzip quando o tamanho atinge o limiar, mas ainda cai para `cmp: none` quando o
frame comprimido violaria `maxInflationRatio`. Clientes devem aceitar
`cmp: gzip` e `cmp: none` em qualquer frame recebido.
- Para evitar CPU repetida com payloads incompressiveis, o modo `auto` mantem
  uma LRU curta por `evento + faixa de tamanho`, sem usar o conteudo do
  payload como chave. Depois de uma tentativa que nao reduz bytes, GZIP e
  pulado apenas para aquela classe ate o TTL expirar; `gzip` explicito nunca
  e pulado.
- O runtime atual **nao** suporta sobrescrever essa politica por request via
`meta`; a negociacao `compressions: none` na sessao continua a impedir GZIP
outbound.
- Nao existe metodo RPC generico de transferencia de arquivo no contrato atual;
qualquer conteudo de arquivo precisa ser modelado no payload logico do metodo
e, depois, transportado dentro do `PayloadFrame`.
- Metodo `sql.cancel` disponivel via feature flag `enableSocketCancelMethod`
  para execucoes SQL ativas em streaming, materializadas ou registradas antes
  do statement ODBC; quando a autorizacao por token esta ativa, exige a mesma
  credencial que iniciou a request alvo.
- Streaming chunked: `enableSocketStreamingChunks` agora liga por default; com
o hub anunciando `streamingResults`, resultados acima do
`streaming_row_threshold` fluem em chunks (`rpc:chunk`, `rpc:complete`).
Operadores ainda podem desligar via feature flag se um deployment especifico
nao expuser `streamingResults`.
- Para `SELECT` sem paginacao, cursor ou multi-result, o agente tambem mede o
  volume real das linhas materializadas. Ao ultrapassar o menor entre 512 KiB
  e um quarto de `max_decoded_payload_bytes`, a resposta e promovida para
  chunks, preservando ordem e backpressure.
- JSON, GZIP e HMAC grandes compartilham um pool reutilizavel de workers,
  iniciado sob demanda (2 por padrao; `TRANSPORT_WORKER_POOL_SIZE`, limitado a
  1..4). Frames abaixo dos limiares negociados continuam no caminho sincrono;
  o pool e encerrado no shutdown do runtime.
- `capabilities.extensions.streamingResults` e negociado entre agente e hub.
  Quando `enableSocketStreamingFromDb` esta ativo, o agente pode criar emissor
  de stream para consultas `SELECT` elegiveis mesmo que o chunking materializado
  geral esteja desligado. O roteamento automatico considera SQLs grandes,
  sinais textuais de consulta pesada, `options.prefer_db_streaming` e allowlist
  operacional `DB_STREAMING_AUTO_TABLE_ALLOWLIST`. A allowlist aceita `*`,
  nomes simples (`users`) e nomes qualificados (`public.users`), separados por
  virgula. CTEs, joins e subqueries exigem `options.prefer_db_streaming=true`
  para evitar roteamento automatico por heuristica parcial.
- Backpressure: `enableSocketBackpressure` defaults **on**. The hub grants
  `window_size` credits with `rpc:stream.pull`. The handler starts with the
  agent's recommended window, default **12** (`AGENT_STREAM_PULL_WINDOW_RECOMMENDED`);
  the standalone emitter constructor retains its default of 1. The hub clamps
  subsequent pulls to the existing negotiated ceilings. Disable this flag only
  when the hub does not grant credit and unbounded passthrough is acceptable.
- `api_version`/`meta` disponiveis via feature flag `enableSocketApiVersionMeta`;
contrato formal na secao "api_version e meta".
- `agent:ready` é enviado após `agent:capabilities` quando
  `extensions.protocolReadyAck` foi negociada pelos dois lados.
- Notification JSON-RPC (sem `id`) formalizada na secao "Notification JSON-RPC";
enforcement via `enableSocketNotificationsContract`.
- Regras estritas de batch formalizadas na secao "Regras formais de batch";
enforcement via `enableSocketBatchStrictValidation`.
- Timeout por etapa (SQL, transporte, ack) disponivel via
`enableSocketTimeoutByStage`; erros incluem `reason` especifico
(`query_timeout`, `transport_timeout`, `ack_timeout`).
- Em timeout de SQL, o agente aplica cancelamento best-effort da execucao no
banco (desconexao/recuperacao de conexao) para evitar trabalho zumbi.
- Garantia de entrega por tipo de evento: `enableSocketDeliveryGuarantees`
agora liga por default. Acks isolados emitem `rpc:request_ack`; bursts sao
coalescidos em `rpc:batch_ack` apos janela de 5 ms (cap de 32 ids,
espelhando `HUB_MAX_BATCH_SIZE`). Ver tabela na secao "Garantia de entrega".
- Connection state recovery com retry/backoff esta ativo agent-side.
- Politica de refresh/auth no reconnect esta ativa agent-side.
- Rate limits/quotas por evento estao ativos agent-side.
- JSON Schemas are published in `docs/communication/schemas/`. Inbound validation
uses `enableSocketSchemaValidation`. For large requests, full JSON Schema
validation is skipped above an estimated 128 KiB by default, configurable with
positive `INBOUND_SCHEMA_VALIDATION_SKIP_ABOVE_BYTES`; critical-field checks,
frame limits, request validation and handler gates still apply. Clients must
always adhere to the full published schemas. Required schema availability is
checked even when payload-size thresholds skip full validation. Missing, unreadable
or invalid schemas produce `SCHEMA_UNAVAILABLE`; inbound requests are refused
with `-32603` and their original ID before dispatch. Outbound successes requiring
an unavailable schema are replaced by a safe internal-error fallback. This does
not disable configured size thresholds, handler validation or SQL admission.
- Validacao de contrato na **saida** (`rpc:response`, respostas batch e eventos
de streaming) requires both `enableSocketSchemaValidation` and
`enableSocketOutgoingContractValidation` (both default **true**);
para payloads de saida muito grandes (~2 MiB UTF-8 JSON estimados), a
validacao de saida e omitida para limitar CPU (o frame ainda respeita limites
negociados de tamanho).
- Tracer de mensagens Socket: com `enableSocketSummarizeLargePayloadLogs`
(default **true**), payloads acima de ~8 KiB UTF-8 estimados sao substituidos
por um resumo no callback (nao altera o fio).
- Implementacao: serializacao/deserializacao JSON UTF-8 acima de ~384 KiB pode
executar em isolate no envio (`prepareSendAsync`) e na recepcao
(`receiveProcessAsync`). GZIP acima de 32 KiB usa isolate no envio (tamanho
UTF-8 pre-compressao) e na recepcao (`PayloadFrame.originalSize`, nao o tamanho
comprimido em `payload`). Fingerprint de idempotencia (quando a flag esta
ativa) tambem pode ser calculado em isolate para `params` grandes.
- Estrategia atual recomendada: manter **JSON + GZIP** como baseline do
transporte, usando o modo outbound `auto` quando o emissor quiser preservar a
opcao de cair para `cmp: none` caso o bloco comprimido nao compense. Avaliar
codec binario real so se benchmark do pipeline mostrar gargalo concreto que
nao seja resolvido por shape de payload ou por `gzip`.
- Perfis operacionais recomendados para `outboundCompressionMode`:


| Perfil              | Configuracao | Quando usar                                                                  | Trade-off principal                                        |
| ------------------- | ------------ | ---------------------------------------------------------------------------- | ---------------------------------------------------------- |
| Baixa latencia      | `none`       | Fluxos sensiveis a p95/p99, payload pequeno/medio, ou payload incompressivel | Menor CPU e menor latencia, com maior consumo de banda     |
| Balanceado (padrao) | `auto`       | Trafego misto em producao, com variacao de tamanho e compressibilidade       | Equilibra banda e CPU por mensagem (`cmp: gzip` ou `none`) |
| Economia de banda   | `gzip`       | Links limitados, respostas SQL grandes/repetitivas, custo de CPU aceitavel   | Reduz bytes no fio, com aumento de latencia/CPU            |


- Parametros atuais recomendados (com base em benchmark):
  - `compressionThreshold`: `4096`
  - `gzipIsolateThresholdBytes`: `32 * 1024` (32 KiB)
  - `jsonPayloadIsolateEncodeThresholdBytes`: `384 * 1024` (384 KiB)
- `ProtocolMetricsCollector` mantem janela rolante configuravel e resume
  latencia por media e percentis `p50`/`p95`/`p99` para total, encode,
  compressao, decode e descompressao. Use esses percentis para decidir entre
  `none`, `auto` e `gzip` em producao.
- A tela de logs WebSocket mostra um resumo de 15 minutos desses percentis,
bytes economizados, uso de isolates e erros por protocolo. Isso e diagnostico
local; nao altera o contrato no fio.
- Benchmark reproduzivel do pipeline:
  `dart run tool/benchmarks/benchmark_transport_pipeline.dart --iterations 20`.
  Use `--json` para exportar os resultados e `--threshold 4096` para comparar
  limiares.
- Respostas `rpc:response` muito grandes geram evento local
  `rpc:response:large_payload_advice` quando ainda nao ha streaming direto do
  banco, chunks e backpressure habilitados em conjunto. O evento e rate-limited
  e serve como recomendacao operacional para evitar materializacao de payloads
  grandes em memoria.
- OpenRPC publicado em `docs/communication/openrpc.json` para descoberta do
profile RPC. The static catalog includes gated development methods.
- Autorizacao por client token: lookup local por hash SHA-256 (tokens opacos criados no agente).
Permissoes armazenadas em SQLite local; token usado apenas para validacao e lookup.
- Validacao criptografica de token (issuer/audience/kid/alg) disponivel via
`enableSocketJwksValidation` como fallback para JWT externos; JWKS URL derivado de
`serverUrl/.well-known/jwks.json` ou override por `JWKS_URL` (env). Opcional: `JWKS_ISSUER`, `JWKS_AUDIENCE`.
- Revogacao de token com efeito em sessao ativa disponivel via
`enableSocketRevokedTokenInSession`; tokens revogados sao armazenados em
memoria com TTL e rejeitados em novas requests sem exigir reconexao.
- Trilha de auditoria para token management (create/revoke/revoked_in_session)
disponivel via `enableTokenAudit`; persistencia em JSONL.

## Checklist de homologacao do cliente

### Fluxo basico

- Executa fluxo v2 completo (`agent:register` -> `rpc:request` -> `rpc:response`) usando `PayloadFrame`.
- Homologa encode/compress/decode/decompress no cliente.
- Trata erro JSON-RPC em vez de assumir sempre `result`.
- Homologa `sql.execute` com sucesso e com falha SQL.
- Homologa `sql.executeBatch` com itens de retorno.
- Rejects raw JSON for framed events and handles the documented plain-JSON hub
control events separately.

### Erros e retry

- Homologa erros de payload invalido (`-32009`) e decode (`-32010`).
- Homologa falha de frame/signature/descompressao (`-32011` e `invalid_signature`).
- Homologa falha de auth (`-32001`) e permissao (`-32002`).
- Valida regra de retry somente quando `retryable=true`.
- Exibe `user_message` ao usuario e registra `correlation_id` para suporte.
- Checks distinct admission `reason` values and sends stream pulls as soon as
chunks arrive, including when they precede `rpc:response`.

### Autorizacao

- Supplies `client_token` for methods that require it when authorization is
enabled; `rpc.discover` and authenticated hub profile sync are exceptions.
- Trata `-32001` (missing/invalid token) e `-32002` (unauthorized).
- Checks revoked SQL tokens as `-32002` / `reason: unauthorized`, with
`odbc_reason: token_revoked` (and optional `subreason`) for the domain cause.
- Homologa `client_token.getPolicy` com auth ativo (policy coerente com token).

### Development extensions

- Negotiate each source capability explicitly; send required metadata paging fields.
- Check source replacement and structural mismatch without business-row leakage.
- Preserve required nullable metadata and journal fields across transport.
- Exercise operation opt-in off/on, limit negotiation, duplicate identities,
  cancellation and uncertain results without automatic replay.
- Preserve structured refusal errors and correlation through outgoing validation; complete the remaining extension acceptance gates.

### Contrato v2.1

- Inclui `api_version` e `meta` em requests (quando feature ativa).
- Valida que responses incluem `api_version` e `meta`.
- Trata notifications (request sem `id`) sem esperar response.
- Respeita limite de 32 itens por batch com IDs unicos.
- Valida schemas de params conforme schemas publicados.

## Changelog do protocolo

Historico por versao (v2.0+) e itens entregues:
[`socket_communication_roadmap.md`](socket_communication_roadmap.md).
Pendencias: [`socket_communication_backlog.md`](socket_communication_backlog.md).

## Schemas JSON (contrato)

### Envelope

- `docs/communication/schemas/rpc.request.schema.json`
- `docs/communication/schemas/rpc.response.schema.json`
- `docs/communication/schemas/rpc.error.schema.json`
- `docs/communication/schemas/rpc.batch.request.schema.json`
- `docs/communication/schemas/rpc.batch.response.schema.json`
- `docs/communication/schemas/agent.register.schema.json`
- `docs/communication/schemas/agent.profile.schema.json`
- `docs/communication/schemas/agent.capabilities.schema.json`
- `docs/communication/schemas/agent.ready.schema.json`

### Params por metodo

- [Source discovery](schemas/rpc.params.source-discovery.schema.json)
- [Source schema](schemas/rpc.params.source-schema.schema.json)
- [SQL operation execute](schemas/rpc.params.sql-operation-execute.schema.json)
- [SQL operation get/cancel](schemas/rpc.params.sql-operation-reference.schema.json)

- `docs/communication/schemas/rpc.params.sql-execute.schema.json`
- `docs/communication/schemas/rpc.params.sql-execute-batch.schema.json`
- `docs/communication/schemas/rpc.params.sql-bulk-insert.schema.json`
- `docs/communication/schemas/rpc.params.sql-cancel.schema.json`
- `docs/communication/schemas/rpc.params.agent-get-profile.schema.json`
- `docs/communication/schemas/rpc.params.agent-get-health.schema.json`
- `docs/communication/schemas/rpc.params.agent-action-run.schema.json`
- `docs/communication/schemas/rpc.params.agent-action-validate-run.schema.json`
- `docs/communication/schemas/rpc.params.agent-action-cancel.schema.json`
- `docs/communication/schemas/rpc.params.agent-action-get-execution.schema.json`
- `docs/communication/schemas/rpc.params.client-token-get-policy.schema.json`

### Result por metodo

- [Source discovery](schemas/rpc.result.source-discovery.schema.json)
- [Source schema](schemas/rpc.result.source-schema.schema.json)
- [SQL operation execute/get/cancel](schemas/rpc.result.sql-operation.schema.json)

- `docs/communication/schemas/rpc.result.sql-execute.schema.json`
- `docs/communication/schemas/rpc.result.sql-execute-batch.schema.json`
- `docs/communication/schemas/rpc.result.sql-bulk-insert.schema.json`
- `docs/communication/schemas/rpc.result.sql-cancel.schema.json`
- `docs/communication/schemas/rpc.result.agent-get-profile.schema.json`
- `docs/communication/schemas/rpc.result.agent-get-health.schema.json`
- `docs/communication/schemas/rpc.result.agent-action-cancel.schema.json`
- `docs/communication/schemas/rpc.result.agent-action-validate-run.schema.json`
- `docs/communication/schemas/rpc.result.agent-action-get-execution.schema.json`
- `docs/communication/schemas/rpc.result.client-token-get-policy.schema.json`

### Streaming

- `docs/communication/schemas/rpc.stream.chunk.schema.json`
- `docs/communication/schemas/rpc.stream.complete.schema.json`
- `docs/communication/schemas/rpc.stream.pull.schema.json`

### Frame fisico (PayloadFrame)

- `docs/communication/schemas/payload-frame.schema.json`

### Propostas / auxiliar (fora do `rpc.discover` ate o hub consumir)

- `docs/communication/schemas/auto_update_diagnostics.schema.json` — params de
  `agent.autoUpdate.diagnostics.push` (proposta; ver backlog).
- `docs/communication/schemas/silent_update_launcher_status.schema.json` —
  status do helper nativo de silent update (nao e metodo RPC Socket).

### OpenRPC

- `docs/communication/openrpc.json` — descoberta dos metodos via
  `rpc.discover`. Alteracoes neste arquivo sao validadas por
  `flutter test test/docs/openrpc_contract_test.dart` (versao do documento,
  metodos publicados, schemas referenciados e exemplos coerentes com os
  schemas em `docs/communication/schemas/`).
  Nota: `agent.action.run` reutiliza o schema de result de
  `agent.action.getExecution` no MVP.

### Fixtures de contrato (JSON-RPC)

- Amostras de fio para `agent.action.run`, `validateRun`, `cancel`, `getExecution`
  e erro remoto desligado: `test/fixtures/rpc/rpc_request_agent_action_*.json`,
  `test/fixtures/rpc/rpc_response_agent_action_*.json`.
- Validacao contra os schemas publicados: rode
  `flutter test test/docs/communication/contract_fixtures_test.dart` (envelope
  `rpc.request` / `rpc.response`, blocos `params` / `result` por schema de metodo
  e objeto `error` vs `rpc.error` quando presente).

## Referencias internas

- Modelos RPC: `lib/domain/protocol/`
- Dispatcher RPC: `lib/application/rpc/rpc_method_dispatcher.dart`
- Transporte: `lib/infrastructure/external_services/socket_io_transport_client_v2.dart`
- Negociacao: `lib/application/services/protocol_negotiator.dart`
- Guia de cliente: `docs/communication/socketio_client_binary_transport.md`
- Evolucao pendente: `docs/communication/socket_communication_backlog.md`
- Changelog historico: `docs/communication/socket_communication_roadmap.md`

## Faithful action read cancellation (development I/O v1)

The complete byte-bridge contract and executed development acceptance are
recorded in [Remote action I/O reference](action_io.md).
Planned implementation and acceptance are complete; the extension remains
disabled by default and production activation is not authorized by this record.

With exact `agentActions.io` v1 negotiated, the authenticated hub may send
`rpc:read.cancel` in a PayloadFrame containing exactly
`{"version":1,"request_id":<string-or-integer>}`. The ID retains its type and
matches the agent-side logical RPC body, not a relay route or execution ID.
The hub emits an uncompressed control of at most 1 KiB through the normal signing
codec, once, only after dispatch and to the same ready agent socket. It is not a
consumer-callable RPC, process cancellation, input closure, or acknowledgement.
Missing delivery leaves the original bounded read deadline in force; there is no
retry or process replay. The agent handles it outside ordinary dispatch slots,
requires current negotiation/generation, and cancels only unary read waits.
Early controls are bounded to 256 active/early entries and 30 seconds of monotonic
retention; disconnect invalidates held leases. Credential checks remain unchanged.
