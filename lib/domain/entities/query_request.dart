// ignore_for_file: avoid_equals_and_hash_code_on_mutable_classes
// Reason: QueryRequest uses ID-based equality for request tracking.

import 'package:plug_agente/domain/entities/expected_source.dart';
import 'package:plug_agente/domain/entities/expected_structure.dart';
import 'package:plug_agente/domain/entities/query_pagination.dart';

enum QueryProtection { readOnly, describe }

enum SqlHandlingMode {
  managed,
  preserve,
}

class QueryRequest {
  const QueryRequest({
    required this.id,
    required this.agentId,
    required this.query,
    required this.timestamp,
    this.configId,
    this.parameters,
    this.clientToken,
    this.pagination,
    this.expectMultipleResults = false,
    this.materializedRowLimit,
    this.sqlHandlingMode = SqlHandlingMode.managed,
    this.sourceRpcRequestId,
    this.expectedSource,
    this.expectedStructure,
    this.protection,
    this.guardedPagination = false,
  });

  /// Negotiated cursor binding for restricted readers. PostgreSQL also
  /// supports the original read-only paging contract.
  final bool guardedPagination;
  final QueryProtection? protection;
  final ExpectedSource? expectedSource;
  final ExpectedStructure? expectedStructure;
  final String id;
  final String agentId;
  final String? configId;
  final String query;
  final Map<String, dynamic>? parameters;
  final DateTime timestamp;

  /// Optional JSON-RPC `id` from the hub request that produced this execution.
  ///
  /// Used for correlating ODBC outcomes with RPC traffic in diagnostics UIs.
  final String? sourceRpcRequestId;

  /// Optional client token for authorization (when feature is enabled).
  final String? clientToken;
  final QueryPaginationRequest? pagination;
  final bool expectMultipleResults;

  /// Projection cap after ODBC returns, never an instruction to rewrite SQL.
  final int? materializedRowLimit;
  final SqlHandlingMode sqlHandlingMode;

  bool get preserveSql => sqlHandlingMode == SqlHandlingMode.preserve;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is QueryRequest && other.id == id;
  }

  @override
  int get hashCode => id.hashCode;
}
