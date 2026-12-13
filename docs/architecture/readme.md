# Architecture and ODBC operations

[Documentation](../readme.md) · [Project layers](../project_overview.md#layers) · [Driver configuration](../database/readme.md)

## Diagnose a running agent

| Question | Start here |
| --- | --- |
| Is the queue, connection pool or circuit breaker limiting work? | [Quick checks and health snapshots](QUICKSTART.md) |
| Which defaults and transaction guarantees apply? | [ODBC runtime](../runtime/odbc_pool_and_transactions.md) |
| Should we change worker or pending-request limits? | [Worker evaluation criteria](odbc_worker_evaluation_criteria.md) |
| How do we verify a change under load? | [Operational validation runbook](odbc_operational_validation_runbook.md) and [queue tests](../testing/sql_queue_concurrency_tests.md) |

## Trace a SQL request

Follow the [RPC dispatcher](../../lib/application/rpc/rpc_method_dispatcher.dart)
to the [SQL handlers](../../lib/application/rpc/sql_rpc_method_handler_operations.dart).
For queued work, check [queue admission](../../lib/application/queue/sql_execution_queue.dart)
before inspecting the [ODBC gateway](../../lib/infrastructure/external_services/odbc_database_gateway.dart).
The [layer boundary tests](../../test/architecture/layer_boundaries_test.dart)
check dependency direction and dispatcher responsibilities.

## Measure a change

Follow the [ODBC test setup](../testing/e2e_odbc.md) before running a live
scenario. The [operational runner](../../tool/odbc/run_odbc_operational_validation.py)
collects validation evidence. Use the [benchmark suite](../../tool/benchmarks/run_benchmark_suite.py)
or its [async](../../tool/benchmarks/odbc_async_benchmark.py),
[streaming](../../tool/benchmarks/odbc_streaming_benchmark.py) and
[driver matrix](../../tool/benchmarks/odbc_driver_matrix_benchmark.py) runners
for focused comparisons.
