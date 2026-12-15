# ODBC operational validation

[Architecture](readme.md) · [Troubleshooting](QUICKSTART.md) · [Test environment](../testing/e2e_odbc.md)

## When to validate

Run this procedure after changing `odbc_fast`, the connection pool, SQL queue,
gateway or result encoding. Repeat it before increasing production concurrency
or when queue rejections, pending requests or pool fallbacks grow unexpectedly.

Use a representative workload and record the following in the worksheet.

- Under normal load, check latency, throughput and connection usage. Under
  overload, confirm that the queue rejects excess work and recovers.
- Check that only eligible SQL Server and PostgreSQL connections use the
  native pool. Compare driver and database utilization with worker activity.
- For streaming, verify batched reads and compare row-major results on SQL
  Server and SQL Anywhere. Check session reuse separately on PostgreSQL.
- For atomic bulk inserts, verify rollback across `executeDirect` chunks and
  rejection of parallel and BCP paths. See [bulk insert](../runtime/odbc_pool_and_transactions.md#bulk-insert).

## Run the validation

From the repository root, [prepare the native library](../testing/e2e_setup.md#executar)
in the current shell. Run the [validation script](../../tool/odbc/run_odbc_operational_validation.py)
without flags to generate a health template, check the native runtime and
run the environment preflight.

```powershell
python tool/odbc/run_odbc_operational_validation.py
```

For live workloads, first verify the [test database configuration](../testing/e2e_odbc.md).
The runner loads the configured environment file. Both `--run-burst` and
`--all` set `RUN_ODBC_BURST_TESTS=true` for the test process. Check the
target DSNs before using either flag.

| Add this flag | Additional workload | Log |
| --- | --- | --- |
| `--run-smoke` | Live query through the queued gateway | `smoke.log` |
| `--run-burst` | Queue overflow and recovery | `burst.log` |
| `--run-benchmark` | Async benchmark | `benchmark.log` |
| `--run-streaming-benchmark` | Streaming benchmark | `streaming_benchmark.log` |
| `--run-driver-matrix-benchmark` | Configured driver matrix | `driver_matrix.log` |
| `--all` | All five workloads above | One log per stage |

For example, to check overflow and recovery on a test database, run

```powershell
python tool/odbc/run_odbc_operational_validation.py --run-burst
```

The default runtime check does not require compressed columnar exports.
Before enabling that encoding, run the [explicit export check](../testing/e2e_odbc.md#smoke-do-runtime-sem-dsn)
and a dedicated benchmark.

## Read the results

Open the timestamped folder under `artifacts/odbc_validation/`.

- Start with `odbc_operational_validation_report.md`. Check each stage and
  inspect `odbc_runtime.log`, `preflight.log` and the selected workload logs.
  A skipped test provides no live evidence.
- `health_snapshot_template.json` illustrates the payload shape. For measured
  values use the [burst test](../../test/integration/sql_queue_burst_test.dart)
  files `health_burst_overflow_{before,after}.json` and
  `health_burst_recovery_{before,after}.json`.
- Record the effective settings, driver, workload and observed recovery in
  the worksheet. Review the report for host names and DSNs before sharing.

## Run individual checks manually

If the wrapper is unavailable, run the following from the prepared shell.
Check live test prerequisites and inspect the test output for skips.

```powershell
dart run tool/odbc/check_odbc_fast_runtime.dart --require-columnar-compressed
dart run tool/e2e/check_e2e_env.dart
flutter test test/integration/odbc_queued_gateway_smoke_live_e2e_test.dart
```

For a manual burst, set `RUN_ODBC_BURST_TESTS=true` in a dedicated test
shell and set `ODBC_BURST_HEALTH_SNAPSHOT_DIR` to the output folder.
Run `flutter test test/integration/sql_queue_burst_test.dart` and check
both pairs of snapshots before closing the shell.

## Compare benchmarks

Use `python tool/benchmarks/run_benchmark_suite.py` for the full suite or
choose a [focused runner](readme.md#measure-a-change). The suite loads `.env`.

| Measurement | Setup |
| --- | --- |
| Transaction control | [Transaction control benchmark](../../test/tool/odbc_transaction_control_benchmark_test.dart) |
| Pool modes | Set `ODBC_BENCH_CONNECTION_STRING` for the test database. |
| Gateway encoding | Set `BENCHMARK_GATEWAY_ENCODING=1` when running the suite. |
| Health, page materialization and bulk planning | Set `BENCHMARK_ODBC_HOT_PATHS=1`. The report includes p50/p95/p99 and input bytes as an allocation proxy. These measurements are informational. |

Check `comparison_identity` in both `summary.json` files. The resolved
`odbc_fast` version and source, driver family, profile and streaming workload
dimensions must match. The comparator skips missing or mismatched identities.
Promote a baseline only after three stable runs with the same identity.

<a id="como-ler-o-snapshot-de-health"></a>

## Read the health snapshot

Use the [agent.getHealth schema](../communication/schemas/rpc.result.agent-get-health.schema.json)
to interpret each section. Check whether optional sections are present before
comparing values.

- `secure_storage.odbc_available`, `hub_auth_available`,
  `client_tokens_available` and `degraded` describe credential availability.
- `odbc_runtime_tuning.async_worker_count`,
  `odbc_runtime_tuning.async_max_pending_requests`,
  `odbc_runtime_tuning.result_encoding`
- `pool.effective_strategy`, `pool.native_eligible`, `pool.active_count`,
  `pool.lease_active_count`, `pool.native_active_count`, `pool.fallbacks_total`
- `pool.native_compatible_acquire_success_total`
- `streaming.from_db_responses_total`, `streaming.cancel_requests_total`,
  `streaming.backpressure_cancels_total`, `streaming.active_streams`
- `prepared.cache_hit_total`, `prepared.cache_miss_total`, `prepared.prepare_p95_ms`
- `batch.transactional_native_pool_total`,
  `batch.transactional_native_pool_fallback_total`,
  `batch.bulk_insert_recommended_total`, `batch.bulk_insert_routed_total`
- `sql_queue.current_size`, `sql_queue.rejections_total`,
  `sql_queue.timeouts_total`, `sql_queue.timeouts_after_worker_started_total`,
  `sql_queue.p95_wait_time_ms`
- Worker-kind slots: `sql_queue.active_streaming_workers` /
  `max_streaming_workers`, `active_batch_workers`, `active_long_query_workers`,
  `active_non_query_workers` (and corresponding `max_*`)
- `queries.p95_latency_ms`, `queries.p99_latency_ms`
- `timeouts.pool_total`, `timeouts.cancel_success_total`

Latency percentiles use a bounded sample (default 256, range 64–1000 via
`METRICS_LATENCY_SAMPLE_CAP`). Duration aggregates can be cached for one
second. Counters and gauges reflect the current reading.

Check [ODBC diagnostics and logs](../runtime/odbc_pool_and_transactions.md#counters-and-metric-keys)
separately. Native diagnostics may expose `async_worker_pool.near_pending_limit`
and `pending_saturation_percent`. Watch for `native_quarantine_slow_recovery`,
`quarantine_recovered` and `pool_recycle_failure`. Disconnect cancellation
counters (`sql_disconnect_abort_*`) cannot confirm rollback. Never retry a
SQL operation with an unknown outcome.

## Decide whether to change capacity

- If pending requests reach the native limit and the database has spare
  capacity, test a higher `ODBC_ASYNC_MAX_PENDING_REQUESTS`.
- If short bursts overflow the queue, follow the [queue diagnostics](QUICKSTART.md#diagnose-the-symptom).
  Check `batch.bulk_insert_recommended_total` before increasing concurrency.
- If the pool enters slow recovery, investigate driver timeouts and
  cancellation first. Leave the quarantined pool isolated during fallback.
- Require a throughput improvement with stable p95/p99 before increasing
  pool size or SQL workers. Review the [worker evaluation criteria](odbc_worker_evaluation_criteria.md)
  before considering custom pools or additional service locators.

## Related guides

- [Runtime settings](../runtime/odbc_pool_and_transactions.md)
- [Worker evaluation criteria](odbc_worker_evaluation_criteria.md)
- [Troubleshooting](QUICKSTART.md)
- [SQL queue concurrency](../testing/sql_queue_concurrency_tests.md)
- [ODBC test environment](../testing/e2e_odbc.md)
