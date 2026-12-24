# Persona-v2 SQL operations

## Negotiation

Before any journal or connection work, each handler checks the live
`ENABLE_SQL_OPERATIONS` homologation opt-in (default false) and the
[negotiated contract](../../../docs/communication/sql_operations.md#negotiated-transport-and-homologation-opt-in).
Reconnect after changes. Require `sqlOperations` v1, `durableJournal`,
`singleSourceTransaction` and `automaticReplay: false` on both peers.
Intersect positive limits. Refuse excess requests without clamping.
For protected batch and bulk requests also enforce the
[protected route](../../../docs/communication/sql_operations.md#protected-batch-v1).

## Journal and transaction

- Keep the [journal](../../../docs/communication/sql_operations.md#durable-identity-and-startup)
  in a separate additive Drift database with WAL and FULL synchronization.
  Store metadata only. Never store SQL, credentials or native error text.
  Schema 3 adds optional enumerated `failure_code`. Preserve terminal
  codes across lookup, duplicates and restart. Never infer a missing cause.
- Treat interrupted startup records as unknown. Never replay unknown work.
  Use a dedicated connection and transaction, a locally computed content
  hash, live policy at each step and commit, direct row limits and typed
  scalar outputs. Preserve `directlyAffectedRows: null` in storage and on
  the wire. Require physical catalog proof and one target table per write step.
- On timeout quarantine the native connection until completion. Never race
  rollback or replay against it. Maintenance drains admitted operations.

## Structure and authorization

Use exact resource names for `sql.operation.execute` and bypass legacy
decision-cache reads and writes. Quote native namespace segments separately
where supported. Historical Firebird resources remain schema-less.
Never convert snapshots or grants automatically.

`expectedStructure` requires [expectedSource](source_identity.md#discovery-and-binding),
`sqlOperations.structureGuard: 1`, `sourceSchema`, `sourceIdentity` and
`sourceConstraints` v1 for keys. Require metadata read authorization and
same-connection checks before starting the transaction. Count all fixed
metadata statements within 32 commands. Refuse unsupported peers.

## Acceptance

Negotiation grants neither authorization nor engine certification.
Coordinated installer and appcast acceptance remains blocked, including
`shared-knowledge-and-compatibility` even if a manifest omits it. Follow
[release eligibility](../../../docs/install/release_guide.md#release-eligibility)
for exact build exceptions.
