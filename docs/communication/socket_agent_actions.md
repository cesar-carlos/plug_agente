# Plug JSON-RPC - `agent.action.*` (Implemented)

Detalhamento dos metodos JSON-RPC para acoes agendadas/remotas. Este
documento e parte do contrato canonico — as regras gerais de envelope, batch,
streaming, autenticacao, transporte e signing continuam em
[`socket_communication_standard.md`](socket_communication_standard.md).

Todos os metodos abaixo dependem da feature flag
`enableRemoteAgentActions`. Quando desligada, qualquer metodo `agent.action.*`
responde `-32002` com `reason` `agent_actions_remote_disabled`.

All `agent.action.*` methods require a non-null JSON-RPC `id`. Notifications
are rejected before execution with internal reason
`notification_not_allowed`; with the strict notification contract
enabled, no `rpc:response` is emitted. Send an `id` to receive the outcome.

Implementacao no agente: `lib/application/rpc/rpc_method_dispatcher.dart` +
use cases em `lib/application/use_cases/`. Tabela de auditoria append-only:
Drift `agent_action_remote_audit`. Capability:
`AgentActionsRemoteCapabilityBuilder`.

## Ações publicadas com definição vinculada (F07)

O Hub e o agente negociam `extensions.actionDefinitionGuard = 1` na sessão
que recebe o comando. Para `agent.action.validateRun` e `agent.action.run`,
envie `expected_definition_hash` com os 64 caracteres hexadecimais minúsculos
do SHA-256 da definição aprovada, sem o prefixo `sha256:`. O resultado preserva
o prefixo em `definition_snapshot_hash`. A prévia retorna
`definition_guard_version = 1` e não reserva o direito de execução.

Exige requisição individual com identificação, autorização de token Client
ativa, escopo da operação e lista explícita `agent_actions.action_ids`.
A extensão exclui I/O interativo e execução elevada. O agente confere a ação
do gatilho remoto, recalcula o hash na admissão e volta a conferir a definição
ao sair da fila. A versão executada é a mesma que passou pela admissão. O hash
identifica o cadastro, sem atestar bytes de executáveis externos.

A primeira admissão cria a tabela auxiliar SQLite `action_guard_keys_v1` se
necessário. O resumo da chave de idempotência é gravado na mesma transação
da execução em fila. Apenas uma admissão pode consumir a chave. A resposta
inicial `queued` não confirma o efeito. Consulte `getExecution` com saída
desligada. Em caso de resposta perdida, consulte `validateRun` com a mesma
chave para localizar o ID quando disponível. Não reenvie o comando. A guarda
desativa tentativas automáticas e o cache RPC legado. O expurgo do histórico
preserva o resumo da chave e impede nova admissão. A perda do armazenamento
local invalida essa garantia e exige conciliação externa.

## Escopo: contrato legado e I/O fiel

As seções de run/validateRun/getExecution/cancel abaixo descrevem o fluxo legado
quando não há seleção de I/O fiel. Cache RPC por sessão, TTL textual e autorização
condicionada à flag legada não definem as garantias da extensão I/O.

O modo fiel exige negociação exata de `agentActions.io` v1, opt-in local
`enableActionIo` (default off), ação salva/aprovada e credencial local vigente.
A autorização é obrigatória, inclusive quando a autorização legada estiver
desabilitada: Client estável, vínculo ao agente, escopos e allowlist são revalidados.
A idempotência usa identidade persistente e journal próprio; não depende da sessão
socket nem permite replay automático após reinício. Output expira após 24 horas;
metadados de deduplicação permanecem por pelo menos três dias após término.

`run` e `validateRun` aceitam `io` e a mesma seleção de `trigger_id`.
`agent.action.sendInput`, `agent.action.closeInput`,
`agent.action.getInputStatus`, `agent.action.readIo` e
`agent.action.findExecution` compõem a ponte opaca de bytes. Entrada fiel não
é contexto de negócio, parâmetro de comando nem expansão de placeholders.
Veja [I/O fiel](action_io.md) para estados, limites, segurança e recuperação, e
[OpenRPC](openrpc.json) para os schemas canônicos de cada método.

## Execucao local de processos

- Acoes de linha de comando executam uma unica linha por `cmd.exe /C`; quebras
  de linha, caracteres nulos e comandos acima do limite do Windows sao
  rejeitados no preflight. Use uma acao de script para fluxos multiline.
- Acoes `commandLine` sao um modo legado/avancado e somente podem ser iniciadas
  manualmente pela UI local; Hub, scheduler e lifecycle as rejeitam mesmo que a
  acao esteja aprovada para remoto. Prefira `executable` com argumentos
  estruturados.
- Para contexto em `commandLine`, os modos `argument` e `file` exigem exatamente
  um `${context_path}` no comando. O arquivo e canonicalizado antes da
  substituicao, o caminho resolvido nunca entra em preview/log/resposta, e
  definicoes legadas que dependiam de anexo implicito falham com mensagem de
  migracao. `environment` e `stdin` continuam com seus contratos proprios.
- `${secret:...}` nao e permitido na linha de comando livre. Use stdin ou uma
  variavel de ambiente autorizada; os demais tipos estruturados preservam seus
  placeholders de segredo e a rechecagem de padroes perigosos apos resolucao.
- No Windows cada processo local e associado a um Job Object antes de ser
  publicado como ativo. O Job usa `KILL_ON_JOB_CLOSE` e um teto de commit de
  2 GiB. Esse teto nao explica um Executor de cerca de 200 MB e nao faz parte
  do contrato de tempo. Cancelamento, timeout e falha de stdin pedem
  `TerminateJobObject` e so concluem depois que o processo raiz sai e
  `ActiveProcessCount` chega a zero. Uma saida limpa do processo raiz nao mata
  os descendentes: a execucao continua `running` ate a arvore esvaziar ou o
  operador cancelar ou um timeout com encerramento habilitado vencer.
  O runner elevado tambem verifica timeout e cancelamento nessa espera.
  `timedOut` so e persistido com a arvore morta. Se o kill
  falhar e o processo continuar vivo, a execucao permanece `running`, a fila
  nao libera a vaga (`retainUnconfirmedExecution`) e a UI mantem o chip e o X,
  com `ACTION_KILL_FAILED` no log. O cancelamento que depois confirma a morte
  libera essa vaga; enquanto a contagem falhar, a parada segue disponivel.
- Filho de `start` / `start /b` permanece no Job desta sessao. Processo criado
  fora do Job (WMI, Agendador de Tarefas, COM) nao e procurado pelo nome da
  imagem. O PID gravado e o processo direto (interpretador ou `Executor.exe`
  no tipo developer), nao um neto. Depois de crash, o boot so tenta esse PID,
  com checagem de identidade, e nao reatacha pipes. `onAppExit: leaveRunning`
  continua opt-in; o proximo boot interrompe a linha e tenta o PID raiz.
  Definicao ausente no encerramento nao assume leaveRunning: o tipo da
  execucao decide se ha processo, e o cancelamento segue o runner local ou
  elevado. Email e COM continuam sem arvore.
- Acoes novas usam 30 minutos (`limits.defaultMaxRuntimeSeconds` = 1800). O
  teto de gravacao e execucao e 24 horas (`limits.maxMaxRuntimeSeconds` =
  86400), chave aditiva que um Hub antigo pode ignorar.
  `AGENT_ACTION_MAX_RUNTIME_SECONDS` abaixa esse teto (1..86400) e nao muda o
  default. Acoes ja salvas nao sao migradas: um Transmissor de horas so passa
  a valer depois que o operador editar a politica de tempo. No editor, novas
  acoes Executavel, Developer/Data7, Script e PowerShell desabilitam encerramento no timeout por padrao; nesse
  modo o runner normal nao limita a duracao nem falha apenas por excede-la.
  O valor configurado continua limitando inicializacao/preparo, e a drenagem
  final preserva sua janela limitada mesmo apos esse prazo. Acoes existentes
  preservam sua politica. Sessoes `action.io` tem prazo proprio.
- Script que dispara o Executor deve espera-lo (`Start-Process -Wait` ou
  chamada direta, sem `start`). Encerrar so o interpretador nao encerra um
  filho que tenha saido do Job. Email e COM nao tem arvore de processo; o
  timeout desses tipos nao usa este invariante.
- O timeout cobre a criacao do processo, preparo de stdin e execucao limitada.
  A drenagem final tem janela limitada propria. Drenagem com a arvore ainda viva
  nao completa a acao. Se a
  politica optar por nao encerrar o processo no timeout, a execucao permanece
  sob controle para cancelamento e nao recebe retry ate que o processo
  realmente termine. O runner elevado segue o mesmo contrato: terminate,
  espera a saida do raiz e `ActiveProcessCount` chegar a zero, e so entao
  fecha o Job e publica `timedOut` ou `killed`. O agente nao trata heartbeat
  velho como morte enquanto o helper ja publicou `running`; cancelamento
  grava o marcador e espera o status terminal do helper, sem inventar
  `killed` no arquivo. O marcador de cancel ecoa o nonce materializado; um
  segundo cancel (shutdown `cancelAll` e depois `onAppExit`) nao apaga esse
  nonce depois que o arquivo materializado ja foi removido. Sem nonce o
  helper ignora o marcador. Se o helper ainda nao publicou status, o cancel
  espera uma janela curta antes de tratar a execucao como nao iniciada.
  Definicao ausente nao usa PID zero como sinal de execucao elevada: a fila
  abortiva ao vivo decide. Se o helper morrer sem status e o heartbeat
  estiver velho, o aborto libera a vaga. `killMainProcessOnTimeout: false`
  espera a saida real em vez de marcar timeout. O timeout de criacao do
  processo local nao solta a vaga se o `Process` atrasado ainda estiver
  vivo: o controle permanece ate a saida ou o cancel. Se o future de start
  nunca completar dentro da janela curta, o kill continua fire-and-forget.
- A verificacao de padroes perigosos roda novamente apos resolver placeholders
  de segredo. Fluxos remotos, agendados e de ciclo de vida sempre bloqueiam
  correspondencias; o modo de aviso e restrito a execucao local confirmada.
  Diagnosticos e logs usam apenas previews e causas redigidas, nunca a linha de
  comando resolvida.
- `agent.getHealth` expoe apenas contadores agregados de spawn, timeout,
  terminacao/associacao da arvore, rejeicao de politica e falha de placeholder;
  nao expoe PID, paths, comando ou segredo.

## Metodo `agent.action.run`

- **Onde roda:** tratado no `RpcMethodDispatcher` e encaminhado a
`RunAgentActionViaRemoteTrigger`, que resolve um gatilho logico `remote`
habilitado e dispara a mesma fila da UI/scheduler via `DispatchAgentActionTrigger`.
- **Objetivo:** permitir que o Hub solicite a execucao de uma acao local ja
salva e aprovada para remoto **por meio de um gatilho remoto habilitado**. O
metodo nao aceita comando livre nem payload ad-hoc nesta fase e nao aguarda o
processo terminar.
- **Feature flag:** `enableRemoteAgentActions`. Quando desligada, o metodo
responde `-32002` com `reason` `agent_actions_remote_disabled`.
- **Params:** objeto obrigatorio com `action_id` e `idempotency_key`. Opcionalmente
aceita `trigger_id` quando a acao possui mais de um gatilho `remote` habilitado;
caso contrario o agente seleciona automaticamente o unico gatilho `remote`
habilitado. Opcionalmente aceita `trace_id` e `requested_by` para correlacao
(params tem precedencia sobre `meta.trace_id` / `meta.traceparent` e sobre o
requester derivado de meta). Aceita
`client_token` ou aliases `clientToken` / `auth` quando a autorizacao por token
estiver ativa. Contexto inline, `runtimeParameters` e demais chaves extras sao
rejeitados (`reason` `remote_context_not_supported`). Parametros de contexto
inline (`context`, `context_json`, `context_path`, `runtime_parameters`, etc.)
sao rejeitados no schema RPC antes do use case; `extensions.agentActions.supportsContext`
permanece `false` no MVP. Limite documentado para evolucao futura:
`limits.maxContextBytes` (default 256 KiB por acao salva, alinhado a
`ActionContextPolicy.maxContextBytes`). A chave de idempotencia e obrigatoria
para execucao remota e **nao** inclui `trace_id`/`requested_by` na fingerprint
RPC de idempotencia.
- **Rate limit:** opcional por escopo `agent_id` + metodo + `action_id` +
requester (`client_token`, `client_id` ou `hub`). Configuravel por env
`AGENT_ACTION_REMOTE_MAX_PER_MINUTE` (default **0**, sem limite) e
`AGENT_ACTION_REMOTE_MAX_SCOPE_KEYS` (default **8192**). Excesso retorna
`-32013` com `reason` `agent_action_remote_rate_limited`, `action_id`,
`method` e `retry_after_ms`. Retry com a mesma `idempotency_key` e o mesmo
payload permitido retorna a resposta/execucao cacheada antes de consumir nova
cota de rate limit. Acao sem gatilho `remote` habilitado (ou `trigger_id`
ambiguo/invalido) falha **antes** de consumir cota de rate limit.
- **Idempotencia (duas camadas):** (1) cache RPC SQLite (`{method}:{idempotency_key}`)
  quando `enableSocketIdempotency` esta ativo — TTL por entrada via
  `AGENT_ACTION_RPC_IDEMPOTENCY_CACHE_TTL_SECONDS` (padrao `min(retencao de
  historico de execucoes, 24 h)`; clamp 60 s..3 dias); (2) dedup de negocio em
  `agent_action_execution` por `action_id` + `idempotency_key` enquanto a linha
  existir (retencao `AGENT_ACTION_EXECUTION_RETENTION_DAYS`, padrao 3 dias).
  Fingerprint RPC inclui `runtime_instance_id` / `runtime_session_id` quando
  disponivel (evita replay entre boots).
- **Autorizacao propria:** quando `enableClientTokenAuthorization` estiver
ativa, `client_token` (ou aliases) e obrigatorio; ausencia retorna `-32001` com
`reason` `missing_client_token`. A policy resolvida precisa conter scope de acao `agent_actions.run` em
`payload.agent_actions.scopes`, `payload.agent_action_scopes` ou
`payload.token_scope`. A allowlist opcional de acoes pode ser informada em
`payload.agent_actions.action_ids`; ausente, o scope autoriza qualquer acao que
tambem esteja aprovada localmente. Tokens sem metadados de escopo de acao
(payload legado) continuam autorizados apos o SQL sintetico de autorizacao.
Negacao por escopo/allowlist retorna `-32002` com `reason`
`agent_action_permission_denied` e `data` incluindo `required_scope` e
`action_id` quando aplicavel.
- **Result:** objeto alinhado a
`docs/communication/schemas/rpc.result.agent-action-get-execution.schema.json`,
com snapshot seguro da execucao criada/reutilizada. Para nova execucao remota,
o retorno esperado e o status inicial (`queued` ou estado persistido
idempotente), e o Hub deve consultar `agent.action.getExecution` para acompanhar
`running`/terminal.
- **Erros:** comandos ad-hoc ou parametros extras sao rejeitados pelo schema;
acao inexistente retorna `execution_not_found` antes da conferencia do
gatilho; a mensagem cita `trigger_action_id` quando o `trigger_id` informado
pertence a outra acao. Acao existente sem gatilho `remote` habilitado retorna
`invalid_params` com `reason` `remote_trigger_required`; multiplos gatilhos
`remote` sem `trigger_id` retorna `remote_trigger_ambiguous`; `trigger_id`
invalido/desabilitado retorna `remote_trigger_action_mismatch`,
`remote_trigger_type_mismatch` ou `trigger_disabled`. A mensagem de
`remote_trigger_action_mismatch` inclui o `action_id` dono do gatilho. Acao nao aprovada para remoto, idempotencia ausente, fila
cheia, timeout e falhas de runner retornam erros estruturados via
`FailureToRpcErrorMapper`.
Reuso de `idempotency_key` com payload permitido diferente retorna
`invalid_params` com `reason` `remote_idempotency_fingerprint_mismatch`.
Excesso de chamadas remotas retorna `rate_limited` com `reason`
`agent_action_remote_rate_limited`.
Quando o subsistema de acoes estiver `starting`, `draining`, `maintenance`,
`disabled` ou `degraded` para o tipo solicitado, a chamada deve falhar antes de
enfileirar side effect.
- **Batch:** nao e permitido no MVP. Em JSON-RPC batch, o item retorna
`-32600` com `reason` `method_not_allowed_in_batch` antes de enfileirar.

## Metodo `agent.action.validateRun`

- **Onde roda:** tratado no `RpcMethodDispatcher` e encaminhado ao mesmo use case
local de execucao de acoes (`validateRemoteRun`), **sem** persistir execucao e
**sem** iniciar processo.
- **Objetivo:** permitir que o Hub faca preflight da mesma cadeia de gates de
`agent.action.run` (validacao de request, feature flags, definicao ativa,
aprovacao remota, estado operacional do subsistema, runner registrado,
idempotencia persistida ou em voo, e carga da fila) e receba um resumo seguro
antes de chamar `agent.action.run`.
- **Feature flag:** `enableRemoteAgentActions`. Quando desligada, o metodo
responde `-32002` com `reason` `agent_actions_remote_disabled`.
- **Params:** objeto obrigatorio com `action_id` e `idempotency_key` (mesma
semantica que `run`, incluindo `trace_id`/`requested_by` opcionais). Aceita
`client_token` ou aliases `clientToken` / `auth` quando a autorizacao por token
estiver ativa. Parametros extras sao rejeitados pelo schema publicado.
- **Rate limit:** opcional por escopo `agent_id` + metodo + `action_id` +
requester (`client_token`, `client_id` ou `hub`), com o mesmo mecanismo de
`agent.action.run` (inclui `metodo` = `agent.action.validateRun` na chave).
Configuravel por env `AGENT_ACTION_REMOTE_MAX_PER_MINUTE` (default **0**, sem
limite) e `AGENT_ACTION_REMOTE_MAX_SCOPE_KEYS` (default **8192**). Excesso
retorna `-32013` com `reason` `agent_action_remote_rate_limited`.
Gatilho `remote` ausente/ambiguo falha antes de consumir a cota, como em `run`.
- **Autorizacao propria:** quando `enableClientTokenAuthorization` estiver
ativa, `client_token` (ou aliases) e obrigatorio; ausencia retorna `-32001` com
`reason` `missing_client_token`. A policy precisa do scope
`agent_actions.validate_run` (alem de `agent_actions.run` quando for executar de
fato). Allowlist opcional por `action_id` segue a mesma regra de `run`.
- **Result:** objeto alinhado a
`docs/communication/schemas/rpc.result.agent-action-validate-run.schema.json`
(`valid`, `action_id`, `action_type`, `definition_snapshot_hash` opcional,
`would_replay_existing_execution`, `existing_execution_id` opcional).
- **Erros:** mesmos cenarios de negacao de `run` ate a admissao na fila (acao
inativa, remoto nao aprovado, idempotencia ausente para Hub, subsistema em
`starting`/`draining`/etc., fila cheia ou politica de concorrencia que rejeitaria
enqueue), mapeados via `FailureToRpcErrorMapper`. Nao ha cache de idempotencia
RPC separado para este metodo.
- **Batch:** permitido em JSON-RPC batch (sem efeito colateral), como
`agent.action.getExecution`. Itens `run`/`cancel` em batch continuam
rejeitados com `method_not_allowed_in_batch`.

## Metodo `agent.action.getExecution`

- **Onde roda:** tratado no `RpcMethodDispatcher` como metodo de negocio normal.
- **Objetivo:** retornar ao Hub um snapshot redigido de uma execucao de acao do
agente, sem expor comando bruto, argumentos sensiveis, stack trace ou valores
de segredo.
- **Feature flag:** `enableRemoteAgentActions`. Quando desligada, o metodo
responde `-32002` com `reason` `agent_actions_remote_disabled`.
- **Params:** objeto obrigatorio com `execution_id`. Opcionalmente aceita
`stdout_offset`, `stderr_offset` (offsets UTF-8 em bytes sobre stdout/stderr
redigidos ja persistidos) e `max_output_bytes` (tamanho maximo da janela por
stream; default `65536`, teto `524288`). Aceita `client_token` ou aliases
`clientToken` / `auth` quando a autorizacao por token estiver ativa. Quando
`enableClientTokenAuthorization` estiver ativa, ausencia de token retorna `-32001`
com `reason` `missing_client_token`. Com token, exige scope proprio
`agent_actions.read_execution`.
- **Batch:** permitido em JSON-RPC batch (read-only). Respeita o mesmo limite
de itens por batch e a validacao estrita de batch quando habilitados. Diferente
de `agent.action.run` e `agent.action.cancel`, que retornam `-32600` com
`reason` `method_not_allowed_in_batch` antes de executar efeito colateral.
`agent.action.validateRun` tambem e permitido em batch (preflight sem side
effect). O numero de itens read-only (`getExecution` + `validateRun`) no batch
nao pode exceder `extensions.agentActions.limits.maxReadMethodsPerBatch`
(default `32`, env `AGENT_ACTION_MAX_READ_RPC_PER_BATCH`); acima disso o batch
inteiro e rejeitado com `-32600` e `reason` `agent_action_batch_read_limit_exceeded`
(um unico erro de batch, sem dispatch parcial).
- **Result:** objeto alinhado a
`docs/communication/schemas/rpc.result.agent-action-get-execution.schema.json`,
com identificadores, status, timestamps, origem, processo, saida capturada ja
redigida (`output.stdout` / `output.stderr` com `text`, `utf8_total_bytes`,
`offset`, `next_offset`, `response_truncated` e `truncated` de armazenamento),
flags e failure segura (`code`, `phase`, `corrective_action`, `message`) quando
houver falha registrada. O Hub deve paginar com `next_offset` ate
`response_truncated` ser `false` em cada stream.
- **Rate limit:** mesma chave que `run` (`agent_id` + metodo + `action_id` da
execucao + requester), nao `execution_id`. Prefetch de autorizacao nao hidrata
stdout/stderr. Janelas `stdout`/`stderr` sao alinhadas a code units UTF-8 e
lidas so nos chunks Drift da faixa pedida.

Page boundaries preserve complete UTF-8 characters, including U+FEFF inside the
captured text. If the next character cannot fit in an exposed stream, the agent
returns invalid params (`-32602`, `failure_code: OUTPUT_WINDOW_TOO_SMALL`).
Keep both offsets and request at least four bytes per stream. Smaller windows
remain valid when the next character fits. Never loop on an unchanged offset.
- **Erros:** `execution_not_found` quando a execucao nao existir; erros de
token e rate limit usam o catalogo RPC padrao. A resposta nunca retorna o
comando bruto salvo na acao.

## Metadados de policy para `agent.action.*` (client token)

Quando `enableClientTokenAuthorization` estiver ativa, o Hub deve emitir tokens cuja
policy resolvida (`client_token.getPolicy` / payload persistido) declare escopos de
acao sem reutilizar `global_permissions` SQL (select/insert/...). Formas suportadas:

| Campinho | Formato | Efeito |
|--------|---------|--------|
| `payload.token_scope` | string ou lista | Escopos OAuth-style (`agent_actions.run`, `agent_actions.*`, etc.) |
| `payload.agent_action_scopes` | lista de strings | Mesma semantica de escopos |
| `payload.agent_actions.scopes` | lista de strings | Escopos no bloco de acoes |
| `payload.agent_actions.action_ids` | lista de strings | Allowlist opcional de `action_id`; quando presente, restringe run/validate/cancel/getExecution ao conjunto |

Escopos canonicos publicados em `extensions.agentActions.authorizationScopes` no
`agent:capabilities`. O agente ainda executa um SQL sintetico por metodo
(`AgentActionRpcConstants.clientTokenAuthorizationSql*`) para validar o token via
pipeline SQL existente; a checagem de escopo/allowlist ocorre **antes** desse SQL.

## Auditoria remota append-only (`agent.action.*`)

The agent records remote action events locally in Drift when
`enableAgentActionRemoteAudit` is enabled (default on). The hub records relay
events separately in PostgreSQL. A local action record can help establish
what the agent did during a hub audit outage. It cannot establish that the
consumer received a response or that the hub persisted its own event.
See [hub audit diagnostics](../testing/e2e_hub.md#diagnosing-hub-audit-warnings).

For a remote action, compare the execution ID, trace ID and UTC timestamps
with the request and response observed by the client. The hub can assign a
different [routing ID](socket_communication_standard.md#relay-correlation-and-batch-delivery).
Check `remote_audit_enabled` and, when present, `retention.remote_audit_days`
in the agent actions health section. The default local audit window is 90 days.
[Saved retention settings](../testing/e2e_actions.md#retencao-de-acoes-purge-local)
take precedence over the agent environment.

- **Por RPC:** `received` na entrada do handler e desfecho final `success`,
  `rpc_error`, `authorization_denied`, `notification_rejected` ou `rate_limited`
  (com `client_id`/`token_jti` quando a policy de client token foi resolvida).
  Negacoes de credencial ou gate remoto (`missing_client_token`,
  `agent_action_permission_denied`, `agent_actions_remote_disabled`,
  `agent_actions_feature_disabled`) usam `authorization_denied`; demais erros RPC
  usam `rpc_error`.
- **Por execucao remota:** `lifecycle_enqueued`, `lifecycle_started`,
  `lifecycle_cancel_requested` (cancel) e `lifecycle_finished` (status terminal
  em `reason_code`), somente para execucoes com origem `remoteHub`.

For `run`/`validateRun`, `params.trace_id` takes precedence over
`meta.trace_id`, then the trace ID extracted from `meta.traceparent`.
`params.requested_by` takes precedence over the requester derived from
`meta.request_id`, `meta.agent_id`, the JSON-RPC `id`, then `remote`.
There is no published `meta.requested_by` field. Business idempotency comes
from `params.idempotency_key`. These resolved values propagate to execution
and audit records; `getExecution`/`cancel` use envelope metadata for their audit
correlation rather than accepting extra correlation params.

## Metodo `agent.action.cancel`

- **Onde roda:** tratado no `RpcMethodDispatcher` e encaminhado ao use case
local `CancelAgentActionExecution`.
- **Objetivo:** cancelar uma execucao de acao `queued` ou `running` ja
registrada no Plug Agente. No Windows, processos locais associados a um Job
Object sao encerrados como arvore; em plataformas sem esse suporte, aplica-se o
fallback explicito do runtime ao processo controlado.
- **Feature flag:** `enableRemoteAgentActions`. Quando desligada, o metodo
responde `-32002` com `reason` `agent_actions_remote_disabled`.
- **Params:** objeto obrigatorio com `execution_id`. Aceita `client_token` ou
aliases `clientToken` / `auth` quando a autorizacao por token estiver ativa.
- **Autorizacao propria:** quando `enableClientTokenAuthorization` estiver
ativa, `client_token` (ou aliases) e obrigatorio; ausencia retorna `-32001` com
`reason` `missing_client_token`. Com token, exige scope `agent_actions.cancel` e
aplica allowlist opcional por actionId quando disponivel no payload de policy.
Prefetch da execucao para allowlist/auditoria nao hidrata captured output.
- **Rate limit:** chave `agent_id` + metodo + `action_id` da execucao +
requester (nao `execution_id`). Auditoria do desfecho inclui `action_id`.
- **Result:** objeto alinhado a
`docs/communication/schemas/rpc.result.agent-action-cancel.schema.json`, com
`cancelled`, `execution_id`, `status`, `reason` e snapshot redigido da execucao.
- **Erros:** diferencia `execution_not_found`, `already_finished`,
`agent_action_permission_denied` e `kill_failed`; falhas adicionais de fila ou
runner e rate limit usam o catalogo RPC seguro.
- **Batch:** nao e permitido no MVP. Em JSON-RPC batch, o item retorna
`-32600` com `reason` `method_not_allowed_in_batch` antes de cancelar.
