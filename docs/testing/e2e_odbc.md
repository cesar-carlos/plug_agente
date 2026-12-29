# E2E - ODBC

Testes E2E que dependem de DSN ODBC real. Cobrem streaming, RPC, DML
performance, bulk load, queue burst e lock contention.

Index geral: [e2e_setup.md](e2e_setup.md). Connection strings por driver:
[`docs/database/`](../database/readme.md).

## DSNs (`odbc_streaming_live_integration_test.dart` e demais)

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `ODBC_TEST_DSN` ou `ODBC_DSN` | SQL Anywhere | Connection string SQL Anywhere/Sybase |
| `ODBC_TEST_DSN_SQL_SERVER` ou `ODBC_DSN_SQL_SERVER` | SQL Server | Connection string SQL Server |
| `ODBC_TEST_DSN_POSTGRESQL` ou `ODBC_DSN_POSTGRESQL` | PostgreSQL | Connection string PostgreSQL |
| `ODBC_INTEGRATION_SMOKE_QUERY` | Nao | Query smoke (default: `SELECT 1`) |
| `ODBC_INTEGRATION_LONG_QUERY` | Cancelamento | Query longa para teste de cancelamento |
| `ODBC_INTEGRATION_LONG_QUERY_SQL_ANYWHERE` | Nao | Query longa especifica SQL Anywhere |
| `ODBC_SQL_ANYWHERE_TOP_START_AT_QUERY` | Nao | Query opcional para `odbc_sql_anywhere_top_start_at_live_test` (TOP/START AT) |
| `ODBC_INTEGRATION_LONG_QUERY_SQL_SERVER` | Nao | Query longa especifica SQL Server |
| `ODBC_INTEGRATION_LONG_QUERY_POSTGRESQL` | Nao | Query longa especifica PostgreSQL |

`E2EEnv.odbcLongQuery` escolhe a variavel consoante o DSN que o streaming
esta a usar: especifica do motor, senao cai em `ODBC_INTEGRATION_LONG_QUERY`
se existir.

Pelo menos um DSN deve estar definido para rodar os testes ODBC. O teste usa
o primeiro disponivel na ordem: SQL Anywhere -> SQL Server -> PostgreSQL.

## Descrição no PostgreSQL

O [teste do dispatcher](../../test/integration/odbc_postgresql_description_live_test.dart)
usa autorização simulada, a DLL publicada e um PostgreSQL descartável.
Use um banco vazio `e2e`, com psqlODBC Unicode, sem DSN de cliente.
Crie `public.plug_describe_fixture(id integer primary key, amount numeric(10,2), label varchar(48))`
com uma linha. Conceda ao usuário de teste apenas leitura da tabela e
execução de `pg_catalog.pg_control_system()` para verificar a origem.

Defina `RUN_POSTGRES_DESCRIPTION_FIXTURE=true` no processo de teste.
Em `ODBC_TEST_DSN_POSTGRESQL`, use o prefixo
`DSN=plugdesc_<12 dígitos hexadecimais minúsculos>;SERVER=127.0.0.1;PORT=<porta>;DATABASE=e2e;`
seguido das credenciais temporárias e `UseServerSidePrepare=1;Parse=0;`.
Aponte `ODBC_FAST_NATIVE_LIBRARY` para a DLL verificada pelo
[preparo nativo](e2e_setup.md#executar).

```powershell
flutter test --no-pub --tags live test/integration/odbc_postgresql_description_live_test.dart
```

Para verificar a ausência de execução, ative `log_min_duration_statement=0`
apenas nesse banco de teste. Filtre o log pelo SELECT de `id, amount, label`.
Exija um único Parse, sem Bind, Execute ou consulta simples. Use o SELECT
de `plug_probe` como controle positivo de execução. Os comandos de verificação
de sessão são esperados. Descarte banco, DSN e credenciais ao terminar.

### Guarded pages and named filters

For the optional second scenario in the same test, set
`RUN_GUARDED_SALES_FIXTURE=true` alongside the description flag. Grant
the disposable reader SELECT on the following synthetic table as well.

```sql
CREATE TABLE public.plug_sales_fixture (
  id integer PRIMARY KEY, company integer, branch integer, sale_date date,
  amount numeric(10,2) DEFAULT 10,
  large_id bigint DEFAULT 9007199254740993,
  exact_amount numeric(25,6) DEFAULT 1234567890123456789.123456
);
INSERT INTO public.plug_sales_fixture (id, company, branch, sale_date)
SELECT n, 1, 3, CASE WHEN n <= 1000 THEN DATE '2026-12-01' ELSE DATE '2026-12-31' END
FROM generate_series(1, 2501) n;
INSERT INTO public.plug_sales_fixture (id, company, branch, sale_date) VALUES
  (2502, 1, 9, '2026-12-20'), (2503, 1, 3, '2026-11-30'),
  (2504, 1, 3, '2027-01-01'), (2505, 2, 3, '2026-12-20');
```

Expect 1,000 + 1,000 + 501 distinct keys, exact decimal and large integer
strings, metadata for zero rows, no continuation at the exact size and
rejection of a changed branch before opening another connection. Check the
metadata statement separately from the intentional page reads.

Na validação local com PostgreSQL 17, psqlODBC Unicode 18.00.0010 x64 e
`odbc_fast` 5.2.0, o log registrou um Parse para a descrição, sem execução,
e uma execução para o controle. O teste verificou os metadados, a recusa
de coluna inexistente sem repetição e o fechamento das três conexões.
A negociação com um hub remoto fica fora deste teste.

## Datasets and SQL Anywhere

Revision 6, 2026-12-29. Agent `58dffeb1` with `odbc_fast` 5.3.1 implements
[protected pages and named filters](../communication/socket_communication_standard.md#guarded-select-v1).
The [hub plan](https://github.com/cesar-carlos/plug_server/blob/0d57480c7411f721eed151f3d86451e205109976/docs/integrations/plano_datasets.md)
tracks publication, access by channel and consumer acceptance. Datasets
is read-only. The agent's [separate INSERT and UPDATE permissions](../communication/socket_communication_standard.md#insert-and-update-permissions)
and [atomic plan checks](../communication/sql_operations.md#transaction-execution)
do not grant writes to a dataset.

| Verified separately | Evidence |
| --- | --- |
| Agent with disposable PostgreSQL 17.12 and SQL Server 2022 CU27 | The hub's Vendas projection and filters, each instance's `expectedSource` and no `max_rows` override returned 2,501 distinct keys and 25,010.00 in three pages on each engine. SQL Server used a separate restricted reader. |
| Hub `15e8d24` with PostgreSQL for persistence | A simulated agent returned synthetic sales over Socket.IO. This checked HTTP pagination and access control. |
| SQL Anywhere before the fixes | With streaming negotiated, a missing `max_rows` inherited 50,000 rows and the dispatcher rejected the page before opening a connection. The real 16 driver also rejected the table permission probe with SQLSTATE `42S22`. |

### Vendas with SQL Anywhere 16

On 2026-12-29 the local changes on agent `8b3cb8c5` and hub `0d57480`
passed a loopback test using HTTP, PostgreSQL hub persistence, Socket.IO,
the Flutter dispatcher, `odbc_fast` 5.3.1 and SQL Anywhere 16.0.0.2043
x64. The agent used an isolated test configuration and the native driver.
The [catalog regression](../../test/infrastructure/external_services/odbc_verified_query_test.dart)
checks the two permission keys independently. A separate native probe
accepted direct SELECT and refused missing SELECT and additional TRUNCATE.

| Page size | First requests | Continuations | One complete extraction |
| --- | ---: | ---: | --- |
| 1,000 | 52 | 97 | 1,000 + 1,000 + 501 |
| 250 | 1 | 10 | 10 × 250 + 1 |

Across the functional and load scenarios, all 160 SQL requests used the
[page budget](../communication/socket_communication_standard.md#guarded-select-v1)
on every page. All 160 request IDs were distinct. The agent verified source
and permissions before and after every read, rolled back all 160 read
transactions and closed all connections. The hub recorded 220 HTTP
requests including 29 expected rejections. Checks covered empty and exact
pages, cursor reuse, revocation and channel isolation.

This run covered synthetic Vendas through the API. SQL Anywhere 17,
customer projections, changing data during extraction and refresh through
Power BI Desktop or a gateway require separate evidence.

### Release comparison for guarded pages

On 2026-12-29, two Windows Flutter Release builds used the same isolated
entry point, DPAPI, Drift, HTTP Datasets, hub `971a7949` with PostgreSQL
16.15, Socket.IO and the native SQL Anywhere 16 fixture above. Build A
used `d518ea1f`. Build B added date normalization, grouped vault reads
and the bounded permission probe. Run A1, B1, B2, A2 with reversed profile
order in the second half. For each profile and build, discard four warmups
per round and pool 100 full extractions of 2,501 sales. Times are local
nearest-rank HTTP extraction latencies in milliseconds.

| Rows per page | Parallel extractions | Median A → B | p95 A → B | p99 A → B |
| ---: | ---: | ---: | ---: | ---: |
| 1,000 | 1 | 224 → 100 | 294 → 136 | 313 → 138 |
| 1,000 | 2 | 308 → 136 | 445 → 164 | 479 → 197 |
| 250 | 1 | 691 → 327 | 900 → 386 | 979 → 421 |
| 250 | 2 | 1,087 → 404 | 1,420 → 531 | 1,470 → 575 |

The first unpaced series stopped at the agent's 1,200 RPC/minute limit
after 1,199 SQL calls and one profile request. Repeat the complete series
with a 62-second rest between concurrency groups outside timing. This
measures bursts. Do not extrapolate sustained throughput. A1 overlapped
a compiler job. B2 against A2 alone reduced medians by 51–60%.

All 6,136 SQL IDs matched at both ends. The agent verified permissions
and identity twice per read and closed all connections after rollback.
The full run processed 2,204,880 rows including controls and warmups,
with 74 expected HTTP refusals. The offline
[guarded pages benchmark](../../test/tool/guarded_pages_benchmark_test.dart)
isolates the vault and normalization costs.

### Datasets admission and recovery

On 2026-12-29 the local rate-limit changes on agent `46e30b3e` and hub
`9abae0a` passed the Release fixture above. Test on one authenticated
socket with two separate synthetic tokens. Restrict sales to `bi.vendas`
and health to `agent_profile`. Check that neither token grants the other
permission. Do not increase the agent's [RPC window](../communication/socket_communication_standard.md#rate-limiting-e-cota-de-concorrencia-agent-side).

1. Share the hub's 960-page budget across consumers. At capacity, two
   continuations and one new request returned HTTP 429 without another
   SQL dispatch. After the window both cursors resumed once, within
   their original expiry. A second use returned 410.
2. In a fresh window send 1,200 authenticated health calls. The next
   sales request reached the agent but stopped before SQL. The agent
   returned `-32013` with `retry_after_ms` of 55,864. The hub sent
   `Retry-After: 56` and refused another consumer during that wait.
3. After the advertised delay, new extractions at 250 and 1,000 rows
   succeeded without reconnecting. Check the wait against the actual
   response on each run. Never assume a dispatched cursor is reusable.

All 987 SQL request IDs matched. The 986 executed reads returned 241,096
rows with 986 rollbacks and connection closures. The five HTTP 429s
and access refusals were expected. This covers one local hub process.

### SQL Anywhere acceptance

1. Use an authorized isolated database with a [DBA-provisioned identity](../communication/source_discovery.md#sql-anywhere-uuid-provisionado-pelo-dba).
   Confirm the approved `bi.vendas` base table, unique positive `id` and a
   dedicated reader. The PostgreSQL fixture above has a different schema.
2. Save the connection, configure **Database → Protected SQL** and reconnect.
   Test description and reading separately. These local probes check the
   dispatcher and driver. The [hub's Vendas request](https://github.com/cesar-carlos/plug_server/blob/0d57480c7411f721eed151f3d86451e205109976/docs/integrations/datasets.md)
   requires `sourceIdentity`, `sqlReadOnly` and `sqlGuardedPagination` v1.
   It uses the registered schema and does not require `sql.describeQuery`.
3. On a stable source, import company 1, branch 3, December 2026 through
   the hub. Include the first day and exclude January 1. Add synthetic
   controls outside the period, in another branch and in another company.
   Test both page sizes in the table above. Keep `max_rows` unchanged for
   the last page, even when it returns a single row. Compare all 2,501
   keys with the reference, check the total of 25,010.00 and reject any
   unauthorized row or truncation.
4. Verify five columns for an empty result and no extra page for exactly
   2,000 rows. Test a reused hub cursor, revocation between pages and
   interruption. Discard partial imports on failure. Record the driver
   version and counts without credentials, rows or cursors. Separate
   requests do not share a snapshot.

## Runtime tuning (`odbc_fast`)

Os harnesses E2E que inicializam `odbc.ServiceLocator` usam os mesmos
calculos do runtime da app:

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `ODBC_POOL_SIZE` | Nao | Tamanho do pool nos harnesses E2E (default `ConnectionConstants.defaultPoolSize`, limite 1-20) |
| `ODBC_ASYNC_WORKER_COUNT` | Nao | Override positivo para workers assincronos; limitado a `min(poolSize, CPU cores)` |
| `ODBC_ASYNC_MAX_PENDING_REQUESTS` | Nao | Override positivo para requests pendentes no worker pool interno; default `max(poolSize * 4, sqlQueueMaxWorkers)` |
| `ODBC_RESULT_ENCODING` | Nao | Opt-in para `rowMajor`, `columnar` ou `columnarCompressed` em queries parametrizadas; default `rowMajor` |

The agent explicitly uses `asyncBackpressureMode=waitForSlot`. A request's
remaining deadline must include capacity/queue wait; a timed-out native call
retains ownership until its completion is confirmed.

O pool adaptativo ODBC fica habilitado por default para drivers elegiveis
(SQL Server/PostgreSQL), mas continua bloqueado para SQL Anywhere. Um valor
persistido `feature_enable_odbc_experimental_driver_adaptive_pooling=false`
funciona como opt-out operacional.

Streaming session reuse: PostgreSQL pode reutilizar conexoes idle; SQL
Server e SQL Anywhere **nao**. Cancel no ultimo chunk
nao reutiliza sessao dirty. `blockFetchBatchSize` default **256** em lease
e streaming connect sem profile.

### Smoke do runtime (sem DSN)

```powershell
dart run tool/odbc/check_odbc_fast_runtime.dart --require-columnar-compressed
```

Inicializa o worker async e verifica exports nativos usados pelo modo
`columnarCompressed`. Faz parte do fluxo operacional consolidado.

### Benchmarks

Canonical runner (injects `.env` into the process):

```powershell
python tool/benchmarks/run_benchmark_suite.py
```

Opt-in / extra env:

| Variavel | Quando |
| -------- | ------ |
| `BENCHMARK_GATEWAY_ENCODING=1` | Inclui encoding ODBC na suite. Nao rode `flutter test test/tool/odbc_gateway_encoding_benchmark_test.dart` cru: o skip le `Platform.environment` antes do `.env`. |
| `ODBC_BENCH_CONNECTION_STRING` | Pool-mode smoke (`test/tool/odbc_pool_modes_benchmark_test.dart`). |
| `ODBC_TEST_DSN` / `ODBC_DSN` | Transaction control (`test/tool/odbc_transaction_control_benchmark_test.dart`) e eixos ODBC da suite. |
| `ODBC_STREAM_BENCH_QUERY` | Query do wrapper de streaming; senao reaproveita `ODBC_INTEGRATION_LONG_QUERY_*`. Evita `SELECT 1` acidental. |

Eixos isolados (ainda validos):

```powershell
python tool/benchmarks/odbc_async_benchmark.py
python tool/benchmarks/odbc_streaming_benchmark.py
python tool/benchmarks/odbc_driver_matrix_benchmark.py
```

Exemplos do pacote `odbc_fast` (quando `DART_ODBC_FAST_ROOT` aponta para o clone):

```powershell
dart run $env:DART_ODBC_FAST_ROOT/example/async_concurrency_benchmark.dart
dart run $env:DART_ODBC_FAST_ROOT/example/streaming_performance_benchmark.dart
```

### Fluxo operacional completo

```powershell
python tool/odbc/run_odbc_operational_validation.py
python tool/odbc/run_odbc_operational_validation.py --all
```

Detalhes em
[`docs/architecture/odbc_operational_validation_runbook.md`](../architecture/odbc_operational_validation_runbook.md).

## ODBC RPC (`odbc_rpc_execute_coverage_live_e2e_test.dart`)

Requer **pelo menos um** DSN ODBC (ou um override explicito):

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `ODBC_E2E_RPC_DSN` | Nao | Se definido e nao vazio, usa **so** esta connection string no E2E RPC (ignora os DSNs abaixo). |
| DSNs padrao | Um deles* | Se `ODBC_E2E_RPC_DSN` estiver vazio, mesma prioridade que streaming: `ODBC_TEST_DSN` / `ODBC_DSN` -> `ODBC_TEST_DSN_SQL_SERVER` -> `ODBC_TEST_DSN_POSTGRESQL`. |

\* Mesma prioridade de DSN que a seccao de DSNs acima.

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `ODBC_E2E_REQUIRE_MULTI_RESULT` | Nao | `true`: falha se `multi_result` nao devolver `result_sets`/linhas (sem fallback RPC no teste). |
| `ODBC_E2E_TRANSACTIONAL_BATCH` | Nao | `true`: habilita o terceiro teste do ficheiro (`sql.executeBatch` com `transaction: true`). |

**Multi-result e pool:** o `OdbcDatabaseGateway` tenta `executeQueryMultiFull`
na conexao do pool; se o payload vier vazio com sucesso, repete a mesma
execucao numa **conexao direta** e incrementa o contador de metricas
`multi_result_pool_vacuous_fallback` no `MetricsCollector`. Se ainda assim
vier vazio, registra `multi_result_direct_still_vacuous`. Os contadores de
evento sao chaves estaveis para exportacao (ex.: OpenTelemetry).

**Batch transacional:** `executeBatch` com `transaction: true` usa o
caminho pooled/native-compatible para DML-only em SQL Server/PostgreSQL
quando elegivel e continua em conexao direta para SQL Anywhere, batches
com leitura/`RETURNING`/`OUTPUT`, options incompativeis ou fallback.
Rollback corre **antes** de devolver a conexao ao pool. Os contadores
estaveis sao `transactional_batch_native_pool_path`,
`transactional_batch_native_pool_fallback` e
`transactional_batch_direct_path`. O 3.o teste E2E continua **opcional** via
`ODBC_E2E_TRANSACTIONAL_BATCH` (desligado por omissao no `.env.example` para
`flutter test` verde).

## Smokes RPC adicionais

Usam o mesmo DSN que o E2E RPC (`E2EEnv.odbcE2eRpcConnectionString`):

| Teste | Gate | Descricao |
| ----- | ---- | --------- |
| `odbc_queued_gateway_smoke_live_e2e_test.dart` | So DSN | Smoke do `QueuedDatabaseGateway` com `ODBC_INTEGRATION_SMOKE_QUERY` |
| `odbc_sql_execute_codcliente_live_e2e_test.dart` | `ODBC_E2E_CODCLIENTE_TESTS=true` + DSN | Probe `sql.execute`; query em `ODBC_E2E_CODCLIENTE_QUERY` (default `SELECT TOP 1 CodCliente FROM Cliente ORDER BY CodCliente`) |

## ODBC DML performance (`odbc_dml_perf_live_e2e_test.dart`)

Mede o tempo de parede (cliente) para: **lote de INSERTs**
(`sql.executeBatch` com N comandos), **UPDATE** em todas as linhas,
**DELETE** de todas as linhas. Usa o mesmo DSN que o E2E RPC
(`E2EEnv.odbcE2eRpcConnectionString`). **Opt-in.**

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `ODBC_E2E_DML_PERF_TESTS` | Sim | `true` para executar este ficheiro |
| `ODBC_E2E_DML_PERF_ROW_COUNT` | Nao | Numero de linhas no lote de insert (default 100, limite 10-10000) |
| `ODBC_E2E_DML_PERF_MAX_MS_INSERT` | Nao | Se definido, falha o teste se a fase de insert exceder estes ms |
| `ODBC_E2E_DML_PERF_MAX_MS_UPDATE` | Nao | Idem para UPDATE em massa |
| `ODBC_E2E_DML_PERF_MAX_MS_DELETE` | Nao | Idem para DELETE em massa |

Os limites de ms sao opcionais (uteis em maquinas conhecidas ou CI com DSN
estavel); sem eles o teste so verifica sucesso e registra tempos no log
(`e2e.odbc_dml_perf`).

## ODBC DML bulk load (`odbc_dml_bulk_load_live_e2e_test.dart`)

Cria tabela, insere muitas linhas (default **50 000**) via `sql.bulkInsert`
(bulk insert nativo do `odbc_fast`). Chunked `executeDirect` e **atomico**
(begin/commit). Parallel/BCP nao e usado quando atomicidade e exigida;
falha paralela e `Failure` e pode deixar writes parciais. Depois:
`SELECT COUNT(*)`; **UPDATE** em todas as linhas; **DELETE** de todas;
**DROP** da tabela. **Opt-in.**

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `ODBC_E2E_DML_BULK_TESTS` | Sim | `true` para correr |
| `ODBC_E2E_DML_BULK_ROW_COUNT` | Nao | Total de linhas (default 50000, limite 10k-200k) |
| `ODBC_E2E_DML_BULK_CHUNK_SIZE` | Nao | Tamanho maximo de lote do gateway no teste (default 1000, limite 32-2000) |
| `ODBC_E2E_DML_BULK_MAX_MS_CREATE` | Nao | Teto (ms) para CREATE (opcional) |
| `ODBC_E2E_DML_BULK_MAX_MS_INSERT` | Nao | Teto (ms) para toda a fase de insert (default interno: 30000) |
| `ODBC_E2E_DML_BULK_MAX_MS_UPDATE` | Nao | Teto (ms) para UPDATE em massa |
| `ODBC_E2E_DML_BULK_MAX_MS_DELETE` | Nao | Teto (ms) para DELETE em massa |
| `ODBC_E2E_DML_BULK_MAX_MS_DROP` | Nao | Teto (ms) para DROP no fim do teste |

Tempos tambem sao emitidos no log `e2e.odbc_dml_bulk` como
`E2E_DML_BULK_PHASE_TIMINGS` com JSON estruturado por fase. O teste utiliza
`timeout` de 30 minutos; aumente o timeout do runner se 200k linhas for
insuficiente.

## ODBC DML stress (`odbc_dml_stress_live_e2e_test.dart`)

Cria tabela com nome unico por execucao, repete ciclos **INSERT** (lotes
paralelos via `sql.executeBatch`), **UPDATE** e **DELETE** por faixas de `id`,
valida contagem de linhas e ausencia de leases no pool, e faz **DROP** no
`tearDownAll`. Inclui cenario com `QueuedDatabaseGateway` e DML concorrente.
**Opt-in.**

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `ODBC_E2E_DML_STRESS_TESTS` | Sim | `true` para correr |
| `ODBC_E2E_DML_STRESS_ROW_COUNT` | Nao | Linhas por iteracao (default 100, limite 100-100k) |
| `ODBC_E2E_DML_STRESS_ITERATIONS` | Nao | Ciclos insert/update/delete (default 1, limite 1-50) |
| `ODBC_E2E_DML_STRESS_CONCURRENCY` | Nao | Workers paralelos por fase (default 8, limite 1-32) |
| `ODBC_E2E_DML_STRESS_BATCH_CHUNK_SIZE` | Nao | Comandos por `sql.executeBatch` (default 1000, limite 32-2000) |
| `ODBC_E2E_DML_STRESS_QUEUE_SIZE` | Nao | Fila do gateway enfileirado (default 16, limite 4-100) |
| `ODBC_E2E_DML_STRESS_WORKERS` | Nao | Workers do gateway enfileirado (default 8, limite 1-32) |
| `ODBC_E2E_DML_STRESS_ENQUEUE_TIMEOUT_MS` | Nao | Timeout de enfileiramento no cenario enfileirado (default 30000ms) |
| `ODBC_E2E_DML_STRESS_MAX_MS_PER_ITERATION` | Nao | Teto (ms) por iteracao completa (opcional) |

O cenario com `QueuedDatabaseGateway` limita a 2000 linhas (ou menos, se
`ODBC_E2E_DML_STRESS_ROW_COUNT` for menor) e usa `executeBatch` transacional
por chunk para manter o stress da fila sem um `executeNonQuery` por linha.

Tempos por iteracao aparecem no stdout do `flutter test` (`[odbc_dml_stress]`)
e no log `e2e.odbc_dml_stress` como `E2E_DML_STRESS_ITERATION_TIMINGS`.

## SQL queue burst (`sql_queue_burst_test.dart`)

Dispara pedidos `executeQuery` em paralelo (`Future.wait`) contra um
`QueuedDatabaseGateway` com fila pequena e query lenta para saturar a fila
(rejeicoes `sql_queue_full`) e validar recuperacao sem fugas de leases no
pool. Usa o mesmo DSN que o E2E RPC (`E2EEnv.odbcE2eRpcConnectionString`).
**Opt-in.**

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `RUN_ODBC_BURST_TESTS` | Sim | `true` para nao ignorar este ficheiro |
| DSN RPC | Sim | `ODBC_E2E_RPC_DSN` ou fallback na ordem habitual (Anywhere -> SQL Server -> PostgreSQL) |
| Query longa | Sim | `E2EEnv.odbcLongQuery` deve estar definido (variaveis por motor acima, ou `ODBC_INTEGRATION_LONG_QUERY`) |
| `ODBC_BURST_REQUEST_COUNT` | Nao | Total de requests no burst (default 24, limite 8-200) |
| `ODBC_BURST_QUEUE_SIZE` | Nao | Tamanho da fila (default 8, limite 4-100) |
| `ODBC_BURST_WORKERS` | Nao | Workers concorrentes (default 4, limite 1-32) |
| `ODBC_BURST_ENQUEUE_TIMEOUT_MS` | Nao | Timeout de enfileiramento (default 5000ms) |
| `ODBC_BURST_MAX_MS_PER_TEST` | Nao | Teto por caso de burst (default 45000ms) |

Detalhes da estrategia de testes da fila:
[`sql_queue_concurrency_tests.md`](sql_queue_concurrency_tests.md).

## ODBC lock contention (`odbc_lock_contention_live_integration_test.dart`)

Cenario com **concorrencia real** (pode ser lento ou sensivel ao ambiente).
Requer o mesmo DSN que os testes ODBC genericos (`odbcConnectionStringAny`:
SQL Anywhere -> SQL Server -> PostgreSQL).

| Variavel | Obrigatoria | Descricao |
| -------- | ----------- | --------- |
| `ODBC_RUN_LOCK_CONTENTION_TESTS` | Sim | `true` para nao ignorar este ficheiro (sem isto, os testes dao `skip`). |

## Executar

```bash
# Streaming
flutter test test/integration/odbc_streaming_live_integration_test.dart

# SQL Anywhere TOP/START AT (DSN deve parecer SQL Anywhere)
flutter test test/integration/odbc_sql_anywhere_top_start_at_live_test.dart

# RPC (sql.execute / sql.executeBatch)
flutter test test/integration/odbc_rpc_execute_coverage_live_e2e_test.dart

# Smokes RPC adicionais
flutter test test/integration/odbc_queued_gateway_smoke_live_e2e_test.dart
flutter test test/integration/odbc_sql_execute_codcliente_live_e2e_test.dart

# DML performance (opt-in)
flutter test test/integration/odbc_dml_perf_live_e2e_test.dart

# DML bulk load (opt-in, perf)
flutter test --tags perf test/integration/odbc_dml_bulk_load_live_e2e_test.dart

# DML stress (opt-in, perf)
flutter test test/integration/odbc_dml_stress_live_e2e_test.dart

# Queue burst (opt-in)
flutter test test/integration/sql_queue_burst_test.dart

# Lock contention (opt-in)
flutter test test/integration/odbc_lock_contention_live_integration_test.dart

# Recuperacao de conexao (quando aplicavel)
flutter test test/integration/connection_recovery_integration_test.dart
```

## Testar conectividade via CMD

### SQL Anywhere

Use os scripts em `tool/`:

- `tool/fixtures/test_db_cmd.bat` — teste de conectividade (`dbping`)
- `tool/fixtures/test_select1_cmd.bat` — executa `SELECT 1` (`dbisql`)

Edite as variaveis no inicio de cada script. Consulte
[`docs/database/sql_anywhere_connection.md`](../database/sql_anywhere_connection.md).

### SQL Server

1. Instale [SQL Server Command Line Utilities](https://go.microsoft.com/fwlink/?linkid=2230791).
2. Adicione ao `PATH` (ex.: `C:\Program Files\Microsoft SQL Server\Client SDK\ODBC\170\Tools\Binn`).
3. Teste:

   ```bash
   sqlcmd -S localhost,1433 -U sa -P YourPassword -Q "SELECT 1"
   ```

### PostgreSQL

1. Instale o cliente `psql` (incluido no PostgreSQL ou via
   [EDB](https://www.enterprisedb.com/downloads/postgres-postgresql-downloads)).
2. Teste:

   ```bash
   psql -h localhost -p 5432 -U postgres -d postgres -c "SELECT 1"
   ```

## odbc_fast 5.0.0 migration checks

`test/integration/odbc5_migration_live_test.dart` selects both required drivers
explicitly using `E2EEnv`: `ODBC_TEST_DSN` for SQL Anywhere and
`ODBC_TEST_DSN_SQL_SERVER` for SQL Server. An absent DSN remains pending and a
skip never counts as homologation. Credentials belong only in the local `.env`.
For the local SQL Server instance, use a database that exists; the disposable
migration fixtures use `tempdb`. SQL Server's port belongs in `Server=host,port`,
not a standalone `Port` attribute.

```powershell
flutter test test/infrastructure/external_services/odbc5_migration_regression_test.dart
flutter test test/integration/odbc5_migration_live_test.dart --reporter expanded
flutter test --exclude-tags 'live || slow || perf'
```

The driver checks cover query/named Unicode parameters, lease/native pool cycles,
slow-consumer streaming, confirmed commit/rollback, multiple result continuations,
and atomic Unicode bulk with duplicate-key rollback. Fixtures have unique names
and are dropped during teardown. Twenty confirmed pool and streaming cycles are
exercised for each driver. Pending resources after uncertain cleanup must remain
tracked and unavailable.

Evidence is kept under `artifacts/odbc_validation/migration_5_0_0/` (ignored local
artifacts). Complete timeout/cancel/contention/recovery and encoding coverage,
Windows release smoke and performance comparisons remain release gates.
The benchmark driver matrix passes `ODBC_BENCH_DRIVER_DSN` to each subprocess so
a configured SQL Server DSN cannot silently replace a SQL Anywhere scenario.
Before changing defaults, compare three states on the same machine/SDK/driver:
4.6.0, corrected 5.0.0, optimized 5.0.0. Use three warmups and at least ten samples;
report p50/p95/p99, throughput, memory and resource/prepare/queue metrics. Repeat
variation above 10%. Require >=10% gain, <=5% tail latency regression and <=10%
peak memory regression to change tuning defaults. Safety fixes are evaluated
separately. Run benchmarks without concurrent suites.

### Qualificacao de desempenho e diagnostico do pool

Prepare primeiro a biblioteca nativa da versao publicada de `odbc_fast` com
`python tool/odbc/prepare_package_native.py`. A release oficial e verificada
por SHA-256 e fica no workspace, junto do manifesto de origem, versao e hash
do pacote. Exporte o caminho mostrado em `ODBC_FAST_NATIVE_LIBRARY` antes de
executar Flutter/Dart (veja `e2e_setup.md`). O empacotamento verifica tambem
o SHA-256 do binario no bundle.

O comparador `tool/benchmarks/run_transport_comparison.py` exige um checkout
isolado para `--base-dir`. Para um arquivo extraido de `git archive`, informe
tambem `--base-revision bc383507`. Uma mudanca intencional da biblioteca exige
`--allow-odbc-change`, `--base-native-library` e `--candidate-native-library`.
Para artefatos compilados de Git, informe a respectiva `--base-odbc-revision`
ou `--candidate-odbc-revision`, com SHA completo. Para artefatos publicados,
o comparador exige o `manifest.json` gerado pela preparacao junto do binario
e valida seus hashes. Diferencas em outras dependencias bloqueiam a comparacao.
`prepare_transport_comparison.py` usa a release publicada para a candidata e
mantem a compilacao da referencia historica; use `--baseline-repository` para
reaproveitar um repositorio nativo local existente.

As execucoes sao seriais: controle com codigo identico, referencia/candidata e
candidata/referencia, com aquecimento e nove repeticoes. O controle e avaliado
nas duas direcoes. Interrupcao por suspensao, mudanca de fontes/binarios,
controle instavel ou heap zero sem evidencia suficiente produzem resultado
inconclusivo (exit 2). Falha conclusiva sai com 1; aprovacao sai com 0. Os limites
continuam p95 +5%, throughput -15% e crescimento de heap +10%. Snapshots de heap
apos GC em cinco ciclos adicionais ficam separados dos cronometros de aprovacao.
Os runners nativos exigem nove amostras completas para qualificacao. Relatorios
antigos de tres amostras podem ser lidos como historico, mas ficam inconclusivos
no runner atual. O harness Dart tambem e conferido por SHA-256 antes/depois.

Para os bancos configurados no `.env`, o tuning compara 1.000/2.000/4.000/8.000
linhas por lote e buffers de 64 KiB/256 KiB/1 MiB:

```powershell
python tool/benchmarks/run_streaming_tuning.py --output-dir build/benchmark-tuning
```

Usa consultas de 1.000, 8.000 e 50.000 linhas, textos longos, nulos e binarios,
verifica os dados e a conexao apos cancelamento. Uma recomendacao exige ganho
mediano >=10%, primeira resposta p95 <=+5% e RSS maximo <=+10%; desempates usam
o menor lote/buffer. O runner publica recomendacoes, sem alterar os defaults.
O gate existente de streaming 2x continua independente dessa qualificacao.

`dart run tool/odbc/stress_pool_lifecycle.dart` usa `ODBC_TEST_DSN` do ambiente
do processo. Executa dez rodadas, correlaciona aquisicoes/devolucoes por IDs
internos e exige contagens Dart/nativas zero apos devolucoes confirmadas.
O relatorio nao inclui credenciais nem connection strings. Execute uma vez
por banco, serialmente e fora das medicoes de desempenho.
