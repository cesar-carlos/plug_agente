# ODBC connections

[Documentation](../readme.md) · [Windows requirements](../install/requirements.md#odbc) · [Runtime policy](../runtime/odbc_pool_and_transactions.md)

## Configure the desktop agent

1. Confirm the **64-bit** ODBC driver is installed on the agent machine.
2. In the agent configuration, select the driver and enter the host, port,
   database and credentials. Use the exact installed driver name.
3. Test the connection before saving. If it fails, check the driver-specific
   address syntax and troubleshooting steps below.

| Driver guide | Address format | Native adaptive pool | Idle streaming session reuse |
| --- | --- | --- | --- |
| [SQL Server](sql_server_connection.md) | `SERVER=host,1433` | Eligible | No |
| [PostgreSQL](postgresql_connection.md) | `SERVER=host;PORT=5432` | Eligible | Short-lived, clean sessions only |
| [SQL Anywhere](sql_anywhere_connection.md) | `HOST=host:2638` | Lease/direct only | No |

[ConfigService](../../lib/application/services/config_service.dart) prefers
a saved connection string when present. Otherwise it builds one from the
driver fields. It strips passwords from generated strings before persistence.
Keep credentials out of shared examples, screenshots and logs.

<a id="variaveis-de-ambiente-equivalentes"></a>

## Configure integration tests

The variables below feed [E2EEnv](../../test/helpers/e2e_env.dart). They do
not configure the desktop connection. Use an isolated test database and
check both columns before enabling tests that write data.

| Engine | Preferred test variable | Fallback |
| --- | --- | --- |
| SQL Anywhere | `ODBC_TEST_DSN` | `ODBC_DSN` |
| SQL Server | `ODBC_TEST_DSN_SQL_SERVER` | `ODBC_DSN_SQL_SERVER` |
| PostgreSQL | `ODBC_TEST_DSN_POSTGRESQL` | `ODBC_DSN_POSTGRESQL` |

Generic tests select the first configured engine in table order, including
each engine's fallback. The RPC coverage test checks `ODBC_E2E_RPC_DSN` first.
See [test setup](../testing/e2e_setup.md) and [ODBC scenarios](../testing/e2e_odbc.md).

<a id="tuning-compartilhado"></a>
<a id="pool-adaptativo"></a>

## Tune an existing connection

Adaptive pooling is enabled by default for eligible drivers. The persisted
`feature_enable_odbc_experimental_driver_adaptive_pooling=false` setting opts
out. See [pool behavior](../runtime/odbc_pool_and_transactions.md#native-pool),
[streaming](../runtime/odbc_pool_and_transactions.md#streaming) and
[queue diagnostics](../architecture/QUICKSTART.md) before changing limits.
