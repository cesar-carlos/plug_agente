# Configuracao de Testes E2E

Indice central dos testes E2E e de integracao do agente. Os detalhes por
familia de teste (variaveis, comandos, troubleshooting) estao em subdocs
dedicados; este arquivo concentra pre-requisitos, preflight e como rodar.

## Pre-requisitos

For opt-in suites, start from [.env.example](../../.env.example) only when
`.env` is absent. Keep existing local settings and credentials private.

```powershell
if (-not (Test-Path -LiteralPath .env)) { Copy-Item -LiteralPath .env.example -Destination .env }
```

Configure only the test families you intend to run. For local checks without
a live service, go straight to [native preparation](#executar).

## Subdocs por familia

| Familia | Subdoc | Quando consultar |
| --- | --- | --- |
| API HTTP | [e2e_api.md](e2e_api.md) | Login/refresh contra hub real |
| Hub Socket.IO | [e2e_hub.md](e2e_hub.md) | Smoke do canal, `PayloadFrame` assinado, contrato `agent.action.*` live, push de diagnostico de auto-update |
| Acoes (`agent.action.*`) | [e2e_actions.md](e2e_actions.md) | Stub COM, retencao de acoes, runner elevado Windows, linha de comando |
| ODBC | [e2e_odbc.md](e2e_odbc.md) | Streaming, RPC, DML perf/bulk/stress, queue burst, lock contention, benchmarks |
| Auto-start Windows (registro real) | [Secao abaixo](#auto-start-windows-registro-real) | Adapters Win32 do `Run`/`StartupApproved` em HKCU |
| Concorrencia da fila SQL | [sql_queue_concurrency_tests.md](sql_queue_concurrency_tests.md) | Estrategia de testes da `SqlExecutionQueue` |
| Single instance Windows | [single_instance_multiuser.md](single_instance_multiuser.md) | Cenarios manuais multi-usuario |

## Verificar configuracao

Antes de rodar os testes, valide o `.env`:

```bash
dart run tool/e2e/check_e2e_env.dart
```

O script exibe quais variaveis estao definidas e quais testes serao
executados ou ignorados. Pode ser executado de qualquer diretorio. Flags
opcionais para gate de CI (saem com codigo `1` se a familia nao estiver
configurada): `--fail-if-missing-odbc`, `--fail-if-missing-live-api`,
`--fail-if-missing-hub`.

Preflights especificos:

- ODBC (wrapper operacional + worksheet): [e2e_odbc.md](e2e_odbc.md#fluxo-operacional-completo)
- Hub `agent.action.*` live: [e2e_hub.md](e2e_hub.md#preflight-validate_live_hub_agent_actions_envdart)

### Agent-actions operational gate (local / CI)

Faithful remote I/O has a separate
[acceptance matrix and reproduction procedures](../communication/action_io.md).
The operational gate below covers its contract and UI manifests; it does not
replace the private hub/native/desktop scenarios or physical-volume exhaustion.
For the latter, use `tool/homologation/action_io_full_volume.ps1` from an
administrative PowerShell. It creates a bounded disposable VHD and retains
`test.log` plus `result.json` on success after dismounting. Missing privileges,
skipped live scenarios and static analysis alone are not homologation.

Acoes agendadas (`agent.action.*`) tem gate dedicado sem Hub real:

```bash
python tool/agent_actions/run_agent_actions_operational_gate.py
```

Encadeia preflight estatico + testes dos manifestos
`tool/agent_actions/manifests/agent_actions_{contract,ui}_test_paths.txt`.
Flags, wrappers individuais e homologacao live contra Hub real ficam em
[e2e_hub.md](e2e_hub.md#runners-python); status e roteiro em
[plano_acoes_agendadas_execucoes.md](../implemente/plano_acoes_agendadas_execucoes.md#roteiro-operacional).

### Elevated action runner e COM stub

Homologacao manual do helper elevado (build, UAC, tarefa agendada) e do stub
COM (`AGENT_ACTION_COM_STUB_*`): ver [e2e_actions.md](e2e_actions.md).

## Auto-start Windows (registro real)

`test/integration/windows_startup_registry_live_e2e_test.dart` exercita os
adapters Win32 de leitura/escrita do `Run` e do overlay `StartupApproved`
contra o registro real. Usa um valor temporario em HKCU com nome unico por
teste (a entrada instalada "Plug Agente" nunca e tocada) e remove no
teardown. Escopos de maquina so sao lidos (esperado: ausente ou acesso
negado). **Opt-in, somente Windows.**

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `RUN_LIVE_STARTUP_REGISTRY_TESTS` | Sim | `true` para executar (fora do Windows o teste e sempre ignorado) |

```bash
flutter test test/integration/windows_startup_registry_live_e2e_test.dart
```

## Executar

From the repository root, resolve dependencies and prepare the native library
for the exact package in [pubspec.lock](../../pubspec.lock). The [preparation
script](../../tool/odbc/prepare_package_native.py) verifies the release checksum
and stores the library under `build/odbc-native/packages/`. Repeat these steps
after changing the lockfile or opening a new shell.

### Windows PowerShell

```powershell
flutter pub get
if ($LASTEXITCODE -ne 0) { throw 'Dependency resolution failed' }
$native = python tool/odbc/prepare_package_native.py
if ($LASTEXITCODE -ne 0 -or $native -notmatch '^Published odbc_fast native asset: (.+)$') {
    throw 'Native ODBC preparation failed'
}
$env:ODBC_FAST_NATIVE_LIBRARY = (Resolve-Path -LiteralPath $Matches[1] -ErrorAction Stop).Path
```

### Linux

On Ubuntu install the ODBC headers and the native build dependencies of
`cnativeapi` before running Flutter tests, even for headless suites.

```bash
sudo apt-get update
sudo apt-get install -y unixodbc-dev pkg-config libgtk-3-dev libx11-dev libxi-dev
pkg-config --exists gtk+-3.0 x11 xi
```

In Bash, use the absolute path printed by the preparation script.

```bash
flutter pub get &&
  native=$(python3 tool/odbc/prepare_package_native.py) &&
  library=$(printf '%s\n' "$native" | sed -n 's/^Published odbc_fast native asset: //p') &&
  test -f "$library" &&
  export ODBC_FAST_NATIVE_LIBRARY="$library"
```

The installer build prepares the library automatically. CI uses `--github-env`
to pass its path to later steps.

### Flutter suites

```bash
# Suite rapida: exclui testes marcados como live/slow/perf
flutter test --exclude-tags "live || slow || perf"

# Suite completa, incluindo marcados (pode falhar se opt-ins estiverem ligados sem .env adequado)
flutter test

# Heap and CPU diagnostics require the VM Service. Run both explicitly.
flutter test --enable-vmservice --concurrency 1 test/tool/benchmark_vm_diagnostics_test.dart test/infrastructure/codecs/transport_diagnostics_benchmark_test.dart

# Testes de integracao marcados com a tag live
flutter test --tags live test/integration/
```

`--tags live` so seleciona testes marcados; o teste de auto-start acima nao
usa tag e roda pelo caminho do arquivo. Comandos por familia ficam nos
subdocs correspondentes. Testes que dependem de variaveis nao definidas sao
**ignorados** (skip) com mensagem explicativa.

## Referencias do harness

- `test/helpers/e2e_env.dart` — helper `E2EEnv` para acesso as variaveis
- `test/helpers/odbc_e2e_coverage_sql.dart` — DDL/DML por dialeto para E2E ODBC
- `test/helpers/odbc_e2e_row_assertions.dart` — leitura de colunas ODBC case-insensitive nos testes
- `test/helpers/odbc_e2e_rpc_harness.dart` — gateway real + `RpcMethodDispatcher` para E2E RPC
- `.env.example` — template das variaveis E2E/integracao

## Notas

- **`.env` nos testes Flutter:** o `E2EEnv` localiza a raiz do projeto
  (sobe diretorios ate achar `pubspec.yaml`) e le `.env` via sistema de
  arquivos + `flutter_dotenv.loadFromString` (nao usa assets do
  `pubspec.yaml`). Valores ausentes caem em `Platform.environment`.
- **`check_e2e_env` vs `E2EEnv`:** o script `tool/e2e/check_e2e_env.dart` roda
  com `dart run` (sem `dart:ui`) e usa um parser de linhas equivalente ao
  caso comum `chave=valor` (primeiro `=` separa chave e valor). Para
  entradas exoticas, a fonte de verdade nos testes e o `E2EEnv`.
- **Benchmarks:** variaveis de benchmark (`ODBC_E2E_BENCHMARK_*`,
  `ODBC_BENCH_CONNECTION_STRING`, `BENCHMARK_GATEWAY_ENCODING`,
  `SOCKET_TRANSPORT_BENCHMARK_*`, `PAYLOAD_FRAME_BENCHMARK_*`) nao entram no
  `E2EEnv` nem no `check_e2e_env.dart`. Runner e opt-ins em
  [e2e_odbc.md](e2e_odbc.md#benchmarks).


### Persona SQL mandatory homologation

The dedicated tool/homologation/sql_operation_four_engines_test.dart matrix
requires an explicit private fixture manifest for PostgreSQL, SQL Server and
SQL Anywhere. Its four-engine filename is historical; Firebird is unsupported. Unlike
optional legacy E2E tests, a missing environment is a failure, not a skip.
It never reads .env or registered user sources. Run through the MCP
scripts/run-four-engine-homologation.ps1 after creating dedicated databases;
see [SQL operations](../communication/sql_operations.md) for scope and restrictions.

SQL Anywhere fixtures must first be provisioned explicitly by the fixture DBA
with tool/sql_anywhere_source_identity.sql. The matrix never creates/repairs
that marker. The dedicated sql_anywhere_source_identity_test.dart runner also
tests minimum grants, restart, restore preserving UUID and offline copy re-enrollment.
MCP script run-sql-anywhere-identity-homologation.ps1 creates only a new private
temporary fixture; never point these tests at a registered source.

For the 1.9.0+1 local results, scope and remaining blockers, see the
[real-engine matrix](../communication/sql_operations.md#mandatory-real-engine-matrix).
