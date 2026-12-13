# SQL Server connection

[ODBC connections](readme.md) · [Test variables](readme.md#configure-integration-tests)

## Connection string format

The [agent connection builder](../../lib/application/services/config_service.dart)
joins the server and TCP port with a comma. In the desktop form, enter the host
and port in their respective fields. For a complete connection string, use
the following format with your installed driver name.

```text
DRIVER={ODBC Driver 17 for SQL Server};SERVER=db.example.test,1433;DATABASE=example;UID=app_reader;PWD=<password>
```

| Field | Value |
| --- | --- |
| `DRIVER` | Exact 64-bit driver name, such as `ODBC Driver 17 for SQL Server` or `ODBC Driver 18 for SQL Server` |
| `SERVER` | Host and listener port, commonly `1433`. For a custom listener use, for example, `db.example.test,1435`. |
| `DATABASE` | Database accessible to the configured login |
| `UID` and `PWD` | SQL login and password for the intended environment |

## Troubleshooting

- **Login timeout**. Check TCP/IP in SQL Server Configuration Manager, the
  instance's actual listener port and firewall access from the agent machine.
- **Login failed**. Check the login, authentication mode and access to the
  selected database.
- **Certificate error**. Verify the server name, certificate chain and client
  trust configuration for the installed driver.

To isolate a connectivity problem with `sqlcmd` installed, run a read-only
probe from the agent machine. Substitute your test host, database and login.
Let the client prompt for the password.

```powershell
sqlcmd -S db.example.test,1433 -d example -U app_reader -Q "SELECT 1"
```

Then test the saved configuration in the agent. See the [pool and streaming
matrix](readme.md#configure-the-desktop-agent) for connection reuse and the
[runtime options](../runtime/odbc_pool_and_transactions.md#connection-options-per-call-path)
for fetch settings.
