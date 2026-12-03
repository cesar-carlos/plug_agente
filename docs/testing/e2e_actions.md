# E2E - Actions (`agent.action.*`)

Cobre setup local de homologacao para acoes agendadas: linha de comando,
stub COM, retencao de historico/auditoria e runner elevado Windows. Para o
canal Hub Socket.IO (handshake assinado, contrato remoto), ver
[e2e_hub.md](e2e_hub.md).

Index geral: [e2e_setup.md](e2e_setup.md).

## Faithful remote I/O v1

The negotiated, default-off byte bridge has its own
[runtime reference and acceptance evidence](../communication/action_io.md).
Use its private hub/desktop controllers for initial and interactive input,
resumable output, credential rotation/revocation, native interruption and
recovery. The local operational gate executes the contract/UI manifests;
successful local tests do not replace those live scenarios.

Faithful sessions use the dedicated encrypted journal for deduplication and
retention, rather than the legacy RPC cache settings below. Output expires
after 24 hours following confirmed termination, while deduplication survives
at least three days; active or unknown sessions do not expire automatically.
The physical-volume procedure requires a new bounded private VHD and Windows
administrator privileges. See the acceptance record for the exact command,
retained evidence and current pending status.

## Linha de comando (Windows)

`commandLine` so roda por execucao manual na UI local; Hub, scheduler e
lifecycle a rejeitam (regras de contexto e segredos em
[socket_agent_actions.md](../communication/socket_agent_actions.md#execucao-local-de-processos)).
Em homologacao Windows, valide cancelamento e timeout com um processo-filho
observavel: o Job Object deve encerrar a arvore inteira. Timeout so muda o
historico para Timeout depois que `ActiveProcessCount` chega a zero; o banner
"em execucao" e o X permanecem enquanto o processo ainda aparece no
Gerenciador de Tarefas. `cmd /c start /b` nao e sucesso com filho vivo: o
teste nativo exige contagem zero antes de `succeeded`. Nao varrer o Windows
pelo nome da imagem. Confirme tambem que nenhum path, PID, comando ou segredo
aparece no snapshot de health. Para automacao prefira o tipo `executable` com
argumentos estruturados.

## COM actions (homologation stub)

Execucao COM local exige handlers em `ComObjectInvocationRegistry`. Sem
handlers de producao, use o stub opt-in (refletido em
`agent.getHealth -> com_object_invocation_ready` e no aviso da pagina
**Acoes** quando o count e zero).

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `AGENT_ACTION_COM_STUB_ENABLED` | Sim | `true` para registrar `ComObjectStubInvocationHandler` no startup |
| `AGENT_ACTION_COM_STUB_PROG_ID` | Sim | ProgID permitido pelo stub (ex.: `AgentAction.Test`) |
| `AGENT_ACTION_COM_STUB_MEMBER_NAME` | Sim | Nome do membro (ex.: `Ping`) |

Reinicie o agente apos mudar essas variaveis. O InfoBar da UI desaparece
quando `com_object_handlers_registered_count > 0`.

`dart run tool/e2e/check_e2e_env.dart` reporta se as variaveis do stub estao
completas.

## Retencao de acoes (purge local)

Os timers de purge no bootstrap usam `AgentActionRetentionSettings`
(precedencia: valores salvos na UI **Acoes -> Retencao de dados** > variaveis
de ambiente > defaults).

| Variavel | Default | Descricao |
| -------- | ------- | --------- |
| `AGENT_ACTION_EXECUTION_RETENTION_DAYS` | `3` | Historico de execucoes terminais (`CleanupAgentActionExecutions`) |
| `AGENT_ACTION_REMOTE_AUDIT_RETENTION_DAYS` | `90` | Auditoria remota append-only (`CleanupExpiredAgentActionRemoteAudit`) |
| `AGENT_ACTION_CAPTURED_OUTPUT_RETENTION_HOURS` | `24` | Limpeza de stdout/stderr em linhas antigas (`CleanupAgentActionCapturedOutput`; maximo = retencao de execucao em horas) |
| `AGENT_ACTION_RPC_IDEMPOTENCY_CACHE_TTL_SECONDS` | `min(execucao, 24h)` | TTL do cache Drift para `agent.action.run` / `validateRun` |

Chaves persistidas na instalacao (via `IAppSettingsStore`):
`agent_action_execution_retention_days`,
`agent_action_remote_audit_retention_days`,
`agent_action_captured_output_retention_hours`.

Timestamps de `agent.action.getExecution` saem em UTC no wire
([socket_agent_actions.md](../communication/socket_agent_actions.md)); a UI
local formata com `toLocal()`.

## Elevated action runner (Windows, homologacao manual)

O helper elevado **nao** usa `E2EEnv` nem testes `live` automatizados neste
ciclo. Valide em maquina Windows com UAC.

| Passo | Comando / configuracao |
| ----- | ---------------------- |
| Pre-flight (script) | `python tool/elevated/homologate_elevated_runner.py --build` (opcional: `--run-unit-tests` para testes Dart sem UAC) |
| Build do helper | `python tool/elevated/build_elevated_runner.py` usa `dart build cli` (hooks nativos sqlite3 3.x; nao `dart compile exe`) e copia `plug_agente_elevated_runner.exe` + sidecars para `build\elevated_runner\` e `build\windows\x64\runner\Release` se existir |
| Path opcional | `ELEVATED_ACTION_RUNNER_EXE=C:\caminho\plug_agente_elevated_runner.exe` no `.env` quando o exe nao estiver ao lado do `plug_agente.exe` |
| Habilitar na app | Feature flag **Elevated agent actions** (`FeatureFlags.enableElevatedAgentActions` / preferencias) |
| Preparar na UI | Pagina **Acoes** -> InfoBar "Preparar executor elevado" (registra tarefa `PlugAgente\ElevatedActionRunner`) |
| Teste unitario (sem UAC) | `flutter test test/infrastructure/actions/elevated_action_runner_installer_test.dart test/application/actions/elevated_agent_action_execution_service_test.dart` |

Artefatos bridge sob o diretorio de dados do app:
`agent_actions/elevated/{requests,status,cancel,materialized}`.
O helper so publica status terminal depois que `ActiveProcessCount` chega a
zero. Cancelamento do agente espera esse arquivo; nao grava `killed` local.

## Cross-references

- Contrato wire: [socket_agent_actions.md](../communication/socket_agent_actions.md)
- Entry-point RPC no agente: [contrato_remoto.md](../implemente/acoes/contrato_remoto.md)
- Flags, rollback, controles: [seguranca_acoes.md](../implemente/acoes/seguranca_acoes.md)
- UI: [ui_acoes.md](../implemente/acoes/ui_acoes.md)
- Plano vivo (status, RA, threat baseline): [plano_acoes_agendadas_execucoes.md](../implemente/plano_acoes_agendadas_execucoes.md)
