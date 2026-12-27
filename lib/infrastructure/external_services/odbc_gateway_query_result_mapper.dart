import 'package:odbc_fast/odbc_fast.dart';
import 'package:plug_agente/core/utils/odbc_wire_cell_normalizer.dart';
import 'package:plug_agente/domain/entities/query_pagination.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_paginated_sql_builder.dart';

/// Maps `odbc_fast` query results into agent `QueryResponse` building blocks.
///
/// Extracted from `OdbcDatabaseGateway` for unit testing and readability.
class OdbcGatewayQueryResultMapper {
  OdbcGatewayQueryResultMapper._();

  static QueryPaginationInfo? buildPaginationResponse(
    QueryPaginationRequest? pagination,
    List<Map<String, dynamic>> rawData,
  ) {
    return materializePagination(pagination, rawData).pagination;
  }

  /// Shapes the response page once, reusing that list for the response and
  /// cursor. The extra look-ahead row is omitted only when it exists.
  static OdbcPaginatedMaterialization materializePagination(
    QueryPaginationRequest? pagination,
    List<Map<String, dynamic>> rawData,
  ) {
    if (pagination == null) {
      return OdbcPaginatedMaterialization(data: rawData, pagination: null);
    }

    final rawRowCount = rawData.length;
    final hasNextPage = rawRowCount > pagination.pageSize;
    final returnedRows = hasNextPage ? pagination.pageSize : rawRowCount;
    final pageData = hasNextPage ? rawData.take(returnedRows).toList(growable: false) : rawData;
    return OdbcPaginatedMaterialization(
      data: pageData,
      pagination: QueryPaginationInfo(
        page: pagination.page,
        pageSize: pagination.pageSize,
        returnedRows: returnedRows,
        hasNextPage: hasNextPage,
        hasPreviousPage: pagination.page > 1,
        currentCursor: pagination.cursor,
        nextCursor: hasNextPage
            ? OdbcPaginatedSqlBuilder.buildNextCursorToken(
                pagination: pagination,
                pageData: pageData,
              )
            : null,
      ),
    );
  }

  static List<Map<String, dynamic>> convertQueryResultToMaps(
    QueryResult result, {
    int? limit,
  }) {
    if (result.isEmpty) {
      return const <Map<String, dynamic>>[];
    }
    final names = uniqueSqlColumnNames(result.columns);
    return List<Map<String, dynamic>>.generate(
      limit != null && limit < result.rows.length ? limit : result.rows.length,
      identical(names, result.columns)
          ? result.rowAsMap
          : (index) {
              final values = result.rows[index];
              return {
                for (var i = 0; i < names.length; i++) names[i]: i < values.length ? values[i] : null,
              };
            },
      growable: false,
    );
  }

  static List<Map<String, dynamic>> buildColumnMetadataFromNames(
    List<String> columns,
  ) {
    return uniqueSqlColumnNames(
      columns,
    ).indexed.map((pair) => <String, dynamic>{'name': pair.$2, 'ordinal': pair.$1 + 1}).toList(growable: false);
  }

  static List<Map<String, dynamic>> buildColumnMetadata(
    QueryResult result,
  ) {
    final richMetadata = result.columnsMetadata;
    if (richMetadata != null && richMetadata.isNotEmpty) {
      final labels = uniqueSqlColumnNames(richMetadata.map((m) => m.name).toList(growable: false));
      return richMetadata.indexed
          .map(
            (pair) => <String, dynamic>{
              'name': labels[pair.$1],
              'ordinal': pair.$1 + 1,
              'odbc_type': pair.$2.odbcType,
              'type_system': 'odbc_fast',
            },
          )
          .toList(growable: false);
    }
    return buildColumnMetadataFromNames(result.columns);
  }
}

/// Internal result for a one-pass paginated materialization.
final class OdbcPaginatedMaterialization {
  const OdbcPaginatedMaterialization({
    required this.data,
    required this.pagination,
  });

  final List<Map<String, dynamic>> data;
  final QueryPaginationInfo? pagination;
}
