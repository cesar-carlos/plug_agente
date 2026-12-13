# SQL Execution Queue Concurrency Tests

## Overview

This document describes the testing strategy for the SQL execution queue concurrency improvements, including unit tests, integration tests, and E2E burst tests.

## Unit Tests

### SqlExecutionQueue Tests

Location: `test/application/queue/sql_execution_queue_test.dart`

**Coverage:**
- FIFO ordering
- Bounded queue rejection when full
- Worker concurrency limits
- Queue timeout handling
- Exception handling
- Metrics collection
- Disposal cleanup

**Key Test Cases:**
1. **Queue rejection**: Verifies that requests are rejected with clear errors when the queue is full
2. **Worker limits**: Ensures no more than `maxConcurrentWorkers` tasks execute simultaneously  
3. **FIFO order**: Validates tasks are processed in submission order
4. **Timeout**: Confirms requests timeout appropriately when waiting too long in queue
5. **Exceptions**: Tests that thrown exceptions are caught and reported
6. **Metrics**: Verifies all queue metrics are recorded correctly

### Cooperative cancellation and ghost-query semantics

`SqlExecutionQueue` (`lib/application/queue/sql_execution_queue.dart`) bounds
**queue-wait** time via `enqueueTimeout`. After a worker slot is acquired, the
caller waits for task completion without a queue-level deadline.

`sql_execution_queue_cancellation_test.dart` checks ordinary and releasable
workers with cancellation before submission, while queued, and after start.
Already-cancelled tokens are rejected before enqueueing. A cancellation event
removes a waiting request without waiting for a worker or queue timeout, freeing
admission capacity. The token is also checked again before task invocation.
Subscriptions are detached at worker start and on every terminal waiting path
(cancellation, timeout or disposal); no listener stays attached to running tasks.
No task is dispatched in either pre-start case. Once a
task starts, cancellation alone never frees its worker or overwrites its result;
completion or the explicit streaming release callback remains authoritative.
Every exit after worker reservation releases that reservation through `finally`.
Tests hold the only worker busy and verify a cancelled waiter frees the only
queue slot for a replacement. Additional tests cover cancellation/disposal races,
subscription cleanup, repeated cancellation and token reset.

`sql_execution_queue_weight_test.dart` verifies that invalid weights consume no
capacity and an oversized batch cannot block a valid batch in the same lane.
Transaction manager tests also verify expired begin/commit budgets cause zero
native dispatches; an undispatched commit still permits cleanup rollback.

When a queue-wait timeout races with worker start, the caller receives a
queue-timeout failure but ODBC work may already be running — a **ghost query**.

Mitigations on that path:

- **Start-signal deferral**: the worker marks `hasStarted` and only then runs the
  task body, so timeout after start is observable and metricated separately from
  pure queue-wait timeouts.
- **Cooperative cancel**: streaming and materialized `sql.execute` may pass an
  optional `CancellationToken` (`cooperativeCancellationToken`). On queue-wait
  timeout after worker start, the queue signals
  `cooperativeCancellationToken.cancel()` so ODBC execution can stop
  cooperatively; per-request ODBC timeouts remain the fallback when cancel does
  not propagate in time.
- **In-flight abort port**: after worker start, the ghost-query policy calls
  `ISqlInFlightExecutionAbortPort.abortInFlightExecution(..., armIfMissing: true)`.
  That arms a **pending abort** only for the ghost path so a later
  register/bind of the ODBC handle fulfills native cancel. Unknown `sql.cancel`
  misses must **not** arm pending (avoids poison-pill cancels). When a handle is
  registered early without a native cancel target yet, abort keeps pending until
  `bindStatement` / `bindAsyncRequest`. Orphan pending aborts expire via TTL.

Health exposes `sql_queue.timeouts_after_worker_started_total` (metric
`sql_queue_timeout_after_worker_started_count`) when this race occurs. Failure
context may include `ghost_query_risk: true` and
`cooperative_cancel_signalled`. Operational triage: investigate rising
`timeouts_after_worker_started_total` before increasing pool/workers.

### QueuedDatabaseGateway Tests

Location: `test/application/gateway/queued_database_gateway_test.dart`

**Coverage:**
- Routes SQL operations through queue
- Bypasses queue for non-SQL operations (testConnection)
- Propagates rejections from full queue
- Exposes queue metrics for monitoring

## Integration Tests

### RpcMethodDispatcher Integration

`QueuedDatabaseGateway` is already integrated in the production DI graph via
`plug_dependency_registrar.dart`. The remaining gap is coverage that exercises
the dispatcher and queue together under burst conditions.

**Coverage target:**
- `sql.execute` and `sql.executeBatch` are queued
- `agent.getProfile` and `client_token.getPolicy` bypass queue
- Timeout budgets are preserved (queue wait + ODBC execution)
- Clear RPC errors when queue is full

## E2E Burst Tests (Opt-in)

### Prerequisites

E2E burst tests require a live ODBC connection and are opt-in via environment variables.

**Environment Variables:**
- `RUN_ODBC_BURST_TESTS=true` - Enable burst tests
- `ODBC_TEST_DSN` - Test database DSN  
- `ODBC_TEST_USER` - Optional username
- `ODBC_TEST_PASSWORD` - Optional password
- `ODBC_INTEGRATION_LONG_QUERY` (or DB-specific variant) - Slow SQL used to
  saturate the queue deterministically during burst tests

See `docs/testing/e2e_setup.md` for full configuration.

### Burst Test Scenarios

#### 1. Controlled Burst (50 requests)

**Location:** `test/integration/sql_queue_burst_test.dart` (to be created)

**Scenario:**
- Submit 50 SQL queries simultaneously
- Configure queue: `maxQueueSize=20`, `maxConcurrentWorkers=4`
- Expected: ~20 rejected, ~30 queued/executed
- Verify: All leases released, queue drains to zero, no pool deadlock

**Validation:**
- `metrics.sqlQueueRejectionCount` ~= 20
- `pool.getActiveCount()` returns to 0
- No timeout cascades
- Clear error messages for rejected requests

#### 2. Sustained Load (100 requests in batches)

**Scenario:**
- Submit 10 batches of 10 requests with 100ms delay between batches
- Configure queue: `maxQueueSize=15`, `maxConcurrentWorkers=4`
- Expected: Controlled rejection, predictable throughput
- Verify: System remains responsive, metrics accurate

#### 3. Pool Recovery After Burst

**Scenario:**
- Submit 80 requests to overflow queue
- Wait for burst to complete
- Submit 10 normal requests
- Expected: Normal operation resumes, no lingering issues
- Verify: All new requests succeed, queue metrics reset

### Running E2E Burst Tests

```bash
# Set environment variables
export RUN_ODBC_BURST_TESTS=true
export ODBC_TEST_DSN="DSN=MyTestDB"

# Run burst tests only
flutter test test/integration/sql_queue_burst_test.dart

# Run all E2E tests
flutter test test/integration/
```

### Metrics to Monitor

During burst tests, monitor these metrics via `MetricsCollector`:

- `sqlQueueRejectionCount` - Requests rejected (queue full)
- `sqlQueueTimeoutCount` - Requests timed out in queue
- `currentQueueSize` / `maxQueueSize` - Queue utilization
- `currentActiveWorkers` / `maxActiveWorkers` - Worker utilization
- `averageQueueWaitTime` - Average time spent waiting
- `directConnectionFallbackCount` - Direct connections (should be minimal)
- `poolAcquireTimeoutCount` - Pool timeouts (should be zero with queue)

### Success Criteria

**All burst tests must meet these criteria:**

1. **No pool deadlock**: `getActiveCount()` returns to 0 after burst
2. **Controlled rejection**: Queue full errors are clear and actionable
3. **No timeout cascades**: Worker/ODBC timeouts don't spread to unrelated requests
4. **Metrics accuracy**: All counters match expected behavior
5. **Recovery**: System handles normal load correctly after burst

## Test Execution Order

1. Run unit tests first: `flutter test test/application/queue/ test/application/gateway/`
2. Fix any unit test failures before E2E
3. Run E2E burst tests with opt-in: `RUN_ODBC_BURST_TESTS=true flutter test test/integration/`
4. Review metrics and logs for anomalies
5. Adjust `maxQueueSize` and `maxConcurrentWorkers` based on results

## Runtime Tuning Follow-up

The app now uses the internal async worker pool from `odbc_fast`
by default. Burst test analysis should use the ODBC diagnostic payload before
changing concurrency limits:

- `runtime_tuning.async_worker_count`
- `runtime_tuning.async_max_pending_requests`
- `async_worker_pool.pending_requests`
- `async_worker_pool.pending_saturation_percent`
- `async_worker_pool.near_pending_limit`
- `async_worker_pool.queue_wait_p95_micros`
- `sql_queue.current_size`
- `sql_queue.p95_wait_time_ms`

If E2E tests show the internal ODBC worker pool is saturated while the database
and driver still have headroom, tune:

- `ODBC_ASYNC_WORKER_COUNT`, capped by `min(ODBC_POOL_SIZE, CPU cores)`
- `ODBC_ASYNC_MAX_PENDING_REQUESTS`, after comparing the pending limit with
  the number of SQL dispatch workers
- `SQL_QUEUE_MAX_SIZE` and SQL queue worker limits, when app queue wait grows
  but ODBC workers are idle

Do not add multiple `ServiceLocator` instances or partitioned custom ODBC pools
for normal tuning. That architecture remains outside the default runtime path
and should only be reconsidered after the supported package worker pool has
been measured and exhausted.

The [ODBC runtime](../runtime/odbc_pool_and_transactions.md#runtime-mode)
uses `asyncBackpressureMode=waitForSlot`. Measure application queue time and
native capacity waits separately. A request can time out after admission.
See the [driver matrix](../database/readme.md) for pooling and streaming rules.

For operational runs, prefer `python tool/odbc/run_odbc_operational_validation.py --all`.
It now writes burst health snapshots automatically and runs the driver matrix
benchmark for every configured DSN. Track `batch.bulk_insert_recommended_total`
when bursts are dominated by large homogeneous `INSERT` batches; those should
move to `sql.bulkInsert` instead of increasing queue concurrency.

## References

- [Worker evaluation criteria](../architecture/odbc_worker_evaluation_criteria.md)
- [E2E setup](e2e_setup.md)
- [Operational validation runbook](../architecture/odbc_operational_validation_runbook.md)
- [Project specifics](../../.cursor/rules/project_specifics.mdc)

## Related safety review — 2026-10-25

The local regression set now covers malformed pagination options and native
integer overflow, expired execution/commit/rollback budgets, single-dispatch
transaction completion, and metadata timeout quarantine. Fourteen new cases
failed against the preceding implementation and pass with the fixes. A late
native response never authorizes replay or concurrent disconnect.

Additional contract tests exercise 500 reverse-order queued cancellations while
a worker remains occupied, graceful shutdown with that worker still active,
and 200 round-robin rounds with every lane continuously replenished. Cancelled
waiters do not increment timeout/worker-completion metrics. Existing streaming
tests verify that a slow consumer prevents conversion of subsequent batches
and that consumer failure stops delivery. These are deterministic behavior and
bounded-load checks, not throughput or heap benchmarks on real databases.

Focused validation: `flutter test --no-pub test/application/queue
 test/application/rpc/sql_pagination_resolver_test.dart test/application/gateway
 test/infrastructure/external_services/odbc_sql_operation_transaction_test.dart
 test/infrastructure/external_services/odbc_batch_transaction_manager_test.dart
 test/infrastructure/external_services/odbc_streaming_chunk_mapper_test.dart
 test/infrastructure/external_services/odbc_incremental_columnar_delivery_test.dart
 test/infrastructure/external_services/odbc_streaming_gateway_test.dart
 test/infrastructure/codecs/rpc_stream_columnar_chunk_codec_test.dart
 test/domain/entities/cancellation_token_test.dart` (one command, 209 tests).
The CI non-live command `flutter test --no-pub --exclude-tags "live || slow || perf"`
passed 5,596 tests with 6 skipped. The final focused run also includes the added
maximum-safe-offset boundary test. `flutter analyze --no-pub` completed without
issues; analysis of the changed files is also clean.
Local evidence is retained under `build/related_safety_*.log` and
`build/related_metadata_before.log`; these generated files are not release proof.

Unique ordering remains required for reliable keyset continuation; independent
page requests do not create a database snapshot. Driver latency, concurrent data
changes, cancellation throughput and native memory/handle retention still require
explicit private-fixture runs. No operational DSN was used. Production gates and
SQL-operation opt-in remain disabled. No running debug app was available for
hot reload during this review.
