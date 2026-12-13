# SQL Anywhere Connection

[ODBC connections](readme.md) · [Test variables](readme.md#configure-integration-tests)

## Connection String Format

SQL Anywhere ODBC expects **HOST** as `host:port` (combined), not separate parameters. This matches the format used by `dbping` and `dbisql`.

### Format

```
DRIVER={SQL Anywhere 16};UID=user;PWD=password;DBN=database;HOST=host:port
```

### Parameters

| Parameter | Description                                                  |
| --------- | ------------------------------------------------------------ |
| DRIVER    | ODBC driver name (e.g. `SQL Anywhere 16`, `SQL Anywhere 17`) |
| UID       | Username                                                     |
| PWD       | Password                                                     |
| DBN       | Database name                                                |
| HOST      | `hostname:port` or `ip:port`                                 |

### Example

```
DRIVER={SQL Anywhere 16};UID=app_reader;PWD=<password>;DBN=example;HOST=localhost:2650
```

## Common Ports

- **2638** – SQL Anywhere default port
- **2650** – Common alternative

## Pool

SQL Anywhere stays on the **lease/direct** path. It is not eligible for
the native adaptive pool.

Streaming sessions are **not** reused. See the
[runtime policy](../runtime/odbc_pool_and_transactions.md) for safety constraints.

## Troubleshooting

### "Database server not found" (08001, -100)

- Verify the server is running
- Confirm host and port (use `Host=host:port` format)
- Check firewall allows the port
- Ensure 64-bit ODBC driver for 64-bit app (Plug Agente)

### Testing via CMD

Use the scripts in `tool/`:

- [test_db_cmd.bat](../../tool/fixtures/test_db_cmd.bat) – connectivity test (dbping)
- [test_select1_cmd.bat](../../tool/fixtures/test_select1_cmd.bat) – run `SELECT 1` (dbisql)

Review the scripts before running them. Keep any local credentials out of Git.
