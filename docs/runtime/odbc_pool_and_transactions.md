# ODBC Pool, Transactions and Runtime Tuning

[ODBC connections](../database/readme.md) · [Troubleshooting](../architecture/QUICKSTART.md) · [Validation](../architecture/odbc_operational_validation_runbook.md)

The agent pins `odbc_fast` **5.3.3** in [pubspec.yaml](../../pubspec.yaml).
The [lockfile](../../pubspec.lock) records the resolved version and package
hash. [Native setup](../testing/e2e_setup.md#executar) prepares the matching
library. Earlier versions below identify specific changes or benchmark runs.

- [Runtime mode](#runtime-mode) and [native pool](#native-pool)
- [Transaction control](#transaction-control) and [connection options](#connection-options-per-call-path)
- [Streaming](#streaming) and [bulk insert](#bulk-insert)
- [Diagnostics](#diagnostics-snapshot), [counters](#counters-and-metric-keys) and [benchmarks](#benchmarks)

## Dependency history

Version 5.3.3 preserves SQLSTATE and native error codes across workers and
avoids duplicate cleanup errors on failed streams. Use the matching engine
for streaming, bulk validation and SQL Server output parameter fixes.
The public Dart API and native ABI are unchanged.

Version 5.3.2 optimizes row decoding and bulk text encoding. Its matching
native engine also assembles stored procedure results with output parameters
in one pass. The public API, native ABI and wire formats are unchanged.

Version 5.3.1 requires the matching engine for the streaming cancellation
and driver diagnostic fixes. `tool/odbc/prepare_package_native.py` checks
the published library against its SHA-256 and the locked package version.

Version 5.2.0 introduced prepared query metadata for Unicode psqlODBC.

Version 5.1.2 fixes native cache lookup under `dart run` and includes the
5.1.1 timestamp, string and BIT decoding changes. CI and packaging still
set `ODBC_FAST_NATIVE_LIBRARY` to the verified engine for the locked version.
At startup the Windows runner defaults this process variable to the absolute
path of `odbc_engine.dll` next to the executable before Flutter starts. This
avoids synchronous package URI resolution, which Flutter desktop does not
support. An explicit nonempty override takes precedence. For a cold-start
check, leave the variable unset and use the isolated desktop fixture from
the hub's Native agent fixtures workflow.

Version 5.1.0 adds optional native numeric and BIT decoding. The agent keeps
`nativeTypes` disabled for regular and streaming connections, including
merged profiles, to preserve existing result types. The Windows installer
must bundle the matching x64 DLL and `data/odbc_native_manifest.json`.
The packaged `plug_install_check.exe --odbc` checks DLL loading and driver
enumeration without connecting to a database.

The 5.0.4 upgrade includes the 5.0.3 pool validation, transaction exception
handling and worker percentile-cache fixes. Its metadata cleanup, indexed
reader, typed-column materialization and native text/bulk optimizations are
internal to the dependency. The agent retains its direct columnar mapping,
bounded cleanup and prohibition on replay/rollback after uncertain commit;
it does not add a row-major intermediate to use the optimized converter.
Upstream component benchmarks do not establish an agent/database throughput
gain. The columnar mapper contract test compares nullable numeric columns,
large integers, lazy Unicode text, binary data and textual timestamps with
the package's materialized path. Real-engine acceptance remains separate.

Cross-references:

- `lib/bootstrap/bootstrap_service_locator.dart` — boot wiring;
  `lib/core/di/odbc_runtime_helpers.dart` — reload;
  `lib/bootstrap/bootstrap_app_shutdown.dart` — shutdown.
- `lib/core/constants/odbc_connection_constants.dart` — numeric defaults
  (re-exported via `connection_constants.dart`).
- `lib/infrastructure/pool/odbc_native_connection_pool.dart` — native
  pool wrapper.
- `lib/infrastructure/external_services/odbc_batch_execution_orchestrator.dart`
  — transactional batch orchestration.
- `lib/infrastructure/external_services/odbc_batch_transaction_manager.dart`
  — begin/commit/rollback.
- `lib/infrastructure/external_services/odbc_batch_routing_phases.dart` —
  bulk-insert auto-route and read-only parallel batch.
- `lib/infrastructure/config/odbc_driver_database_type_mapper.dart` —
  DBMS / dialect detection.
- `lib/infrastructure/metrics/odbc_event_bridge.dart` — runtime event
  bus listener.
- `.cursor/rules/project_specifics.mdc` — repository-wide ODBC
  conventions this document complements.

## Runtime mode

[Guarded queries](../communication/socket_communication_standard.md#guarded-select-v1)
use normal queue admission but require a capable delegate and a dedicated
connection. An unsupported delegate, engine or mode fails before business SQL.
The gateway checks each engine's opt-in against the active configuration.
Guarded requests bypass the result cache, pooling, streaming and automatic
retries. SQL Anywhere and SQL Server reads require the restricted login
bound to that saved standard connection. Failure to resolve the login
stops the operation without falling back to the primary account.
For PostgreSQL description the gateway checks `supportsDescribeQuery`
on the dedicated handle. For both protected PostgreSQL operations
the agent sets `default_transaction_read_only` on that session only.
It checks `transaction_read_only` in the actual transaction before and
after the operation, even when the driver acknowledged the request.
For description it sets a local statement timeout, calls `describeQuery`,
checks the source and read-only mode again, then rolls back. Unsupported
drivers and older DLLs must not trigger an execution fallback.

The agent always boots the async backend.

For an ordinary unpaginated single result, the RPC projection limit applies
after ODBC returns and before row-map allocation. Resolve duplicate labels
before mapping, using the same aliases for metadata and rows even when the
projection is capped. Preserve missing cells as null. The limit preserves metadata,
affected-row counts and the truncation flag. It never rewrites SQL or limits
work on the server. Verified sources and pagination keep their own checks.

```dart
odbcWorkerLocator.initialize(
  profile: odbcUsageProfile,
  useAsync: true,
  asyncWorkerCount: odbcRuntimeTuning.asyncWorkerCount,
  asyncMaxPendingRequests: odbcRuntimeTuning.asyncMaxPendingRequests,
  asyncBackpressureMode: odbc.AsyncBackpressureMode.waitForSlot,
);
```

- `profile` — `ODBC_USAGE_PROFILE` (`balancedServer` default,
  `highThroughput`). `ODBC_PERFORMANCE_PRESET=aggressive` fills unset
  profile/encoding/streaming env flags; explicit env values still win.
  Profile connection/pool recommendations only fill fields the agent does
  not set (`OdbcRecommendedOptionsMerger`).
- `useAsync: true` — non-blocking calls through the worker isolate. The
  agent is a long-lived desktop process and the UI/Hub paths must not
  block on ODBC drivers.
- `asyncWorkerCount` — derived from `OdbcRuntimeTuning.forPoolSize` as
  `min(poolSize, processorCount)` with `ODBC_ASYNC_WORKER_COUNT` as an
  override capped by the same ceiling. The package serializes operations
  on a single connection by the native mutex, so workers only help when
  there are multiple connections or pool checkouts.
- `asyncMaxPendingRequests` defaults to `max(poolSize * 4, sqlQueueMaxWorkers)`.
  A positive `ODBC_ASYNC_MAX_PENDING_REQUESTS` overrides that calculation.
  See [SqlQueueConstants](../../lib/core/constants/sql_queue_constants.dart).
- `asyncBackpressureMode: waitForSlot` lets admitted work wait for native
  capacity. `SqlExecutionQueue` controls admission, fairness and queue timeouts.
  An override below the number of dispatch workers can increase waiting time
  and cause timeouts after dispatch.

The `OdbcRuntimeTuning` class is recomputed on every reload
(`reloadOdbcRuntimeDependencies`) so changes to `IOdbcConnectionSettings`
take effect without restarting the process.

### SQL queue limits

The [runtime registration](../../lib/bootstrap/bootstrap_dependency_registrar_odbc.dart)
uses these [queue defaults](../../lib/core/constants/sql_queue_constants.dart).

| Setting | Default | What it controls |
| --- | --- | --- |
| `SQL_QUEUE_MAX_SIZE` | 16 | Requests waiting for a worker. Changing the pool size leaves this limit unchanged. |
| `SQL_QUEUE_MAX_WORKERS` | Effective pool size | Concurrent requests across all worker kinds. Individual kinds also have limits. |
| `SQL_QUEUE_TIMEOUT_SEC` | 5 seconds | Default wait for a worker. A caller can supply its own wait limit. |

For example, a pool of four with no overrides allows four active workers
and up to 16 waiting requests. The native pending limit defaults to 16
in this case. A queue timeout cannot stop SQL already running in the driver.
See [timeout diagnostics](../architecture/QUICKSTART.md#diagnose-the-symptom).

## Native pool

The agent uses the `odbc_fast` native pool (`OdbcNativeConnectionPool`)
with typed [`PoolOptions`](https://pub.dev/documentation/odbc_fast/latest/domain_entities_pool_options/PoolOptions-class.html).

```dart
PoolOptions get _poolOptions => const PoolOptions(
  idleTimeout: ConnectionConstants.defaultNativePoolIdleTimeout,        // 5 min
  maxLifetime: ConnectionConstants.defaultNativePoolMaxLifetime,        // 1 hour
  connectionTimeout: ConnectionConstants.defaultNativePoolConnectionTimeout, // 30 s
);
```

- **`idleTimeout = 5 min`** — idle connections are evicted before
  network middleboxes drop them silently.
- **`maxLifetime = 1 hour`** — caps how long a single ODBC connection
  may stay in the pool. Recycles connections that may have accumulated
  prepared statement leaks or driver state we cannot inspect from
  outside.
- **`connectionTimeout = 30 s`** — also used as `defaultPoolAcquireTimeout`.

Pool size is `IOdbcConnectionSettings.poolSize`, clamped to 1–20. A value
persisted from the app settings wins; without it the agent uses
`ConnectionConstants.poolSize` (default `8`, env `ODBC_POOL_SIZE`). The
number of pools created at once is capped at
`ConnectionConstants.maxConnectionPools` (64) to prevent runaway allocations
when many connection strings rotate through the agent.

### Checkout validation

`PoolTestOnCheckout` is **off by default** (`settings.nativePoolTestOnCheckout
= false`). A checkout does not pay a probe round-trip; a session that turns
out to be dead is discarded and the idle pool recycled instead (see
"Connection loss and recovery").

Enable it globally with `ODBC_NATIVE_POOL_TEST_ON_CHECKOUT=true` (or the
persisted setting), or per connection string with `...;PoolTestOnCheckout=true;`
— an explicit value in the connection string is never overridden.
`ODBC_NATIVE_POOL_SESSION_RESET_ON_CHECKOUT` overrides the engine default
(`true`) for checkout session reset; checkin reset stays unconditional.

### Recycle, warmup and orphan handling

- `OdbcNativeConnectionPool` keeps a `Map<String connectionString, int
  poolId>` plus a per-string in-flight creation future to coalesce
  concurrent first-touch requests.
- If a `recycle()` lands while creation is still in flight, the
  freshly-created pool is closed immediately to avoid a leak and the
  caller receives a retryable failure.
- `IConnectionPoolWarmUp.warmUp(connectionString, warmUpCount)` is
  invoked from `DeferredBootPhaseRunner._warmUpConnectionPool()` so the first
  Hub-driven query does not pay the full handshake cost.
- When adaptive pooling is active, eligible drivers (SQL Server,
  PostgreSQL) warm the native pool by default
  (`ODBC_NATIVE_WARMUP_ENABLED=true`); SQL Anywhere and other
  lease-only drivers still warm through the lease pool.

### Discard and release

The agent treats every checkout as potentially poisoned by the previous
caller:

- `release(connectionId)` → routes to `poolReleaseConnection` (the
  package rolls back leftover local work before returning the slot).
- `discard(connectionId)` → also calls `poolReleaseConnection`. Direct
  `disconnect()` for pool-owned connections returns
  `ValidationError` since `odbc_fast 3.9.0` (still true in 5.0.0) —
  pool connections must always go back through the pool API.

`PoolDiscardReason.outcomeUnknown` retains ownership and capacity without
normal checkin or forced disconnect. New checkouts of the affected pool are
blocked. Failed release/disconnect also keeps the resource quarantined.
Concurrent returns are deduplicated; capacity is decremented only once after
confirmed cleanup. Unknown outcomes block adaptive fallback and automatic
quarantine recovery. Explicit runtime recovery/reload is required; recovery
does not establish whether earlier writes committed.

Known suspect connections may use the native checkin reset. Poisoned pools
with confirmed drained ownership retain the existing bounded backoff recovery.

### Connection loss and recovery

- `autoReconnectOnConnectionLost` is off on pooled, batch and streaming
  connections (see "Connection options per call path").
- `OdbcGatewayRetryCoordinator` retries a statement after a lost session
  only when it is read-only (`SqlValidator.isReadOnlyQuery`). Writes are
  not retried.
- The dead pooled session is discarded. The gateway then recycles the idle
  pool for that DSN only when no other lease is active, and at most once
  every 5 seconds (`tryRecycleIdlePoolAfterConnectionLoss`).
- Recovery events and SQL failures returned to the hub are written to
  `plug_agente_errors.log` with a DSN fingerprint and the RPC request id.
  The log never includes SQL text, parameters, or the connection string.

## Transaction control

Production `beginTransaction` call sites:

- `OdbcBatchTransactionManager.beginIfNeeded` — every transactional
  `sql.executeBatch` (and transactional bulk auto-route) goes through
  this manager.
- `OdbcBulkInsertExecutor` — chunked `executeDirect` wraps sequential
  chunks in a local transaction when atomicity is required.

```dart
await _service.beginTransaction(
  connectionId,
  savepointDialect: SavepointDialect.auto,
  accessMode: accessMode,            // inferred per batch (see below)
  lockTimeout: lockTimeout,          // from SqlExecutionOptions
);
```

### Isolation, savepoints, lock timeout

- **`SavepointDialect.auto`** — the engine resolves `SAVEPOINT` vs
  `SAVE TRANSACTION` via `SQLGetInfo`, so cross-engine batches do not
  require a dialect hint from the caller.
- **`lockTimeout`** — derived from `SqlExecutionOptions.timeoutMs` so
  the cap on lock waits scales with the caller's budget. Sub-second
  values are rounded up to 1 s by the package on engines that only
  expose seconds (MySQL, MariaDB, DB2).
- **`accessMode`** — see "Read-only inference" below.

### Read-only inference (lock-safety)

`OdbcBatchTransactionSupport.inferBatchAccessMode(List<SqlCommand>)`
walks every command in the batch. When **all** commands pass
`SqlValidator.validateSelectQuery` (i.e. start with `SELECT` / `WITH`
and contain no top-level dangerous patterns), the batch is started with
`TransactionAccessMode.readOnly`. Otherwise it stays
`TransactionAccessMode.readWrite`.

The engine-specific effect of `readOnly`:

| Engine | Behavior |
|---|---|
| PostgreSQL | `SET TRANSACTION READ ONLY` → planner can skip locking, pick snapshot reads |
| MySQL / MariaDB | hint for snapshot read |
| Oracle | `SET TRANSACTION READ ONLY` → consistent reads without row locks |
| DB2 | native hint |
| SQL Server / SQLite / Snowflake | silent no-op (no regression vs `readWrite`) |

The counter `transactional_batch_readonly_inference` in the diagnostics
snapshot makes it possible to verify the inference is firing in
production. If the counter stays at zero while the agent is busy, no
batch in that workload is read-only and the optimization has no impact —
that is still useful information.

### Transaction finalization and uncertain outcomes

`BatchTransactionGuard` uses `active`, `completing`, `committed`,
`rollingBack`, `rolledBack`, and `unconfirmed`. A commit is sent at most once;
its success must be explicit. Failed or timed-out commit never triggers an
automatic rollback. Rollback is allowed only before commit dispatch, after
confirmed completion of SQL work, and is itself confirmed before reuse.

| Trigger | Resource handling |
|---|---|
| Confirmed command failure before commit | Attempt one bounded rollback; retain its failure as secondary evidence |
| Commit failure or timeout after dispatch | Mark unconfirmed; no commit retry, rollback or normal pool return |
| SQL work pending or structured `outcomeUnknown` | Quarantine ownership; no replay or fallback |
| Deadline exhausted before begin/commit dispatch | Do not dispatch; an active transaction may still be rolled back during cleanup |
| Rollback failure or timeout | Remain unconfirmed; block reuse |
| Transactional native-pool fallback | Require proof of no execution or confirmed rollback |

`outcome_unknown=true` takes precedence over retry hints. The internal rollback
result carries confirmation/failure instead of silently completing `Future<void>`.
Primary failures retain secondary cleanup diagnostics.

Cancellation and deadline checks happen before batch commit dispatch. A refused
dispatch can still take the bounded rollback path; an in-flight commit cannot.
`SqlOperationExecutor` likewise computes its remaining commit budget before
marking commit as attempted. A locally exhausted budget is distinct from an
unknown native outcome and does not by itself prevent pre-dispatch rollback.

### Prepared statement cleanup deadline

`OdbcStatementExecutor.closePreparedStatements` shares one monotonic cleanup
budget across the close loop (15 seconds by default), rather than granting each
statement another full timeout. Pending statements retain deferred-close
ownership until terminal execution is confirmed.

New prepare/execute work is refused while cleanup is running or quarantined.
Concurrent cleanup, a close timeout or an unknown close outcome quarantines the
connection and marks it for discard; remaining closes stop. A late completion
does not automatically make that connection reusable. Runtime generation checks
prevent old cleanup from closing handles belonging to a recovered worker.
Known close failures remain visible and mark the connection for discard.

Regression coverage includes the
[`statement executor`](../../test/infrastructure/external_services/odbc_statement_executor_test.dart),
[`transaction manager`](../../test/infrastructure/external_services/odbc_batch_transaction_manager_test.dart)
and [`SQL operation executor`](../../test/application/services/sql_operation_executor_test.dart).

### Deadline near-stall warning

`OdbcBatchTransactionSupport.maybeRecordTransactionalBatchDeadlineNearStall`
runs immediately before commit. When the batch has already consumed at
least 80% of its active deadline, two things happen:

- the counter `transactional_batch_deadline_near_stall` increments;
- a `developer.log` at level `900` reports `consumed_ratio`,
  `remaining_ms`, `effective_timeout_ms`, `command_count` and a
  suggestion to either raise `timeoutMs` or split the batch.

The signal highlights a shrinking completion budget. Once commit is dispatched,
a timeout cannot authorize rollback or repeating the writes.

## DBMS detection

`mapOdbcDriverNameToDatabaseType` in
`lib/infrastructure/config/odbc_driver_database_type_mapper.dart` maps
the persisted driver name to the local `DatabaseType` enum
(`sqlServer`, `postgresql`, `sybaseAnywhere`) used by SQL builders.

1. Exact match on the three legacy strings `'SQL Server'`,
   `'PostgreSQL'`, `'SQL Anywhere'` returns immediately.
2. On miss, the call falls back to the richer
   `odbc.DatabaseType.fromDriverName(driverName)` from the package,
   which recognises `Microsoft SQL Server`, `PostgreSQL Unicode`,
   `Adaptive Server Anywhere`, `mariadb`, `oracle`, `db2`, etc.
3. If the heuristic still returns one of the three supported dialects,
   it is used directly.
4. Otherwise, the call **emits a structured `developer.log` warning at
   level 1000** with `driver_name`, `detected_engine`, and the list of
   supported dialects, then returns `DatabaseType.sqlServer` for
   compatibility with the existing SQL builders.

The fallback is deliberate: the agent currently models only three
dialects in `OdbcPaginatedSqlBuilder` and friends, but silent fallback to
SQL Server SQL on an Oracle connection would produce broken statements.
Loud fallback keeps the misconfiguration visible to operators.

Unit coverage lives in
`test/infrastructure/external_services/odbc_database_gateway_test.dart`.

## Connection options per call path

Every call path that opens a connection uses
`OdbcConnectionOptionsBuilder` (or
`OdbcStreamingConnectionOptionsBuilder` on the streaming path) to build
a `ConnectionAcquireOptions` and then maps it to `odbc.ConnectionOptions`
via `ConnectionAcquireOptionsMapper`:

| Path | Builder method | `autoReconnect` | `queryTimeout` |
|---|---|---|---|
| Standard pooled query | `forQueryExecution` / `forQueryExecutionWithTimeout` | `false` | `defaultQueryTimeout` = 60 s, or caller-provided |
| Transactional batch | `forTransactionalBatch` | `false` | `defaultTransactionalBatchTimeout` = 60 s |
| Streaming | `OdbcStreamingConnectionOptionsBuilder.build` | `false` | `defaultStreamingQueryTimeout` = 5 min |

When no ODBC profile overrides options, lease checkout and streaming
connect set `blockFetchBatchSize` to
`OdbcConnectionConstants.defaultBlockFetchBatchSize` (**256**), matching
the `odbc_fast` native default (`ODBC_FAST_BLOCK_FETCH_BATCH`).

`autoReconnectOnConnectionLost: false` for transactional batches is the
correct choice: if the connection drops mid-transaction, a silent
auto-reconnect would leave the caller with a stale `transactionId`
referring to a transaction that no longer exists on the server.

`maxResultBufferBytes` is clamped between 8 MB and **256 MB** by
`OdbcConnectionOptionsBuilder.clampedMaxResultBufferMb` so neither
under-configuration (0 MB) nor pathological values from the UI corrupt
ODBC fetch behavior.

### Slow query detection

The agent does **not** set `ConnectionOptions.slowQueryThreshold`
explicitly. The package default
(`queryTimeout * 0.8`, exposed through
`ConnectionOptions.effectiveSlowQueryThreshold`) is used everywhere.
For standard queries this means a `SlowQueryDetected` event at ~48 s;
for streaming the threshold lands at ~4 min; for transactional batches
at ~48 s. All three are reasonable budgets given the calling contexts.

## Event bus

`OdbcEventBridge` subscribes to `IAdminService.events` and serves as the
agent's single entry point for runtime observability emitted by
`odbc_fast` itself.

The bridge does three things on each event:

1. **Structured log** through `developer.log` with `name:
   'odbc_event_bridge'`, using only stable event kind/reason, attempt counts,
   pool-size deltas, duration and a SQL verb classification for slow queries.
   It never includes SQL text, parameters, connection strings, native IDs or
   raw driver messages.
2. **Counter** on `MetricsCollector`. Exposed in the diagnostics
   snapshot under the keys:
   - `odbc_event_connection_lost`
   - `odbc_event_auto_reconnect_attempted`
   - `odbc_event_worker_recovered`
   - `odbc_event_pool_resize`
   - `odbc_event_slow_query_detected`
3. **Ring buffer** of the last `kOdbcEventBridgeMaxRecentEvents` (32)
   events, surfaced as `recent_odbc_events` in
   `OdbcNativeMetricsService.collectSnapshot()`. Dashboards can render
   the most recent runtime events without scraping logs.

The bridge is primed eagerly in `setupDependencies` (after
`OdbcService.initialize()`) so it starts capturing events from boot,
and again in `reloadOdbcRuntimeDependencies` after the locator is
reinitialized. `dispose()` cancels the subscription as part of
`shutdownApp`.

## Diagnostics snapshot

`OdbcNativeMetricsService.collectSnapshot()` is the single entry point
for the diagnostics dashboard. It aggregates:

- `engine` — `service.getMetrics()` (queryCount, latency, uptime).
- `prepared_statements` — `service.getPreparedStatementsMetrics()`.
- `connection` — `validateConnectionString` result.
- `driver_capabilities` — `getDriverCapabilities` result.
- `app_pool` — health diagnostics from `IConnectionPool` +
  active count.
- `native_pool` — `poolGetStateDetailed` for the active connection
  string.
- `async_worker_pool` — `service.getWorkerPoolStats()` (returns
  `null` in sync mode → `{'available': false}` in the snapshot).
- `runtime_tuning` — current `OdbcRuntimeTuning` values.
- `sql_queue` — counters from the application-level queue.
- `recent_odbc_events` — bridge ring buffer.

The event ring is redacted by the bridge before it reaches health: it contains
only event kind, timestamp and low-cardinality operational fields. Treat it as
incident correlation data, not a query or connection diagnostic channel.

Async worker pool saturation (pending requests > 80% of cap) is logged
once per saturation episode to avoid log spam.

## Streaming

A [guarded query](../communication/socket_communication_standard.md#guarded-select-v1)
never enters database streaming. Legacy columnar metadata preserves the
one-based ordinal in the original projection even when a label is skipped.

`OdbcStreamingGateway` streams through
`OdbcBatchedStreamingQuerySource` (native `streamQueryBatched` /
`streamQueryColumnarBatched`) and falls back to high-level
`streamQuery` / `streamQueryMulti` where needed. SQL Server and SQL
Anywhere prefer **row-major** streaming; PostgreSQL may use columnar
batched decode. The executor counts the representation delivered by the
gateway. If the driver returns row maps despite a columnar-only preference,
forward those rows and include them in the stream total. A genuinely empty
result still returns without a stream ID.

Reject expired budgets before dispatch, including time spent acquiring the
connection. Successful completion waits for pull credits while rows are queued.
On abort or driver error, discard unsent chunks and close immediately, counting
only rows accepted by the transport. A failed terminal send releases the slot.
An immediate failure returns an RPC error with no SQL replay. A later failure
while draining a pending stream cannot retract its opening response.

Split oversized column vectors on
the same boundaries, preserving null positions. For multiple cursors keep
the first batch's metadata and read continuations into a bounded response
as described in the [wire contract](../communication/socket_communication_standard.md#request-sqlexecute).
The byte limit includes every copy of the rows in the primary result,
`result_sets` and `items`, including separators across batches.

Shared policy:

- named streaming uses public `streamQueryNamed` with explicit fetch and chunk
  sizes; row consumers avoid conversion to typed columnar results;
- chunk size is set by the caller; the gateway clamps
  `initialResultBufferBytes` and `maxResultBufferBytes`;
- streaming connections keep `autoReconnectOnConnectionLost` off; loss
  handling follows "Connection loss and recovery";
- connect/lease without a profile uses `blockFetchBatchSize: 256`.

### Session cache (`OdbcStreamingSessionCache`)

Idle streaming connections may be cached briefly for the same connection
string when reuse is enabled (`ODBC_STREAMING_CONNECT_REUSE_*`, default
on). **SQL Anywhere and SQL Server do not reuse streaming sessions**
(row-major family; `connectionStringEligibleForStreamingConnectReuse`) —
`odbc_fast` does not document that as safe after a finished stream.
**PostgreSQL may reuse** (columnar streaming family).

Lifecycle:

- evicted sessions are **disconnected**;
- `offer` and `drainCachedSessions` **await**
  `OdbcStreamingDisconnectTracker`;
- checkout eviction (`tryTake` on TTL expiry) disconnects in the
  **background** so checkout stays synchronous;
- a disconnect that times out stays tracked until the native call
  completes and the handle is **discarded — never reused**;
- cancel on the last chunk does **not** reuse a dirty session
  (`reuseEligible` requires a successful complete and no cancel).

`odbc_fast` 5.0.0 exposes `disconnect(connectionId)` and
`cancelStream(streamId)` only. High-level `streamQuery*` APIs do not
return a stream id, and disconnect has no force-close argument. A Dart
`.timeout()` must not abandon the native future; the tracker keeps it.

The Playground stops after 10,000 streamed rows by default and keeps
the latest 2,000 in the grid. On an unsorted, unfiltered stream PlutoGrid
checks the overlap against the displayed SQL values before dropping expired
rows and appending the new batch. The active cell stays selected while its
row remains in that overlap. Changed values or an ambiguous revision trigger
a full refresh. The [grid tests](../../test/shared/widgets/sql/query_result_data_grid_test.dart)
cover keyboard navigation, in-place edits, filters and numeric sorting.

On Windows x64 with Flutter 3.50.3 in release mode, adding 250 rows to a
growing window took a median of 12.30 ms of frame work versus 27.73 ms
on `27b946f0` across six runs. Both rounds improved. With a full window
the difference varied by round. These offscreen checks used eight synthetic
columns and exclude ODBC, GPU time and work outside frame drawing.

PlutoGrid remains the default. The optional Syncfusion adapter uses
`--dart-define=PLAYGROUND_USE_SYNCFUSION=true` at build time. Confirm
[licensing](https://pub.dev/packages/syncfusion_flutter_datagrid/license)
before running the adapter or distributing builds with its dependencies.
Runtime validation is pending. Once authorized, use the same define for
`flutter test test/shared/widgets/sql/query_result_data_grid_test.dart`
and verify filtering, focus and resizing on Windows before comparing speeds.

## Bulk insert

`OdbcBulkInsertExecutor` runs sequential `_service.bulkInsert` on a
dedicated direct connection. Chunked `executeDirect` is **atomic**:
chunks above `ODBC_BULK_INSERT_CHUNK_ROWS` (default 10k) run inside
begin/commit. `requireAtomic` forces that sequential transactional path
and **refuses parallel/BCP**, including single-chunk loads.

SQL Server loads with at least
`ODBC_BULK_INSERT_PARALLEL_ROW_THRESHOLD` rows (default 1000) may use
`bulkInsertParallel` on the adaptive pool `poolId` when
`ODBC_BULK_INSERT_PARALLEL_ENABLED=true` (default), the pool allows a
fan-out above 1 (`poolSize - 1`) **and atomicity is not required**
(`BulkInsertParallelPolicy`). Parallel/BCP failure is a typed `Failure` with
`partial_writes: true` — some rows may already have been committed and
are not rolled back as a single transaction. For parallel inserts,
`rows_inserted_before_failure` adds completed chunks and the rows confirmed
by the native diagnostic for the failed call. This lower bound can be zero
even when the outcome is unknown. Never retry a partial write automatically.

Homogeneous `INSERT` batches above
`ODBC_BATCH_BULK_INSERT_ROUTE_THRESHOLD` (default 50) may auto-route to
the native bulk path on SQL Server and PostgreSQL
(`OdbcBatchRoutingPhases`). Transactional auto-route uses
`executeOnConnection` inside the outer batch transaction (BCP off). SQL
Anywhere stays sequential.

`ODBC_BATCH_BULK_INSERT_RECOMMEND_THRESHOLD` (default 50) still promotes
the `bulk_insert` shape over `INSERT` loops when the caller submits more
than 50 homogeneous `INSERT` commands without auto-routing.

## Counters and metric keys

For Grafana/Prometheus-style dashboards, the snapshot keys relevant to
ODBC are:

- Pool lifecycle:
  - `pool_release_failure`, `pool_recycle`, `pool_recycle_failure`
  - `pool_acquire_timeout_count` (under `sql_queue`)
- Native pool fallbacks:
  - `odbc_native_pool_fallback`, `odbc_native_fallback_total`,
    `odbc_native_circuit_opened_total`, `odbc_invalid_connection_recycle_total`
- Native-compatible acquire:
  - `odbc_native_compatible_acquire_attempt`,
    `odbc_native_compatible_acquire_success`
- Quarantine and recovery:
  - `native_quarantined_pool_count`,
    `native_quarantine_recovery_scheduled`,
    `native_quarantine_slow_recovery` (`OdbcNativeConnectionPool`
    diagnostics; the adaptive pool diagnostics and `agent.getHealth` do
    not surface them)
  - `pool_recycle`, `pool_recycle_failure`,
    `odbc_worker_recovery_invalidation`
- Direct connection:
  - `direct_connection_acquire_timeout`, `direct_connection_fallback`
- ODBC runtime events (via `OdbcEventBridge`):
  - `odbc_event_connection_lost`, `odbc_event_auto_reconnect_attempted`,
    `odbc_event_worker_recovered`, `odbc_event_pool_resize`,
    `odbc_event_slow_query_detected`
- Transactional batch:
  - `transactional_batch_readonly_inference` — read-only hint fired
  - `transactional_batch_deadline_near_stall` — batch ≥80% of deadline
    on commit
- Disconnect cancellation:
  - `sql_disconnect_abort_attempt`, `sql_disconnect_abort_requested`,
    `sql_disconnect_abort_armed`, `sql_disconnect_abort_failure`

## Decision log

- **Use `waitForSlot` for native async backpressure.** The SQL queue still
  admits work; the native side waits for a worker instead of failing fast.
- **Keep `nativePoolTestOnCheckout = false` by default.** A lost session is
  discarded and the idle pool is recycled instead of probing every checkout.
- **Keep `autoReconnectOnConnectionLost = false` on every path.** The
  application retries only read-only statements after a dropped session.
  A driver reconnect would re-run writes and, on a pooled handle, connect to
  `pool://id`.
- **Keep `runInTransaction<T>` of the package out of the agent for
  batch flow.** The batch needs deadline-aware rollback timeouts,
  partial command-result reporting and native-pool fallback that the
  helper does not model.
- **Keep boxed-row JSON-RPC results.** Streaming already uses native
  columnar batched internally (`OdbcBatchedStreamingQuerySource`) and
  maps to Hub row-maps. Changing the JSON-RPC schema/dashboard contract
  to expose `TypedColumnarResult` is still deferred.
- **Gate `bulkInsertParallel` on row threshold and SQL Server only, and
  refuse it when atomicity is required.** Parallel fan-out uses every
  pooled connection but one (`poolSize - 1`); disable via
  `ODBC_BULK_INSERT_PARALLEL_ENABLED=false` when profiling shows regressions on a specific driver build. Parallel
  failure is a `Failure` that may leave partial writes.
- **Rollback transactional batches before pool release.** Do not return
  a connection with an open or unconfirmed transaction to the pool.
- **Do not reuse SQL Anywhere / SQL Server streaming sessions.**
  `odbc_fast` does not document that as safe. PostgreSQL may reuse
  idle streaming connections; cancel/timeout/evict always disconnect.
- **Cancel all active SQL work on transport disconnect.** The dispatcher keeps
  request ownership independent of ODBC statement registration, arms a
  best-effort abort for every active SQL request, and never emits a late
  cancellation response into a newer socket session.

## Benchmarks

Canonical runner (loads `.env` into the process):

```powershell
python tool/benchmarks/run_benchmark_suite.py
```

- Transaction control: `test/tool/odbc_transaction_control_benchmark_test.dart`
  (DSN via `ODBC_TEST_DSN` / `ODBC_DSN`).
- Pool modes: set `ODBC_BENCH_CONNECTION_STRING` (see
  `test/tool/odbc_pool_modes_benchmark_test.dart`).
- Gateway encoding: opt-in with `BENCHMARK_GATEWAY_ENCODING=1` **through
  the suite**. Raw `flutter test` does not inject `.env` into
  `Platform.environment` before skip checks.
- ODBC suites record a `comparison_identity` (resolved `odbc_fast` source and
  version, driver family, benchmark profile and, for streaming, workload
  shape). The comparator skips an ODBC baseline when that identity is missing
  or differs; this prevents a driver/package/workload change from being
  reported as an application regression. Promote a baseline only after three
  stable runs with the same identity.
- Operational wrappers
  (`odbc_async_benchmark.py`, `odbc_streaming_benchmark.py`,
  `odbc_driver_matrix_benchmark.py`) remain valid for a single axis.

### ODBC flow review evidence

The review delivered in commit `716b4dfa` retains synthetic benchmark sources
and samples in [measurements.zip](../../artifacts/odbc_flow_review/measurements.zip).
The [manifest](../../artifacts/odbc_flow_review/manifest.json) records the baseline
commit, archive SHA-256 and experiment limitations. Extract the archive to inspect
the `policy_perf`, `serialization_perf` and `bulk_perf` directories.

| Experiment | Decision and measured scope |
| --- | --- |
| Reuse normalized SQL within one acquire-policy call | Applied. Two Flutter JIT rounds showed approximately 41–84% lower classification time in repeated-normalization cases. The simple unparameterized probe cost approximately 0.13–0.16 microsecond more per call (4.7–6.4%). This localized cost was accepted for the larger reductions in the other measured classification paths. |
| Replace column-oriented bulk serialization with the row-oriented alternative | Rejected. The AOT comparisons did not show an overall benefit; text, decimal and binary paths regressed. Coercion differences also prevent treating the APIs as interchangeable. |
| Change bulk null-mask construction | Rejected. Gains did not remain consistent across full serialization and null patterns. Only the final v3 candidate source was retained; earlier measurements are historical, not fully reproducible source snapshots. |

The applied change shares normalization only within a call. It introduces no
cross-call SQL cache and continues to read policy configuration for each decision.
Public SQL/RPC contracts and native routing criteria remain unchanged. See the
[`policy tests`](../../test/infrastructure/external_services/native_compatible_acquire_policy_test.dart).

The policy measurements used five warmups, fifteen alternating paired samples
and two fresh processes with fixed CPU affinity. They measure classification in
Flutter JIT, not release AOT or end-to-end ODBC. These experiments do not compare
package 5.0.1 against 5.0.2 and cannot establish a package-upgrade speedup.
The commit passed the repository pre-push checks, including static analysis,
the non-live/non-slow/non-perf Flutter suite, architecture and Python tooling
checks. No benchmark or isolated regression suite closes live-engine acceptance.

## Historical 5.0.0 migration implementation and validation

This section records the original migration evidence. The test counts and driver
results below apply only to the versions exercised at the time. Current release constraints remain owned by the
[SQL operations acceptance scope](../communication/sql_operations.md#mandatory-real-engine-matrix)
and the [release manifest](../../contracts/persona-v2-release.json).

Connection builders explicitly set `replayQueriesAfterReconnect: false`.
The existing `waitForSlot`, worker/pending limits and conservative per-driver
streaming defaults remain. Changing tuning defaults requires measured gains.
The existing `meta` override remains; no other transitive package changed.
No XA/XID consumer was introduced.

Explicit prepares are owned even with a native pool and closed after confirmed
completion. Repeated SQL may reuse a bounded 64-entry LRU within one acquired
connection. Handles never cross native checkouts. Timed-out work defers closing
its pending statement, and runtime generation invalidation prevents late
completion from closing a new worker's handle. Close failures remain visible.

The multi-result collector appends continuations to one accumulator and builds
once per cursor. Complete RPC results still require full materialization;
streaming continuation batches are consumed separately with consumer backpressure.

Windows native bulk text buffers in 5.0.0 corrupted non-ASCII text in live tests
on both local drivers. The agent chooses the public prepared parameter path
before dispatch for such chunks and skips parallel native bulk for that payload.
This preserves Unicode and atomicity; its performance cost needs measurement.
ASCII and other compatible bulk payloads keep column-oriented native chunks.

Structured diagnostics use `OdbcError`/`OdbcErrorConvertible`, code, SQLSTATE,
operation and correlation IDs. RPC codes/formats are preserved; technical stack
traces, SQL, parameters and credentials stay out of client context. Late package
diagnostics are captured from public `AppLogger.logger.onRecord`, with a bounded
history and telemetry failures isolated from SQL. `ServiceLocator` does not
expose an `onDiagnostic` option. Unsupported cancellation is recorded as failure
or unavailability; accepting cancellation is not proof that SQL has stopped.

Validation artifacts: `artifacts/odbc_validation/migration_5_0_0/`.
The 4.6.0 baseline passed 109 selected ODBC tests. The local 5.0.0 suite passed
4,742 tests (five intentional skips, excluding live/slow/perf). The dedicated
regression suite covers structured timeout, uncertain commit/rollback,
explicit native-pool statements, deferred close, duplicate release,
quarantine, exhausted dispatch budget and stale-generation completion.
Fourteen live checks passed, seven per driver, with explicit SQL Server and
SQL Anywhere DSNs, disposable fixtures and confirmed teardown. They covered
queries, Unicode parameters, 20 lease/native pool cycles each, 20 slow-consumer
streaming cycles each, commit/rollback, atomic bulk and multi-result continuations.
The Windows Release build also passed. A subsequent affected ODBC/RPC/retry run
passed 581 tests after the final cleanup corrections.

Migration remains pending the complete timeout/cancel/contention/recovery and
data/encoding matrix, resource stability under failure, Windows release smoke,
and reproducible 4.6.0 / 5.0.0 corrected / 5.0.0 optimized performance comparisons.
Initial passing driver checks are not full homologation. Do not distribute
until both drivers and the release build complete the required matrix. No
performance gain is claimed and no tuning default was increased.

Keep the last homologated installer for operational rollback. Diagnose uncertain
writes/resources before any retry; restoring a build does not determine an
uncertain transaction's outcome.

Official reference: [5.0.1 changelog](https://github.com/cesar-carlos/dart_odbc_fast/blob/v5.0.1/CHANGELOG.md)
and [examples](https://github.com/cesar-carlos/dart_odbc_fast/blob/v5.0.1/example/README.md).
