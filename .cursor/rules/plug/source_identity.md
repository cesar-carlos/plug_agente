# Physical identity and schema

## Discovery and binding

- `sql.describeSource` v1 requires `sourceDiscovery: 1` and a dedicated
  agent ODBC probe. Never accept caller SQL or direct MCP connections.
  Require an active token, agent binding, policy database and unchanged
  configuration before and after. Match DBMS metadata to `DIALETO`.
  Never infer the engine from driver names.
- Follow strict schemas and OpenRPC for native, provisioned and locator
  proofs. For [SQL Anywhere](../../../docs/communication/source_discovery.md#sql-anywhere-uuid-provisionado-pelo-dba)
  a locator alone cannot support durable MCP enrollment or execution.
  DV2-007 requires an explicit DBA-provisioned UUID v4 in a version-1
  `DBA.se7e_source_identity` marker. The technical principal needs SELECT
  only on that marker. Never expose it to skills or create or repair it at runtime.
- Re-enroll distinct copies offline with a fresh UUID before binding.
  Same-source restores keep their UUID and require pending-operation review.
  A clone with identical observed metadata may be indistinguishable.
- Require strict `expectedSource` v1 ingress for verified `sql.execute` and
  negotiate `sourceIdentity: 1`. Check the [business connection](../../../docs/communication/source_discovery.md#prova-na-própria-conexão-executora)
  before and after SELECT delivery and before starting DML. No reconnect,
  replay or unverified fallback for MCP v2. Bind journal scope and content
  to `expectedSource`. Never reexecute duplicate IDs. Live policy and
  published training still apply. Full hub and DBA restore acceptance
  remains pending. Keep deployment blocked.

## Structural inspection

Use fixed per-engine queries, authorized resources and [physical proof](../../../docs/communication/source_discovery.md#structural-inspection-sourceschema-v1)
on the executing connection. Generic helpers alone cannot establish proof.
Preserve mandatory nulls on the wire. Unknown enforcement cannot authorize
adoption. Require `sourceConstraints` v1 for constraint expectations and
verify on the same connection before and after SELECT. For transactional
guards apply [operation requirements](sql_operations.md#structure-and-authorization).

For SQL Anywhere 16 use public views and physical indexes for local
constraints. Foreign keys require verifiable current configuration. Use
`SYSTAB.table_type_str` for regular BASE/VIEW resources. Never classify
materialized views implicitly. Keep deployment blocked.

## Private structure fixtures

The wide fixture uses explicit policy for 16 resources. Only fixed companion
actions may change `wide_07`. The `rel_left/rel_link/rel_right` case checks a
reverse FK and a composite many-to-many bridge. The fixed removal step drops
only `fk_rel_right` after verifying the private database, including current
SQL Anywhere 16 proof. Reject consumer DDL or identifiers. Policy grants no
writes to these tables.
