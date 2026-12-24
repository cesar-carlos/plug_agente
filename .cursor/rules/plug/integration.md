# Live and integration tests

Use the [setup for the affected family](../../../docs/testing/e2e_setup.md#subdocs-por-familia)
and the matching keys in [E2EEnv](../../../test/helpers/e2e_env.dart).
For live hub work, open the corresponding [hub scenario](../../../docs/testing/e2e_hub.md)
only. For actions see the [operational gate](../../../docs/testing/e2e_setup.md#agent-actions-operational-gate-local--ci).

- Run `dart run tool/e2e/check_e2e_env.dart` before live tests.
  Read settings with `E2EEnv.load()` at the start of test `main()`.
  The helper checks the local environment file and process environment.
- API tests require `RUN_LIVE_API_TESTS` and `API_TEST_BASE_URL`.
  ODBC suites use their selected `ODBC_TEST_DSN*` values.
  Check each additional opt-in before opening a connection.
- Optional live tests must skip with a clear reason when configuration is
  absent. The explicitly invoked [private SQL matrix](homologation.md#matrix-and-temporal-declarations)
  must fail on missing prerequisites. Never use operational data as a fallback.
