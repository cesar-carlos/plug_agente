# Private SQL homologation

## Matrix and temporal declarations

The explicitly invoked [three-engine matrix](../../../docs/communication/sql_operations.md#mandatory-real-engine-matrix)
under `tool/homologation` requires all three private fixtures. Fail on missing
environment. Never skip or fall back to `.env`, configured sources or existing
DSNs. This exception to optional test skips applies only to this matrix.
Prove identity using the complete fixed metadata SELECT on the dedicated
connection. Never rely on ODBC `currentCatalog`. Include identity and row
counts in the 32-command budget. Passing cannot enable production or release.

Private publication timestamps require explicit MSSQL `temporalStorage`
of `datetime2_3`. Preserve date scalar transport shape. Without that
declaration accept only calendar dates for DATE. Accept UTC Z at second or
millisecond precision without timezone conversion. Reject invalid dates and
lossy precision. Compare storage for foreign-key and audit compatibility.
Require native boundary tests for engine certification.

## Chain companion and evidence

The [MCP companion](../../../tool/homologation/persona_chain_agent_test.dart)
uses production Socket.IO, RPC, ODBC, policy, Drift configuration and token
metadata, durable journals and real Windows DPAPI. Redirect directory lookup
only to an exclusive temporary support directory. Never mock encryption or
storage, read or migrate the operational vault, run on configured sources or
share the native DLL with a parallel Flutter runner.

On restart remove bootstrap secrets, recover stable configuration and token
identities and check unknown journals through RPC. Never recreate business
fixtures or replay SQL. Missing, corrupt or incomplete vaults must refuse
recovery without bootstrap fallback. Simulate confirmation loss only inside
the fixture after native commit.

Keep the legacy evaluator's fixed empty table. Only the operator publication
companion accepts bounded typed declarations for private `publication_*`
tables from the session manifest. Never accept consumer SQL. Prepare or clear
only in a fresh session. Discard the whole fixture after uncertain execution.
Generic cases use production hub and RPC gateways and compare complete typed
results. Follow the [verified result rules](sql_results.md#materialization)
and [source checks](source_identity.md#discovery-and-binding).

Allow a `manualTraining` deadline up to two hours only in the private fixture
manifest. Preserve automated lifetime and SQL, approval and authentication
limits. Keep stop cooperative. Serialize RPC observer metadata appends and
await them before completing responses. Surface evidence-write failures.
Never discard malformed or missing evidence or retry SQL to fix a count.

[Chain evidence](../../../docs/communication/sql_operations.md#mcp-chain-with-isolated-real-databases)
does not certify desktop bootstrap, concurrent vault access, TLS/Redis or
real crashes during commit. Keep production opt-in blocked.
