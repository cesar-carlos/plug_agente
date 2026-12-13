# PostgreSQL Connection

[ODBC connections](readme.md) · [Test variables](readme.md#configure-integration-tests)

## Connection string format

The [agent connection builder](../../lib/application/services/config_service.dart)
uses separate server and port fields. Select the 64-bit driver name exactly
as installed. Use the Unicode driver when available.

### Format

```text
DRIVER={PostgreSQL Unicode};SERVER=host;PORT=5432;DATABASE=name;UID=user;PWD=<password>
```

### Parameters

| Field | Value |
| --- | --- |
| `DRIVER` | Installed driver name, such as `PostgreSQL Unicode` or `PostgreSQL ANSI` |
| `SERVER` and `PORT` | Hostname or IP address and TCP port |
| `DATABASE` | Target database |
| `UID` and `PWD` | Login and password for the target environment |

### Example

```text
DRIVER={PostgreSQL Unicode};SERVER=localhost;PORT=5432;DATABASE=example;UID=app_reader;PWD=<password>
```

## Common ports

PostgreSQL commonly listens on TCP port `5432`.

<a id="pool-adaptativo"></a>

## Adaptive pool

PostgreSQL is eligible for native adaptive pooling. Before increasing
concurrency, measure cancellation, lock timeouts and streaming under
representative load. See [worker evaluation criteria](../architecture/odbc_worker_evaluation_criteria.md).

PostgreSQL **may reuse** idle streaming connections (short TTL cache in
`OdbcStreamingSessionCache`). Evicted sessions are disconnected; a
timeout disconnect is discarded and never reused. Cancel on the last
chunk does not reuse a dirty session.

## Troubleshooting

### "Connection refused" / "could not translate host name"

- Check the host name and the server's `listen_addresses` setting.
- Confirm the configured port is reachable from the agent machine.
- Check that the installed ODBC driver is 64-bit.

### "FATAL: password authentication failed"

Check the credentials and the matching `pg_hba.conf` rule for the database,
login and client address. Confirm that the driver uses the TLS and
authentication settings required by the server.

### Testing via CMD

If `psql` is available, run a read-only probe with your test credentials.
Then verify the ODBC connection in the desktop agent.

```powershell
psql -h localhost -p 5432 -U app_reader -d example -c "SELECT 1"
```
