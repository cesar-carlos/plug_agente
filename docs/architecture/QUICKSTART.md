# ODBC troubleshooting

[Architecture](readme.md) · [Driver setup](../database/readme.md) · [Runtime limits](../runtime/odbc_pool_and_transactions.md#sql-queue-limits)

## Capture a baseline

1. Check the startup log for `SQL queue initialized`. Record `maxSize`,
   `maxWorkers` and the limits for each worker kind. If pool warm-up fails,
   check the selected driver, connection string and database reachability.
   Warm-up is optional.
2. Request `agent.getHealth` before and during the incident, then again after
   demand drops. Compare snapshots from the same process. For cumulative
   counters such as `rejections_total`, use the increase over the interval.
3. Check `secure_storage.degraded` and `sql_queue.enabled` first. Missing
   credentials or a disabled queue can change which checks apply. See the
   [health schema](../communication/schemas/rpc.result.agent-get-health.schema.json)
   and [field guide](odbc_operational_validation_runbook.md#read-the-health-snapshot).

## Diagnose the symptom

| Symptom | What to check | Next action |
| --- | --- | --- |
| `SQL request REJECTED (queue full)` | Compare `sql_queue.current_size` with `max_size` and `active_workers` with `max_workers`. Check whether a single worker kind reached its cap. | If the queue drains quickly, test a larger waiting limit for short bursts. For sustained saturation, check slow queries, locks and database capacity first. |
| High latency | Compare `sql_queue.p95_wait_time_ms`, `pool_wait_p95_time_ms` and `sql_execution_avg_time_ms` under the same load. | Investigate the stage where time increased. For large INSERT batches, check `batch.bulk_insert_recommended_total` and evaluate `sql.bulkInsert`. |
| Timeout after dispatch | `sql_queue.timeouts_after_worker_started_total` increases. | SQL may still be running. [Reconcile the outcome](../communication/sql_operations.md) before taking further action. Never retry an operation with an unknown outcome. |
| Circuit breaker open | Check connectivity, database logs and the connection string. Queue saturation and authentication failures do not count as connection failures. | Wait for the single half-open probe after `CIRCUIT_BREAKER_RESET_SEC` (default 30 seconds). Investigate recurring failures before raising `CIRCUIT_BREAKER_FAILURE_THRESHOLD` (default 5). |
| Native pool quarantined | Look for `native_quarantine_slow_recovery` followed by `quarantine_recovered` in the logs. | If recovery stalls, investigate driver timeouts and cancellations. The adaptive pool can use lease or direct connections during recovery. |
| Queue disposed | Check whether the app was shutting down. | During normal operation, collect the timing and shutdown logs for a lifecycle investigation. |

## Change one setting at a time

Start with the [runtime defaults](../runtime/odbc_pool_and_transactions.md#sql-queue-limits).
The pool size saved in the app takes precedence over `ODBC_POOL_SIZE`.
For environment overrides, consult the [sample settings](../../.env.example).
Keep any existing `.env` file. [AppEnvironment](../../lib/core/config/app_environment.dart)
prefers nonempty values in the loaded file over process variables.
Restart after editing environment values and verify the effective limits.

A larger queue can increase wait time. Increase concurrency only when the
database has spare capacity and a repeatable test shows higher throughput
without worse p95 or p99 latency. See [worker evaluation criteria](odbc_worker_evaluation_criteria.md).

## Verify recovery

- [ ] Repeat the same workload using the [validation runbook](odbc_operational_validation_runbook.md).
- [ ] Confirm the queue drains and active workers return to baseline.
- [ ] Compare rejection rates and p95/p99 latency over matching intervals.
- [ ] Check for new timeouts, repeated breaker openings and slow pool recovery.
- [ ] Save the worksheet and before/after snapshots. Review snapshots and
      `plug_agente_errors.log` for sensitive data before sharing.

See [queue concurrency tests](../testing/sql_queue_concurrency_tests.md)
for burst recovery and timeout scenarios.
