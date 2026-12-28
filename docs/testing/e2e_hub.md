# E2E - Hub Socket.IO

[Agent login and URL handling](../communication/socket_communication_standard.md#hub-url-and-authentication) · [Connection checklist](../communication/readme.md#connect-the-desktop-agent)

Para testar a conexão, o registro assinado e as ações remotas, prepare um
[hub de testes](e2e_setup.md). Para validar `agent.action.*` sem conexão,
use os [testes locais de ações](e2e_actions.md). Os ensaios de carga da
auditoria usam arquivos temporários e simulam o banco e as conexões.

| Objetivo | Onde começar |
| --- | --- |
| Verificar a conexão e o registro | [Smoke](#smoke-hub_socket_live_e2e_testdart), [assinatura](#payloadframe-assinado) e [comandos](#executar) |
| Replace an installation and verify provisional cleanup | [Recovery checks and manual evidence](#agent-installation-recovery) |
| Investigar uma resposta sem registro de auditoria | [Correlação](#correlate-a-missing-event) e [disponibilidade do banco](#check-database-availability) |
| Conferir a recuperação após uma falha | [Retomada automática e quarentena](#verify-automatic-recovery) |
| Configurar a fila no hub | [Modos de gravação](#verify-the-hubs-persistent-audit-queue), [dimensionamento](#size-the-queue-per-hub-instance) e [alertas](#validate-alerts-before-deployment) |
| Reproduzir a carga em ambiente isolado | [Perfis de 40 minutos](#forty-minute-burst-and-relay-checks), [encerramento abrupto](#abrupt-exit-at-minute-20) e [latência dos handlers individuais](#individual-writes-with-longer-segments) |

## Agent installation recovery

On 2026-12-16 the operator reported a successful manual test of original
`agentId` recovery and automatic provisional cleanup with local Windows
build `1.9.6+5` (agent `0b7aca3f`) and hub `af5c912`. This records the
successful path only. The installer was a [local test build](../install/release_guide.md#instalador-local-para-testes).
The [release gates](../install/release_guide.md#release-eligibility) remain unchanged.

### Verify recovery and cleanup independently

Use a clean Windows VM, a dedicated test owner and a disposable PostgreSQL
hub with migrations `20261215190000_agent_installation_recovery` and
`20261215213000_provisional_cleanup`. Confirm the
[HTTP contract](../communication/socket_communication_standard.md#agent-installation-recovery)
on the running hub. A successful health check alone cannot verify recovery.

1. Start with a complete, valid test profile. Record the active original ID,
   CPF/CNPJ, installation version and client links. Close the old agent and
   wait for session release.
2. Connect the clean installation to the same hub as the same owner. Wait for
   registration and record the new ID. Complete the negotiated handshake,
   including `agent:ready` in explicit mode. Leave the provisional record empty.
   Do not grant access, issue client tokens or run client RPCs against it.
   Record whether the hub itself requests the profile.
3. Save the original document on the new installation. Expect **CPF/CNPJ já
   cadastrado**. Follow [the recovery procedure](../install/installation_guide.md#recover-the-original-agent-id)
   and let the original ID register within ten minutes.
4. Check the owner's full list and PostgreSQL `audit_events` separately.
   A successful recovery response does not confirm retirement. If the
   provisional record remains, run the [session checks](#provisional-session-checks).

| Outcome | Expected evidence |
| --- | --- |
| Original identity recovered | Original ID and links remain. The installation version increases by one. `agent.installation.recovered` references the original ID. |
| Provisional ID retired | The new ID disappears from the list. `agent.provisional.retired` references that ID with the matching `originalAgentId` and `installationVersion`. |

### Provisional session checks

The [hub deployment](../communication/socket_communication_roadmap.md#provisional-cleanup-after-reconnect--2026-12-16)
included both fixes. The remaining manual check with local installer
`1.9.6+5` needs a fresh provisional ID. Between steps 2 and 3 of the
[recovery procedure](#verify-recovery-and-cleanup-independently), verify
the automatic profile request, restart the agent and confirm a successful
token refresh and new registration. A password login alone leaves the
refresh path untested. Check both identities and their audit events.
No post-deployment manual result is recorded here.

The [Dart regression](../../test/integration/hub_installation_recovery_live_e2e_test.dart)
uses the agent's HTTP clients, Socket.IO data source and framed transport with
mock secure storage. It completes `agent:ready`, answers the hub's automatic
`agent.getProfile` with an incomplete-profile error, disconnects, refreshes
the session and repeats registration and profile sync. It then checks the
document conflict, recovery, removal from the full owner list, rejection of
the retired session's refresh and a new login with the stored credential.

On 2026-12-16 separate loopback runs used synthetic data and PostgreSQL
16.16 with 46 hub migrations. Database checks were performed outside the
Dart test. The original profile stayed at version 6 and the installation
version advanced from 0 to 1 in each case.

| Hub under test | Provisional rows left | Retired IDs | Recovery events | Retirement events |
| --- | ---: | ---: | ---: | ---: |
| Baseline `a197241` | 1 | 0 | 1 | 0 |
| Same revision with local profile sync and refresh fixes | 0 | 1 | 1 | 1 |
| Corrected hub with an extra external `agent.getProfile` dispatch | 1 | 0 | 1 | 0 |
| Corrected hub with a profile revision linked to the provisional ID | 1 | 0 | 1 | 0 |

The last two rows are separate negative controls. The harness verified the
external RPC reply in one run and the retained revision in the other. In
each case the positive test's removal assertion failed as expected, and the
database confirmed that the protected ID was preserved.

To repeat, prepare a disposable PostgreSQL hub on `http://127.0.0.1:<port>`
with unsigned test frames and a dedicated owner whose email ends in `.test`.
Seed a complete offline original CNPJ profile at installation version zero.
Supply a temporary JSON file outside source control containing `url` (origin
only), `email`, `password`, `agentId` and `document` (digits only). This test
rotates the original credential. Use a fresh fixture for every run.

After [native preparation](e2e_setup.md#executar), run in a test shell.

```powershell
$env:RUN_LIVE_HUB_RECOVERY_TESTS = 'true'
$env:E2E_HUB_RECOVERY_FIXTURE = 'C:\path\to\disposable-fixture.json'
flutter test --no-pub --reporter expanded test/integration/hub_installation_recovery_live_e2e_test.dart
```

Confirm the test ran without a skip, verify both audit events and dispose of
the fixture and database. Never record tokens, secrets or hashes. For the
negative control, issue a separate client `agent.getProfile` against a fresh
provisional ID. This must prevent retirement even when the method and
parameters match the automatic request.

### Additional checks

- Restart the recovered agent and verify it reconnects under the original ID
  without another version increment. Verify the superseded installation is denied.
- With a fresh fixture, leave the original online. Expect `SESSION_ACTIVE`
  and no change of identity. Cancel on a wrong document or company.
- List an active original with a document but incomplete contact or address
  fields. The first catalog check should block the recovery POST. In a separate
  test, fail only the second catalog read and verify the existing credential
  can resume recovery once the catalog is available.
- Repeat with a dependency on the provisional record. Verify the original
  recovers while the provisional ID stays listed without a retirement event.
- For a lost response, use the [client tests](../../test/infrastructure/external_services/installation_recovery_client_test.dart)
  and [dialog and controller tests](../../test/presentation/pages/installation_recovery_test.dart)
  to check resumption and confirmation without rotating a live installation.

## Smoke (`hub_socket_live_e2e_test.dart`)

O [teste de conexão](../../test/integration/hub_socket_live_e2e_test.dart)
usa `SocketDataSource` para autenticar o WebSocket com o token no namespace
`/agents` e desconecta antes do registro. O teste assinado verifica a resposta
`agent:capabilities`. Para confirmar `agent:ready` e a continuidade da sessão,
siga o [roteiro do agente](../communication/readme.md#connect-the-desktop-agent).
Confira se o teste selecionado foi executado. Um teste ignorado por falta
de configuração deixa essa etapa pendente.

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `RUN_LIVE_HUB_TESTS` | Sim | `true` para executar este teste |
| `E2E_HUB_URL` | Sim | URL base do hub (`ensureAgentsNamespaceUrl` acrescenta `/agents` se faltar) |
| `E2E_HUB_TOKEN` | Sim | Token de agente enviado no auth do handshake Socket.IO |

## PayloadFrame assinado

O teste assinado usa a mesma URL e o mesmo token do teste de conexão.
Ele envia `agent:register` com assinatura HMAC e verifica a assinatura de
`agent:capabilities` com a chave compartilhada com o hub.

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `RUN_LIVE_HUB_SIGNING_TESTS` | Sim | `true` para executar o handshake assinado |
| `E2E_HUB_AGENT_ID` | Não | Identificador do agente no registro. O padrão é `codex-live-agent`. Use o ID associado ao token. |
| `PAYLOAD_SIGNING_KEY_ID` | Sim* | `key_id` ativo compartilhado com o hub |
| `PAYLOAD_SIGNING_ACTIVE_KEY_ID` | Sim* | Alternativa para selecionar o `key_id` ativo |
| `PAYLOAD_SIGNING_KEY` | Sim | Segredo HMAC compartilhado com o hub |
| `E2E_HUB_IS_LOCAL` | Nao | `true`: trata a URL como Hub local no preflight de assinatura |
| `E2E_HUB_ALLOW_E2E_DEV_ON_REMOTE` | Nao | `true`: desliga o bloqueio `e2e-dev` vs Hub remoto (so diagnostico; nao usar em CI) |

\* Defina `PAYLOAD_SIGNING_ACTIVE_KEY_ID` ou `PAYLOAD_SIGNING_KEY_ID`.

## Preflight: `validate_live_hub_agent_actions_env.dart`

```bash
dart run tool/e2e/validate_live_hub_agent_actions_env.dart
```

Imprime checklist `[ok]`/`[ ]` sem expor segredos.

| Codigo | Significado |
| ------ | ----------- |
| `0` | Variaveis obrigatorias presentes; sem bloqueios nem avisos (pronto para live). |
| `1` | Variaveis em falta **ou** preflight bloqueante (JWT expirado; `e2e-dev` + Hub remoto com `RUN_LIVE_HUB_SIGNING_TESTS=true`; etc.). |
| `2` | Variaveis ok; ha avisos nao bloqueantes (ex.: JWT expira em breve; `e2e-dev` + remoto quando assinatura live esta desligada). |

CI: `flutter_ci.yml` (e os workflows de release via
`tool/release/release_preflight.py`) roda
`flutter test --exclude-tags "live || slow || perf"`. Nenhum workflow roda os
testes live do Hub; eles sao opt-in local via `.env`.

Nao coloque o token em logs.

## Onde obter os valores (desenvolvimento local)

| Variavel | Fonte usual |
| -------- | ----------- |
| `E2E_HUB_URL` | Mesma URL do hub que o Plug Agente usa na UI (Socket.IO); o teste acrescenta `/agents` se faltar. Ex.: `wss://host/hub` ou `https://host:port`. |
| `E2E_HUB_TOKEN` | Token do agente no hub (login/registro do agente no painel ou API de agente do hub). |
| `PAYLOAD_SIGNING_KEY_ID` / `PAYLOAD_SIGNING_ACTIVE_KEY_ID` | `key_id` ativo configurado no servidor hub para `PayloadFrame`. |
| `PAYLOAD_SIGNING_KEY` | Segredo HMAC correspondente no hub (deve ser **identico** no agente e no hub). |

### Monorepo local

Se voce desenvolve o monorepo, alinhe a partir de `../plug_server/.env`:

```bash
dart run tool/e2e/promote_e2e_signing_from_monorepo_env.dart
```

### Hub sem chaves HMAC (dev local)

Gera um par de teste e replica no `plug_server/.env`:

```bash
dart run tool/e2e/generate_dev_e2e_signing.dart
dart run tool/e2e/generate_dev_e2e_signing.dart --write
```

Com `--write`, preenche chaves vazias em `plug_agente/.env` e, se existir
no monorepo, em `../plug_server/.env`.

> Nao use `e2e-dev` contra um Hub remoto de producao — o connect Socket.IO
> pode passar, mas `agent:capabilities` assinado estoura timeout ate o par
> HMAC coincidir com o servidor.

Se `validate_live_hub_agent_actions_env.dart` terminar com codigo `1` por
`e2e-dev` + URL remota com assinatura ligada, copie `PAYLOAD_SIGNING_*` do
`.env` do hub em deploy (`promote_e2e_signing_from_monorepo_env.dart` ou
painel **Config -> WebSocket** + `export_e2e_secrets_from_local.dart`). Com
codigo `2`, corrija avisos (renove o JWT) antes de uma corrida longa.

## Executar

```bash
# Smoke (so URL + token, sem assinatura PayloadFrame):
flutter test test/integration/hub_socket_live_e2e_test.dart \
  --name "should connect to agents namespace"

# Smoke assinatura (`agent:register` -> `agent:capabilities`, exige HMAC igual ao hub):
flutter test test/integration/hub_socket_live_e2e_test.dart \
  --name "signed PayloadFrame"
```

Alinhe o agent id do register assinado com o agente do token:

```bash
dart run tool/e2e/suggest_e2e_hub_from_local_config.dart --apply-agent-id
```

Se o smoke falhar com `jwt expired`, renove `E2E_HUB_TOKEN` (login no app
em **Config** ou token do admin do hub):

```bash
dart run tool/e2e/fetch_e2e_hub_token_from_local_config.dart --apply-token --force
```

Alternativa sem abrir o app (credenciais de agente no `.env`):

```bash
# E2E_HUB_URL, E2E_HUB_AGENT_ID, E2E_HUB_USERNAME, E2E_HUB_PASSWORD
dart run tool/e2e/fetch_e2e_hub_token_from_local_config.dart --apply-token --force
```

`sync_e2e_hub_env_from_local.dart` passa `--force` automaticamente para
`export_e2e_secrets_from_local.dart` quando o JWT em `.env` ja expirou ou
quando o preflight detecta `e2e-dev` + Hub remoto.

### Sugestoes a partir do app instalado (Windows)

Se o Plug Agente ja esta configurado na UI:

```bash
dart run tool/e2e/suggest_e2e_hub_from_local_config.dart
dart run tool/e2e/suggest_e2e_hub_from_local_config.dart --apply-url
```

Le `agent_config.db` em `PlugAgente` e sugere `E2E_HUB_URL` (com `/agents`
quando necessario). Com `--apply-url`, grava so `E2E_HUB_URL` no `.env` se
a linha estiver vazia. Indica se ha `auth_token` ou credenciais salvas, mas
**nao** imprime token nem chaves HMAC.

Para preencher `E2E_HUB_TOKEN` automaticamente:

```bash
dart run tool/e2e/fetch_e2e_hub_token_from_local_config.dart --apply-token
```

Atalho (URL + token + validate):

```bash
dart run tool/e2e/sync_e2e_hub_env_from_local.dart
```

`PAYLOAD_SIGNING_KEY_ID` e `PAYLOAD_SIGNING_KEY` ainda precisam vir do hub
(ou da seccao de signing na UI), exceto export opt-in:

```bash
dart run tool/e2e/sync_e2e_hub_env_from_local.dart --export-secure
```

Requer login e signing configurados no app instalado (`plug_agente.exe`,
Windows). Le `%APPDATA%\com.se7esistemas\plug_agente\flutter_secure_storage.dat`
sem imprimir segredos. Se `payload_signing_keys_json` nao existir no
storage, configure signing na UI **Config** (WebSocket) ou copie
`PAYLOAD_SIGNING_*` do `.env` do hub.

## Hub `agent.action.*` (`hub_agent_action_rpc_live_e2e_test.dart`)

Homologacao opt-in do contrato remoto de acoes apos handshake assinado
(`agent:register` -> `agent:capabilities` -> `agent:ready`). Nao executa SQL
nem dispara execucao real no agente alem do que o hub enviar quando
`E2E_HUB_EXPECT_AGENT_ACTION_RPC` estiver ligado.

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `RUN_LIVE_HUB_AGENT_ACTION_RPC_TESTS` | Sim | `true` para nao ignorar este ficheiro (tag `live`) |
| `RUN_LIVE_HUB_TESTS` | Sim | Mesmo requisito da seccao smoke acima |
| `RUN_LIVE_HUB_SIGNING_TESTS` | Sim | Handshake com `PayloadFrame` assinado |
| `E2E_HUB_URL` / `E2E_HUB_TOKEN` | Sim | URL e token do agente no hub |
| `PAYLOAD_SIGNING_KEY_ID` / `PAYLOAD_SIGNING_KEY` | Sim* | Chaves HMAC partilhadas com o hub |
| `E2E_HUB_EXPECT_AGENT_ACTIONS_CAPABILITY` | No | Checks the hub's `capabilities.extensions.agentActions` offer. Requires `ENABLE_ACTION_IO_HOMOLOGATION=true` on the test hub. |
| `E2E_HUB_EXPECT_AGENT_ACTION_RPC` | Nao | `true`: apos `agent:ready`, aguarda ate 25s por um `rpc:request` com metodo `agent.action.*` |

```bash
flutter test test/integration/hub_agent_action_rpc_live_e2e_test.dart --tags live
```

The optional capability check verifies the hub's I/O v1 limits, catalog
version and deadline clock. The agent advertises its own methods, permissions
and execution limits during registration. Checking the hub offer alone does
not establish that the session negotiated I/O or that an action ran.
See [I/O activation](../communication/action_io.md#local-activation-for-manual-testing).

### Runners (Python)

```powershell
python tool/agent_actions/run_agent_actions_operational_gate.py
python tool/agent_actions/preflight_agent_actions_production.py
python tool/agent_actions/preflight_agent_actions_production.py --run-contract-tests
python tool/agent_actions/homologate_hub_agent_actions.py --run-contract-tests
python tool/agent_actions/homologate_hub_agent_actions.py --validate-live-env
python tool/agent_actions/homologate_hub_agent_actions.py --run-contract-tests --run-live-tests
python tool/agent_actions/homologate_hub_agent_actions.py --prepare-live-env --validate-live-env --run-contract-tests --run-live-tests
```

- `preflight_agent_actions_production.py` roda checks estaticos de
  producao (COM handler registry, consistencia live `.env` quando
  `RUN_LIVE_HUB_AGENT_ACTION_RPC_TESTS=true`). Use `--strict-com` antes de
  deploy quando `comObject` nao deve depender do stub (tambem aceito por
  `run_agent_actions_operational_gate.py`).
- `--run-contract-tests` roda o manifesto de contrato
  (`tool/agent_actions/manifests/agent_actions_contract_test_paths.txt`) e o manifesto UI
  (`tool/agent_actions/manifests/agent_actions_ui_test_paths.txt`) sem hub. Validacao dos
  manifestos: `agent_action_test_manifest_test.dart` e
  `agent_actions_ci_gate_paths_sync_test.dart`.
- `run_agent_actions_operational_gate.py` encadeia preflight + homologate
  com `--run-contract-tests`.
- `--prepare-live-env` executa, em sequencia:
  `sync_e2e_hub_env_from_local.dart --export-secure`,
  `promote_e2e_signing_from_monorepo_env.dart --force` (ou
  `generate_dev_e2e_signing.dart --write`), e
  `fetch_e2e_hub_token_from_local_config.dart --apply-token --force` (JWT
  expirado exige login na Config, credenciais salvas ou
  `E2E_HUB_USERNAME`/`E2E_HUB_PASSWORD` no `.env`).
- `--validate-live-env` roda `validate_live_hub_agent_actions_env.dart` antes
  de `--run-live-tests`.

CI: os mesmos manifestos rodam no job `agent-actions-gate`
(`.github/workflows/flutter_ci.yml`, passo **Agent actions homologation
gate**). Live Hub `agent.action.*` nao roda em CI.

Rollback operacional (flags, nao `.env`) e checklist de PR por tipo:
[seguranca_acoes.md](../implemente/acoes/seguranca_acoes.md). Riscos aceitos e
roteiro: [plano_acoes_agendadas_execucoes.md](../implemente/plano_acoes_agendadas_execucoes.md#riscos-aceitos-mvp-agente)
e [Roteiro operacional](../implemente/plano_acoes_agendadas_execucoes.md#roteiro-operacional).

## Push de diagnostico de auto-update (`test/live/auto_update_diagnostics_push_e2e_test.dart`)

Smoke opt-in (tag `live`) que envia o payload de diagnostico de auto-update
ao hub por HTTP e verifica a janela de throttle. Usa `RUN_LIVE_HUB_TESTS`,
`E2E_HUB_URL` e `E2E_HUB_TOKEN` (mesmas variaveis do smoke acima); o hub
precisa implementar o endpoint.

```bash
flutter test test/live/auto_update_diagnostics_push_e2e_test.dart --tags live
```

## Diagnosing hub audit warnings

On the unary relay path, the hub emits `relay:rpc.response` to the consumer
before scheduling the audit write. A failed audit check can leave a gap in
the hub history even when the response arrived. Check the consumer response
and [relay IDs](../communication/socket_communication_standard.md#relay-correlation-and-batch-delivery)
before investigating delivery. Never repeat a write solely because an audit
record is absent. For an uncertain SQL operation, follow
[outcome reconciliation](../communication/sql_operations.md#outcomes-and-cancellation).

### Correlate a missing event

On hubs with individual command auditing, identify the hub instance,
channel and UTC interval. Use a fresh UUID for each JSON-RPC item.

| Channel | Expected event in `audit_events` | Correlation |
| --- | --- | --- |
| `POST /api/v1/agents/commands` | One `rest:command.<outcome>` per item | Command UUID in `request_id`, HTTP request UUID in `trace_id` |
| `agents:command` | One `agents:command.<outcome>` per item | Command UUID in `request_id`, for both plain JSON and PayloadFrame |
| Unary relay | Separate `relay:rpc.request` and `relay:rpc.response` events | Conversation ID and hub request ID from `relay:rpc.accepted` |

An authenticated validation refusal can produce `invalid` without reaching
the agent. A successful HTTP or socket exchange can carry `rpc_error`.
Compare each result by ID, including in reordered batch responses. Do not
rely on free-form IDs, SQL text, parameters or tokens for correlation.

1. Match both the event type and request ID. Deduplicating by request ID
   alone would merge distinct relay events. The optional disk queue keeps
   UUID correlation fields and omits the payload, including method and RPC code.
2. Check `SOCKET_AUDIT_HIGH_VOLUME_SAMPLE_PERCENT` on the hub. It defaults
   to 25 in production and 100 elsewhere. The hub samples relay requests,
   responses and chunks independently. A sampled request can have no matching
   response row even when the consumer received it. Check
   `plug_socket_audit_writes_sample_skipped_total` alongside database errors.
3. For remote actions, check the [agent's local audit](../communication/socket_agent_actions.md#auditoria-remota-append-only-agentaction)
   separately. Keep credentials, command arguments and output out of diagnostics.

### Check database availability

| Hub log | Meaning and next check |
| --- | --- |
| `socket_audit_table_probe_failed` | Prisma could not check `public.audit_events`. Check database connectivity and any accompanying `prisma_error`. |
| `socket_audit_table_missing` | The probe, write or retention cleanup reported a missing table. Verify the target database and hub migration `20260317184000_add_audit_events`. |
| `socket_audit_spool_write_failed` | The database insert failed after the availability check. Check PostgreSQL and the pending file count. The same file can trigger this warning repeatedly. |
| `socket_audit_spool_failed` | The hub encountered a local storage error or isolated a file. Check disk access, free space, quarantine and dropped events on that instance. |

Hub builds with automatic recovery share one availability check per process
after a 30-second cooldown. The handling of pending events depends on hub
configuration. No agent setting changes this behavior.

| Hub configuration | During an outage | After recovery |
| --- | --- | --- |
| Empty `SOCKET_AUDIT_SPOOL_DIR` (default) | Failed checks discard pending writes. Inspect `plug_socket_audit_writes_skipped_table_missing_total`. | A later write, flush or cleanup checks availability. Only new events are recorded. |
| Persistent queue enabled | The hub stores selected metadata locally using the [configured write mode](#verify-the-hubs-persistent-audit-queue). | The hub retries pending files automatically, including after restart without new RPC traffic. |

### Verify the hub's persistent audit queue

On hub builds supporting this option, configure an absolute private
`SOCKET_AUDIT_SPOOL_DIR` on persistent storage, a stable `HUB_INSTANCE_ID`
unique to each writer and a positive `SOCKET_AUDIT_MAX_QUEUE`. Reuse the volume
and instance ID after restart. An ephemeral container filesystem cannot
preserve pending files across replacement.

| `SOCKET_AUDIT_SPOOL_IMMEDIATE` | When the hub records an event | Risk to monitor |
| --- | --- | --- |
| `false` (default) | The handler queues the event in memory. The writer persists batches on a later flush. | Abrupt termination can lose the entire unflushed queue. |
| `true` | The handler appends the event synchronously to a local `.wal` segment. PostgreSQL delivery runs separately. | Slow storage can delay other handlers. A completed append does not guarantee survival of a power failure. |

1. Track `plug_socket_audit_queued_events` (memory) and
   `plug_socket_audit_spool_files` (pending files) on the affected instance.
   In immediate mode, a zero memory count can coexist with a disk backlog.
2. After PostgreSQL recovers, check that pending files drain and
   `plug_socket_audit_writes_succeeded_total` rises. Each retry uses the
   original event UUID and timestamp. Duplicate IDs are skipped if the previous
   insert succeeded but its acknowledgment was lost. Only audit rows are retried.
3. Inspect `plug_socket_audit_spool_quarantined` even if the pending count
   reaches zero. The buffered writer flushes a temporary file before renaming it.
   Recovery can read complete temporary batches. Invalid batches are isolated
   as `.bad` files so valid batches can drain. Quarantined files still count
   toward `SOCKET_AUDIT_SPOOL_MAX_FILES` (default 512). Preserve them for
   restricted investigation.
4. Investigate increases in `plug_socket_audit_spool_errors_total` or
   `plug_socket_audit_writes_dropped_overflow_total`. Check directory permissions,
   free space and both queue limits. A crash before persistence, exhausted
   capacity or loss of the volume can still cause gaps. Do not infer delivery
   from audit counters alone.

### Verify automatic recovery

1. Identify the affected writer. After a restart, the hub looks under
   `SOCKET_AUDIT_SPOOL_DIR` in a subdirectory named by the SHA-256 hash of
   the trimmed `HUB_INSTANCE_ID`. A different ID can show an empty queue
   while the old files remain on disk. Keep one writer per identity.
2. Once PostgreSQL accepts inserts, leave the hub running. The startup
   scheduler starts the queue timer even without new RPCs. After a failed
   database delivery, the writer waits at least 30 seconds before retrying
   on a subsequent tick. Check for `scheduler_boot_failed` with scheduler
   `socket_audit_retention` if the backlog stays idle after startup.
3. Compare pending files, bytes and the age of the oldest event across
   several scrapes. The writer keeps a file until all its chunks succeed.
   A restart can resend confirmed chunks with the same IDs and timestamps.
   Prisma uses `skipDuplicates` against the audit primary key. Count unique
   audit IDs when checking completeness. The success and failure counters
   count submitted rows across attempts, including retries.
4. Check quarantine and overflow separately. If only the final WAL line
   lacks its newline, the writer delivers the preceding valid lines and
   quarantines the file. An invalid complete line can quarantine the entire
   segment. Preserve the original file for investigation. Never replay a
   business request to reconstruct an audit record.

**Disk failures require a separate check.** During the 30-second pause
after a local I/O failure, immediate mode counts new admissions as overflow.
Buffered mode can retain events up to its memory limit. Even after a
successful drain, inspect `plug_socket_audit_writes_dropped_overflow_total`
over the incident window on both sides of any process restart.

### Size the queue per hub instance

Measure **admitted events after sampling** during peak traffic. Include the
time to detect the outage, restore PostgreSQL, wait for the next retry and
start draining faster than new events arrive. Use a separate estimate for
each replica. The busiest replica can overflow while the others are idle.

**Immediate mode.** Measure segment growth across flushes. On the
[hub revision with longer segments](#individual-writes-with-longer-segments),
one file can hold several database batches. A flush seals a partially
filled segment. Check the deployed version before estimating file counts.

**Buffered mode.** The writer starts a new file for each nonempty batch. A partial file from
the previous cycle has no spare capacity for later events. With a 200 ms
flush interval, 48 events per batch and an empty 512-file queue, five
synthetic offline flushes per case gave these file counts.

| Events per cycle | Files per cycle | Approximate coverage at five cycles per second |
| ---: | ---: | ---: |
| 1 | 1 | 102 s |
| 48 | 1 | 102 s |
| 49 | 2 | 51 s |
| 240 | 5 | 20 s |

These estimates assume steady arrivals and no drain. Disk limits or existing
files can shorten the interval. For irregular traffic, measure the peak
file and byte growth rates directly. Divide remaining file slots by files
per second and remaining usable bytes by bytes per second. Use the shorter
time. Include quarantined files and reserve filesystem space for temporary
writes, block allocation and other processes.

For example, at ten files per second a five-minute outage needs 3,000 free
slots. To stay below a 70% warning threshold for that period, provision at
least 4,286 slots on an initially empty queue and check the byte budget
separately. The synthetic 49-event cycles used 14,996 bytes per cycle,
or about 21.5 MiB over five minutes. Real metadata sizes vary. The memory
queue covers delays writing to disk. Do not add its capacity to the disk
outage budget.

The following example is for a single **test hub** using that workload.
Set these values on the hub only. Replace the path and instance ID for each
writer. Recalculate for the deployment's peak rate and outage target.

```dotenv
HUB_INSTANCE_ID=hub-test-01
SOCKET_AUDIT_SPOOL_DIR=/var/lib/plug-audit
SOCKET_AUDIT_SPOOL_IMMEDIATE=false
SOCKET_AUDIT_SPOOL_MAX_FILES=5000
SOCKET_AUDIT_SPOOL_MAX_BYTES=67108864
SOCKET_AUDIT_MAX_QUEUE=50000
SOCKET_AUDIT_BATCH_MAX=48
SOCKET_AUDIT_BATCH_FLUSH_MS=200
```

The hub's separate `deploy/docker-compose.audit.example.yml` overlay uses
10,000 files and 512 MiB. It maps `AUDIT_INSTANCE_ID` to `HUB_INSTANCE_ID`
and expects an existing private mount at `/var/lib/plug-audit`. Check the
effective limits on the running instance before using either example.

The byte limit defaults to 64 MiB. It covers logical file sizes, including
quarantine. A batch that exceeds the remaining byte budget can be dropped
even when file slots remain. Verify that the largest expected batch fits.

### Monitor the queue

Scrape each hub instance directly every five seconds at `GET /metrics` or `GET /api/v1/metrics`
using an active administrator account. Keep the JWT in the monitoring
system's credential store. Verify that every expected target reports data.
An absent series is not evidence of an empty queue.

| Signal per instance | What to check |
| --- | --- |
| `plug_socket_audit_spool_enabled` | Expect 1 on every hub configured for persistence. Verify the scrape target and credentials if absent. |
| File utilization | Divide `plug_socket_audit_spool_files` plus `plug_socket_audit_spool_quarantined` by `plug_socket_audit_spool_max_files`. |
| Byte utilization | Divide `plug_socket_audit_spool_bytes` by `plug_socket_audit_spool_max_bytes`. Monitor actual free volume space and inodes separately. |
| Memory utilization | Divide `plug_socket_audit_queued_events` by `plug_socket_audit_spool_max_queue`. Check disk latency if memory grows while disk usage stays low. |
| `plug_socket_audit_spool_oldest_seconds` | Age of the oldest pending event in memory or on disk. Check PostgreSQL and the writer if it keeps growing. Quarantine has its own gauge. |

Budget for the metrics cache, scrape interval, rule evaluation, notification
delivery and operator response. At ten files per second, 30% of 512 slots
leaves about 15 seconds. A 30-second scrape interval alone can miss that
window. Increase capacity or shorten the detection and recovery path before
relying on a warning.

### Validate alerts before deployment

From the hub checkout, check the rule file and its synthetic tests.

```bash
promtool check rules docs/observability/alerts/socket_audit.yml
promtool test rules docs/observability/alerts/socket_audit.test.yml
```

Load only `socket_audit.yml` as a rule file. It evaluates every five seconds.
Set the **Prometheus target label** `audit_spool="required"` for each hub
that must persist audit events. Keep a distinct `instance` label per replica.
Check that service discovery still lists every expected instance. A removed
target can disappear from `up` entirely.

| Alert | Trigger and response |
| --- | --- |
| `PlugAuditCapacityWarning` / `PlugAuditCapacityCritical` | The highest of memory, file and byte usage reaches 70% or 90%. Identify the limiting resource and estimate time remaining. Restore draining or provision capacity before overflow. |
| `PlugAuditDelayed` | The oldest pending event reaches 15 seconds. Check database availability and whether the backlog drains after the retry interval. |
| `PlugAuditDiskError` / `PlugAuditQuarantine` | A storage error occurred in the last minute or an isolated file remains. Inspect permissions, storage and quarantined batches. |
| `PlugAuditDropped` | The overflow counter increased in the last minute. Record the affected instance and time window as a gap in the audit trail. |
| `PlugAuditUnavailable` | A required target is down or lacks an enabled queue. Check scrape authentication, instance configuration and the deployed hub version. |
| `PlugAuditVolumeLow` | The monitored filesystem is read-only or has under 20% available bytes or free inodes. Verify Node Exporter exposes the actual host mount and adapt the rule if the path differs. |

Confirm that the monitoring system routes warnings and critical alerts to
the intended responders in a test environment. Rule tests alone do not
verify notification delivery. Never replay an RPC to fill an audit gap.

### Test isolation and readiness

In `NODE_ENV=test`, the hub selects in-memory repositories when
`CONTAINER_PERSISTENCE_MODE` is `memory` or `auto`. With test isolation
and no disk queue, the hub skips socket audit writes, probes and retention.
Older hubs could log `prisma_error` on relay startup in this configuration.
Check `socket_audit.service.test.ts` for isolation and probe recovery.
An explicit spool still exercises delivery as in `socket_audit_durable.test.ts`.

For persistence checks, select `prisma` explicitly, migrate a disposable hub
database and keep it separate from the agent's ODBC database. Set relay
sampling to 100% for exact counts. Wait for the queue to drain, compare
the rows with caller and dispatcher IDs, then restart the hub on the same
database and verify the original rows before sending new commands.

Outside test mode, check `GET /api/v1/health/ready` on the hub. Its database
probe runs `SELECT 1`, which cannot establish that the audit table exists or
accepts writes. If PostgreSQL itself is unavailable, Prisma-backed agent login,
access checks and token renewal can also fail. Check those paths separately
from delivery on an already established session.

## Hub audit load tests

Use the profile matching the hub under test. The counts below assume
an empty volume, nine single events followed by a 951-event burst every
ten cycles, and no successful database writes during the outage.

| Profile at 96 events / 400 ms | Files after 40 virtual minutes | Recovery evidence |
| --- | ---: | --- |
| Buffered, controlled restart | 11,400 | [Final flush before shutdown](#controlled-restart-at-minute-20) |
| Immediate, 96 rows per segment | 11,400 | [Earlier process termination test](#abrupt-exit-at-minute-20) |
| Immediate, up to 480 rows per segment | 6,600 | [Individual calls and replay after lost acknowledgment](#individual-writes-with-longer-segments) |

Check response IDs, unique stored event IDs and remaining files separately.
These simulations pause traffic during process replacement. They establish
neither continuous availability through restart nor production latency.

### Audit outage load checks

Run the following from the sibling hub checkout with its development
dependencies installed. The tests use temporary storage and simulated database
operations. No agent credentials or production traffic are required.

```bash
node node_modules/vitest/vitest.mjs run --no-cache tests/unit/presentation/socket/hub/relay_audit_load.test.ts tests/unit/application/services/socket_audit_durable.test.ts
```

The relay test exercises the hub dispatch and response handlers with synthetic
`agent.getHealth` frames. Check the number of agent dispatches and correlated
consumer responses separately from the number of audit inserts. The local run
delivered all 2,814 calls once across baseline, two minutes of virtual database
failure, overflow and recovery. The intentionally small queue retained 2,452
audit records and dropped 362. Wall-clock p95 was 0.71 ms at baseline and
0.51 ms during the outage in one run. These in-process timings exclude the
network, desktop agent and PostgreSQL. They cannot predict production latency.

A separate queue-only exercise used the hub's `SocketAuditSpool`, real temporary
files, a simulated sink and virtual flush cycles. Each event represented a
relay response with UUID request, conversation and agent IDs. The first three
runs used 240 admitted events per second, 10,000 files, 512 MiB and a 50,000
event memory limit. The last two deliberately constrained one resource.

| Outage | Batch / interval | Constraint | Peak files | Recovered | Dropped |
| --- | --- | --- | ---: | ---: | ---: |
| 30 min | 48 / 200 ms | Compose example | 9,000 | 432,000 | 0 |
| 40 min | 48 / 200 ms | Compose example | 10,000 | 480,000 | 96,000 |
| 40 min | 96 / 400 ms | Longer flush interval | 6,000 | 576,000 | 0 |
| 2 min | 48 / 200 ms | 4 MiB | 285 | 13,680 | 15,120 |
| 1 min | 48 / 200 ms | 49 arrivals per cycle, 48 memory slots | 300 | 14,400 | 300 |

With five-second samples, `promtool` evaluated the actual hub rules against
the recorded queue measurements. For the 40-minute Compose case, the delay
alert fired at 15 seconds, capacity warning at 23 min 20 s and critical at
30 min. The first drop occurred at 33 min 20.2 s and the drop alert fired at
33 min 25 s. All tested alerts cleared after recovery and the counter lookback
window. A short memory spike can fall between scrapes. The overflow counter
still revealed losses in the 48-slot test.

The 96-event trial used more time in memory before persistence. Validate that
trade-off under burst traffic before adopting it. Both batch size and interval
matter. Increasing only the byte limit would not prevent file exhaustion.
The long runs checked unique IDs, event counts and empty queues after recovery.
They did not exercise concurrent RPC traffic during the entire outage.

### Forty-minute burst and relay checks

The hub's local peak overlay selects 96 events per database batch, a 400 ms flush
interval and **20,000 files**. Apply it after the 10,000-file audit overlay.
The byte limit remains 512 MiB and the memory limit remains 50,000 events.
Use a hub build that accepts `SOCKET_AUDIT_SPOOL_MAX_FILES=20000`. Older
builds reject values above 10,000. The general default remains 512 files.
Run these checks from the hub checkout with the peak test and overlay present. Compose only
validates the configuration. The test uses mocked sockets and Prisma,
temporary files and a virtual outage clock.

```powershell
$env:AUDIT_INSTANCE_ID = 'hub-qa-01'
docker compose --profile hub -f docker-compose.yml -f deploy/docker-compose.audit.example.yml -f deploy/docker-compose.audit.peak.example.yml config --quiet
$env:RUN_AUDIT_PEAK = '951'
try {
    node node_modules/vitest/vitest.mjs run --no-cache tests/unit/presentation/socket/hub/relay_audit_peak.test.ts
} finally {
    Remove-Item Env:RUN_AUDIT_PEAK
}
```

The test selects its settings independently of Compose. `RUN_AUDIT_PEAK=951`
selects the extreme case at 20,000 files. Use `RUN_AUDIT_PEAK=1` to repeat
the 288-event case at 10,000 files. Set `RUN_AUDIT_PEAK=restart` for the
[mid-outage restart](#controlled-restart-at-minute-20). On a hub checkout
with immediate journaling, use `RUN_AUDIT_PEAK=crash` for the
[abrupt exit](#abrupt-exit-at-minute-20). Use `RUN_AUDIT_PEAK=batch` to
compare [already available batches](#burst-latency-for-already-available-batches).
Verify that Vitest ran the selected test. Older checkouts may skip
unrecognized modes.

In the hub fixture, `crash` clears timers and reloads modules without
flushing at cycle 3,000. It simulates process replacement. The separate
[worker termination checks](#individual-writes-with-longer-segments)
exercise an actual process exit. Both use simulated Socket.IO and PostgreSQL.

At deployment, verify the effective file limit on each instance using
`plug_socket_audit_spool_max_files`.

In buffered mode, nine one-event cycles use nine files. The next cycle needs ten more for
951 events. Over 600 repetitions, the queue therefore needs 11,400 files.
Starting empty, this uses 57% of 20,000 and leaves 8,600 slots. Existing
pending or quarantined files reduce the available headroom. The 70% warning
starts at 14,000 occupied slots, including quarantine.

#### Recovery with the 20,000-file peak profile

The hub test sent one `agent.getHealth` call in each of 6,000 cycles. Synthetic
audit events filled the bursts. With the sink unavailable for 40 virtual
minutes, the queue reached 11,400 files and 115,787,400 bytes. Recovery
preserved all 576,000 outage records, including the 6,000 relay responses.
Every call received exactly one response. Both disk and memory queues emptied.

| Phase | Calls | Local p95 |
| --- | ---: | ---: |
| Before failure | 48 | 1.13 ms |
| During failure | 6,000 | 0.70 ms |
| Draining | 359 | 0.76 ms |

Draining took 7.31 seconds of wall time with a simulated database.
The 576,407 confirmed audit rows include the calls before and during
recovery. These numbers characterize the local handlers and temporary
volume. They do not establish live Socket.IO or PostgreSQL throughput.

An independent repeat checked every request ID, rejected duplicate event
IDs and sent 100 more calls after recovery. All 6,777 calls received one
response each (100 before, 6,000 during the outage, 577 during recovery and
100 after). The queue emptied in 6.05 seconds and confirmed 576,777 records
in total. Synthetic metadata and recovery cadence differed between runs.
With five-second samples, `promtool` confirmed the delay alert at 15 seconds
and a peak capacity ratio of 0.57. No capacity, disk error, quarantine or
overflow alert fired during the simulated outage.

#### Controlled restart at minute 20

Keep the same private persistent volume and stable `HUB_INSTANCE_ID`. Stop
the old writer before starting its replacement. The hub's restart test
recreates the audit service and relay handlers, then registers the simulated
agent and conversation again. It uses the same 951-event peak pattern.

| Checkpoint | Expected evidence |
| --- | --- |
| End of cycle 3,000 | The last 951 events arrive after the first shutdown flush. The final flush saves ten more batches, bringing the total to 5,700 files and 288,000 events. |
| Restart while PostgreSQL is still unavailable | The replacement opens the same 5,700 files before accepting the next cycle. The oldest event is 1,200 seconds old. |
| End of cycle 6,000 | The backlog reaches 11,400 files. Compare the 576,000 expected request IDs with the confirmed records after recovery. |
| After recovery | Verify unique event IDs, one response per RPC, zero queued events, zero pending files and no quarantine or overflow. Check that another restart makes no insert attempts. |

The restart run confirmed all 576,000 outage events plus 48 baseline and
303 recovery records. All 6,351 RPCs received one response each, including
6,000 calls during the outage. Local p95 was 0.52 ms before failure,
0.73 ms during the outage and 0.64 ms during the 6.20-second drain.
The virtual clock paused while the test recreated the handlers. It did
not measure calls made while the service was offline.

The hub stops its periodic writer before closing the transports. Closing
connections can enqueue further audit records. The shutdown path flushes
again after closing producers and before disconnecting Prisma. The drain
check now includes records still in memory. A drained process can still
have files awaiting PostgreSQL. Preserve those files across the restart.
Per-process counters reset, so retain observations from both processes.

A separate process test simulated a lost database acknowledgment after the
first successful insert. The next attempt reused the same event ID and
timestamp. The simulated unique key suppressed the duplicate. This retry
applies only to the audit insert.

#### Abrupt exit at minute 20

Enable immediate writes in a disposable hub with
`SOCKET_AUDIT_SPOOL_IMMEDIATE=true`. This mode needs
a private, persistent `SOCKET_AUDIT_SPOOL_DIR` and a stable, exclusive
`HUB_INSTANCE_ID`. Verify support in the running build. The peak profile
alone does not enable this option. The hub appends each admitted event to
a local `.wal` segment synchronously. Check the segment size in the build
under test. The [longer segments](#individual-writes-with-longer-segments)
can span multiple database batches.
Delivery to PostgreSQL remains asynchronous. Monitor disk errors, overflow,
quarantine and relay latency even when the in-memory queue reads zero.

For a process-level check, terminate the disposable writer immediately
after admission of event 288,000 in cycle 3,000, without stopping timers
or flushing. Start another process on the same volume, complete the next
3,000 cycles offline and simulate a lost acknowledgment after the first
successful insert. Retry the same audit IDs after 30 seconds. Compare
every request ID and timestamp and verify that a third process finds no
pending files or inserts. Never replay the underlying RPC for this check.

Earlier runs with 96 rows per segment on Windows with Node 26.15.0 used real temporary
files, separate processes and a simulated database. Both runs generated
576,000 events over 40 virtual minutes.

| Admission mode | In memory at exit | Files reopened | Unique rows recovered | Missing |
| --- | ---: | ---: | ---: | ---: |
| Buffered | 951 | 5,690 | 575,049 | 951 |
| Immediate, one open file per segment | 0 | 5,700 | 576,000 | 0 |

The immediate run peaked at 11,400 files and 115,776,000 bytes. One
insert was retried and the simulated unique key suppressed the duplicate.
No overflow, quarantine or pending files remained.

In a separate relay run, each of 600 bursts overlapped a health RPC.
All 6,616 RPCs received one response each (48 before, 6,000 offline,
568 during recovery). The sink confirmed 576,616 unique events. Local
p95 was 1.35 ms before failure, 18.13 ms across the outage, 24.71 ms
for burst calls alone and 1.34 ms during the 11.85-second drain. The
slowest burst call took 162.01 ms. A paired 250-call check per mode
measured burst p95 of 3.76 ms buffered and 19.10 ms immediate. Allow
for this latency cost when evaluating the target volume and workload.

The relay fixture recreates handlers and registers a simulated agent.
Measure calls that overlap the 950 additional admissions separately from
calls that finish before them. A restart interrupts a real socket. Verify
fresh authenticated registration and readiness before resuming traffic.
Neither test covers loss of power, disk failure or a crash partway through
an individual write.

#### Latency after optimizing immediate writes

The follow-up hub build validates metadata against the UUID pattern and
the allowed enum values, reuses an ISO timestamp within the same
millisecond and encodes each row once. Both versions write immediately
and keep one descriptor open per segment. Use `RUN_AUDIT_PEAK=crash`
with a fixture that starts the health RPC before admitting the other
950 records and reports `burstP95` and `burstMax`.

Two independent comparison sequences ran the original, optimized,
optimized and original implementations in that order. Each run covered
40 virtual minutes and 600 overlapping peaks. The table pools all 2,400
burst calls per version, including slow runs.

| Burst RPC metric | Original immediate writes | Optimized immediate writes |
| --- | ---: | ---: |
| Median | 14.57 ms | 13.42 ms |
| p95 | 23.13 ms | 24.71 ms |
| p99 | 63.42 ms | 65.06 ms |
| Maximum | 160.20 ms | 179.13 ms |
| Calls above 100 ms | 7 | 7 |

The median fell by 7.9%. Individual run p95 ranged from 20.44 to
46.71 ms before and 17.90 to 59.11 ms after the change. The pooled
results do not establish a tail latency improvement. Check the burst
distribution separately on the target volume before enabling this mode.

All 25,276 optimized RPCs received one response each. The four runs
confirmed 2,305,276 unique audit records in total, including warm-up
and recovery traffic. Each run checked IDs independently. A separate
process kill on the optimized build recovered all 576,000 outage
events, suppressed one duplicate attempt after a lost acknowledgment
and left no work for a third process.

#### Burst latency for already available batches

The local hub's `recordSocketAuditEvents(inputs)` writes up to 96 rows
per immediate write when the caller already has a group of events.
It respects the remaining segment capacity and configured limits.
The reviewed relay handlers call `recordSocketAuditEvent` individually.
Do not hold individual events in memory to assemble a group. The measured
gain applies only to producers that already own a batch.

Compare `crash` and `batch` in the hub fixture. An earlier Windows
experiment with 96-row segments used two worker processes per run and terminated the
first one without a flush at cycle 3,000. Restore the virtual clock
before registering the simulated agent in the second process. That build
had 5,700 files on restart and 11,400 before recovery.

Four 40-minute virtual outages ran in individual, batch, batch, individual
order. Each burst overlapped one health RPC with 950 synthetic records.
The two modes included input creation in the timing. The table pools
1,200 burst calls per mode using nearest-rank percentiles.

| Admission of the 950 records | p95 | p99 | Maximum | RPC replies / calls |
| --- | ---: | ---: | ---: | ---: |
| Individual | 43.08 ms | 64.04 ms | 95.74 ms | 12,933 / 12,933 |
| Already available batch | 13.67 ms | 18.36 ms | 58.84 ms | 12,897 / 12,897 |

Individual runs varied from 22.81 to 50.37 ms at p95 and 25.57 to
71.55 ms at p99. Batch runs ranged from 12.53 to 14.50 ms at p95 and
18.32 to 18.36 ms at p99. Each run recovered all 576,000 outage events
without duplicates. RPC totals include warm-up and calls during drainage,
whose duration varied. The clock paused during replacement. These tests
do not measure 951 simultaneous clients or real network downtime.

#### Individual writes with longer segments

Hub revision `fca5007` changed the writer from `1308e12` to keep the file open across
up to five database batches in the 96-event profile. Each call to
`recordSocketAuditEvent` writes its own complete line before returning.
A flush closes the segment even if it is partly filled. There is no wait
for the next event. Database delivery remains capped at 96 rows per call.

With 480 rows per segment, a 951-event burst uses two files. Nine
single-event cycles and one burst use 11 files. With an empty volume,
expect 3,300 files at the restart and 6,600 after 40 minutes (33% of
20,000). The observed peak was 115,776,000 bytes. Retain the byte limit
and monitor both limits. The buffered profile still uses 11,400 files.

On 2026-12-15 the hub's `crash` fixture reproduced these counts with
80 simulated insert failures. It verified 576,000 outage records, 48
baseline records and 206 during recovery. All 6,254 RPCs had responses.
The sink received 576,254 unique audit IDs, with no missing requests,
overflow or files left on disk. The 600 bursts measured p95 of 13.76 ms
and p99 of 15.09 ms. Draining took 4.30 seconds. This run measured one
health RPC per cycle with synthetic audit traffic. The separate comparison
below also exercises 951 response handlers per burst.

The hub keeps the file until all its batches are acknowledged. A process
restart can replay an already committed prefix. Use stable audit IDs and
database uniqueness to verify the final row count. The hub's successful
write counter includes rows submitted with duplicate suppression.
In a separate recovery test, the process exited after committing the
second 96-row batch and before receiving its acknowledgment. The simulated
sink recognized 192 repeated IDs, retained 951 unique records and saw
no further writes on a third startup.

For each scenario, the independent Windows check ran the reference,
candidate, candidate and reference in sequence with Node 26.15.0.
Each run used a fresh temporary volume, a simulated database and mocked
Socket.IO connections. The first worker terminated itself at cycle 3,000
without a final flush. A second worker reopened the queue, registered
the simulated agent again and continued through recovery. The clock
paused during replacement. Each percentile below pools 1,200 burst
measurements per version across two 40-minute virtual outages.

- The health RPC scenario measures a call overlapping 950 individual
  audit admissions. Use `RUN_AUDIT_PEAK=crash` for the corresponding
  workload in the hub fixture. The independent check additionally kills
  the worker process.
- The response handler scenario prepares 951 routes and frames before
  timing 951 separate calls to `handleAgentRpcResponse` through the next
  event loop turn. It verifies the response IDs and payloads. Only the
  test fixture raises concurrency limits to 1,024 to hold the routes.
  The measurement covers the whole burst and excludes route setup.

| Timed operation | Rows per segment | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: |
| Health RPC under load | 96 | 16.91 ms | 21.12 ms | 91.48 ms |
| Health RPC under load | 480 | 11.94 ms | 13.34 ms | 68.16 ms |
| Forward all 951 responses | 96 | 42.82 ms | 81.81 ms | 125.25 ms |
| Forward all 951 responses | 480 | 19.50 ms | 30.93 ms | 41.18 ms |

The two reference runs for the full burst varied considerably at p99
(49.43 and 94.43 ms). The candidate measured 30.60 and 31.55 ms.
Seven reference bursts exceeded 100 ms and no candidate burst did.
During drainage, health RPC p95 rose from 0.58 to 0.69 ms in the first
scenario and from 0.56 to 0.57 ms in the second.

Each run recovered all 576,000 outage events without duplicate IDs.
Across both candidate runs of the response handler scenario, the fixture
verified 1,152,459 responses and the same number of unique audit rows,
including warm-up and recovery. These local timings exclude network
latency and downtime while the worker is replaced.

#### Earlier results with 10,000 files

Each profile generated 576,000 admitted events in 6,000 cycles at the same
average rate of 240 events/s. Limits were 10,000 files, 512 MiB and 50,000
events in memory. Each sequence below repeats throughout the outage. Alert
times are minutes and seconds from the start, evaluated with `promtool` on
five-second samples from separate queue runs.

| Events per 400 ms cycle | Files used | First warning / critical | Recovered | Dropped |
| --- | ---: | --- | ---: | ---: |
| Four cycles of 48, then 288 | 8,400 | 33:20 / none | 576,000 | 0 |
| Four cycles of 47, then 292 | 9,600 | 29:10 / 37:30 | 576,000 | 0 |
| Nine cycles of 1, then 951 | 10,000 | 24:40 / 31:40 | 504,966 | 71,034 |

The 288-event burst fits three full files. A burst of 292 needs a fourth
file even though the preceding cycles each contain one fewer event. For
the 951-event profile, the first drop occurred at 35:06.8 and the overflow
alert fired at 35:10. Increasing the byte budget alone cannot fix this.

The 288 and 951 profiles also ran through the relay. Each outage cycle
included one `agent.getHealth` call. Synthetic audit events filled the rest
of the cycle. Additional calls continued while the queue drained.

| Peak | RPCs before / during / draining | Local p95 in ms by phase | Drain time |
| --- | --- | --- | ---: |
| 288 (hub peak test) | 48 / 6,000 / 546 | 1.79 / 1.19 / 1.22 | 11.53 s |
| 951 (separate stress test) | 100 / 6,000 / 1,359 | 0.95 / 1.10 / 1.44 | 15.47 s |

All calls had one dispatch and one correlated response. Both queues ended
empty. The stress test shows that successful RPC delivery can coexist with
audit loss. Recovery traffic used different cadences across runs. Validate
the expected burst distribution and disk speed before selecting this profile.
The measurements exclude real network, desktop and database latency.
