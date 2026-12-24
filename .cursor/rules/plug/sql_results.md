# Verified SQL results

## Managed pagination

For [SQL Server CTEs](../../../docs/communication/sql_operations.md#managed-pagination-cte-placement)
keep definitions at statement level. Wrap only the main SELECT and preserve
placeholder order. Accept SQL whitespace and comments between ORDER and BY.
Keep offset and cursor regressions. Pagination never authorizes a query
or expands the permitted projection grammar. MCP and the hub leave business
SQL unchanged.

Order by verified [output names](../../../docs/communication/sql_operations.md#managed-pagination-output-aliases).
Require an exact simple projection mapping for qualified inner columns in
both wrapper SQL and cursor lookup. Reject missing, ambiguous or colliding
mappings before dispatch, including unqualified ordering.

Use only JSON scalars accepted by cursor decoding. Unsupported keys,
including DateTime, use offset continuation. Preserve returned values and
their time zones.

## Materialization

Verified materialized replies, including chunked transport, must send
`truncated: false` only for complete results. Preserve upstream truncation
and legacy optional semantics elsewhere. Map malformed profiles to typed
failures. After final source checks, keep materialization failures
[non-retryable](../../../docs/communication/source_discovery.md#verified-query-response-failures)
with `QUERY_RESPONSE_UNAVAILABLE`. Never infer that SELECT did not run
or report a syntax error for a delivery failure.

## Binary type metadata

Use `type_system` to distinguish `odbc_fast` discriminants from native
ODBC codes. Unknown types never authorize [binary delivery](../../../docs/communication/sql_operations.md#binary-column-metadata-in-verified-selects).
Keep the closed binary fixture read-only and verify restart without
reseeding. Deployment remains blocked.
