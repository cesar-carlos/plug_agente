# Plug Agente documentation

[Repository](../readme.md) · [Project overview](project_overview.md) · [Changelog](../CHANGELOG.md)

For a code change, [find the implementation](implemente/readme.md#find-one-task)
by key or symptom. Each row leads to source, a focused check and the relevant
guide section. For installation or support, use the procedures below.

## Install and operate

| Task | Guide |
| --- | --- |
| Check Windows support, install, repair or uninstall | [Windows installation](install/readme.md) |
| Recover an agent after losing the installation or check why a provisional ID remains | [Original agent ID and CPF/CNPJ conflicts](install/installation_guide.md#recover-the-original-agent-id) |
| Update an existing installation or investigate an interrupted update | [Manual upgrade](install/auto_update_setup.md#update-an-installed-agent) and [service records](install/auto_update_setup.md#windows-service-records) |
| Verify the hub connection after installation | [Registration and heartbeat](communication/readme.md#connect-the-desktop-agent) |
| Configure a 64-bit ODBC driver | [SQL Server](database/sql_server_connection.md), [PostgreSQL](database/postgresql_connection.md) or [SQL Anywhere](database/sql_anywhere_connection.md) |
| Diagnose timeouts, queue saturation or pooling | [Tuning and diagnostics](architecture/QUICKSTART.md) and [runtime defaults](runtime/odbc_pool_and_transactions.md) |
| Review stored data and backup scope | [Local persistence](project_overview.md#local-persistence), [vault migration](../third_party/flutter_secure_storage_windows/README.md) and [backup manifest schema](backup/local_backup_manifest.schema.json) |
| Diagnose updates and review trust assumptions | [Update setup](install/auto_update_setup.md) and [threat model](security/auto_update_threat_model.md) |

## Integrate the hub

Start with the [communication index](communication/readme.md) for the
handshake, binary transport and contract tests. A method listed in
[OpenRPC](communication/openrpc.json) still requires the applicable session
capabilities, feature flags and authorization.

- [Source discovery](communication/source_discovery.md) covers database identity and structural checks.
- [Durable SQL operations](communication/sql_operations.md) covers transactions, cancellation and reconciliation. Never retry an operation with an unknown outcome.
- [Remote actions](communication/socket_agent_actions.md) covers saved actions and execution status. [Process I/O](communication/action_io.md) covers the separately negotiated byte streams.
- [Hub audit diagnostics](testing/e2e_hub.md#diagnosing-hub-audit-warnings) covers missing records, persistent storage and alerts. See [load tests](testing/e2e_hub.md#hub-audit-load-tests) for restart and recovery results.

## Develop, test and release

| Task | Guide |
| --- | --- |
| Run the desktop app from source | [Windows development setup](testing/readme.md#run-on-windows) |
| Find a layer or follow a SQL request | [Code layout](project_overview.md#layers) and [architecture](architecture/readme.md) |
| Prepare local checks, integration tests or benchmarks | [Testing](testing/readme.md) and [ODBC validation](architecture/odbc_operational_validation_runbook.md) |
| Continue a feature or check remaining work | [Implementation handoffs](implemente/readme.md#continuing-work) and [SQL acceptance matrix](communication/sql_operations.md#mandatory-real-engine-matrix) |
| Prepare a build, review exceptions or validate a feed | [Release guide](install/release_guide.md) and [installer build](../installer/readme.md) |

## Current release boundary

The [persona-v2 manifest](../contracts/persona-v2-release.json) still has
`ready: false`. Only the [listed stable builds](install/release_guide.md#stable-release-exceptions)
have individual exceptions. Each covers its exact build and stable appcast.
[Automatic application by the Windows service](implemente/plano_auto_update_evolution.md)
has separate acceptance criteria and remains disabled.

The current database scope is PostgreSQL, SQL Server and SQL Anywhere.
Dated Firebird results are historical evidence only.

## Documentation ownership

- [Repository rules](../.cursor/rules/rules_index.mdc) define development conventions.
- OpenRPC and [JSON schemas](communication/schemas/) define the wire format. The [communication standard](communication/socket_communication_standard.md) explains the implementation.
- Topic guides own procedures. Link to them from indexes using relative paths and stable section anchors.
- Update feature status in the owning plan and [keep its index entry current](implemente/readme.md#continuing-work).
- Preserve dates, versions and limitations in historical reports. Refer to the release guide for current publication criteria.
