import 'package:plug_agente/domain/protocol/protocol.dart';

/// Helpers for JSON-RPC wire maps where optional schema fields must be omitted,
/// not sent as JSON `null` (JSON Schema treats present `null` as a type error).
abstract final class RpcWireMap {
  RpcWireMap._();

  static void putOptionalInt(
    Map<String, dynamic> target,
    String key,
    int? value,
  ) {
    if (value != null) {
      target[key] = value;
    }
  }

  static void putOptionalBool(
    Map<String, dynamic> target,
    String key,
    bool? value,
  ) {
    if (value != null) {
      target[key] = value;
    }
  }

  /// Removes entries whose value is `null` from [source] and nested maps/lists.
  static Map<String, dynamic> omitNullEntriesDeep(Map<String, dynamic> source) {
    return {
      for (final entry in source.entries)
        if (entry.value != null) entry.key: _sanitizeNested(entry.value),
    };
  }

  static dynamic _sanitizeNested(dynamic value) {
    if (value is Map<String, dynamic>) return omitNullEntriesDeep(value);
    if (value is Map) return omitNullEntriesDeep(Map<String, dynamic>.from(value));
    if (value is List) {
      return <dynamic>[
        for (final dynamic item in value)
          if (item != null) _sanitizeNested(item),
      ];
    }
    return value;
  }

  static List<dynamic> _sanitizeSqlItems(List<dynamic> items) {
    return items
        .map((dynamic item) => item is Map<String, dynamic> ? _sanitizeResult(item, sqlItem: true) : item)
        .toList(growable: false);
  }

  /// Preserve required nullable journal fields; null means indeterminate, never zero.
  static Map<String, dynamic> _sanitizeResult(Map<String, dynamic> result, {bool sqlItem = false}) {
    // Health diagnostics require nullable observations; null is not absence.
    if ((result['status'] == 'healthy' || result['status'] == 'degraded') &&
        result['timestamp'] is String &&
        result['version'] is String &&
        result['pool'] is Map &&
        result['sql_queue'] is Map &&
        result['queries'] is Map &&
        result['uptime_seconds'] is int) {
      return Map<String, dynamic>.from(result);
    }
    if (result['actions'] is List && result.containsKey('next_cursor')) {
      // Catalog descriptions and the terminal cursor are explicitly nullable.
      return Map<String, dynamic>.from(result);
    }
    // sourceSchema v1 has required nullable fields: schema, native metadata and nextOffset.
    // Their absence must not be confused with an observation of null/unknown.
    if (result['contractVersion'] == 1 &&
        result['identity'] is Map &&
        result['resources'] is List &&
        result['metadataPage'] is Map) {
      return Map<String, dynamic>.from(result);
    }
    final multi = result['multi_result'] == true;
    final sqlBatch =
        result['total_commands'] is int && result['successful_commands'] is int && result['failed_commands'] is int;
    // Preserve SQL cells, including positional nulls, even without an optional batch row count.
    final hasRows = sqlItem || result['row_count'] is int || result['columns'] is List;
    final ioPage =
        result['execution_id'] is String &&
        result['next_sequence'] is int &&
        result['terminal'] is bool &&
        result['output_complete'] is bool;
    // Skip the deep copy for data already in its final wire representation.
    return {
      for (final entry in result.entries)
        if (entry.value != null)
          entry.key: switch (entry.key) {
            'rows' when hasRows && entry.value is List => entry.value,
            'events' when ioPage && entry.value is List => entry.value,
            'result_sets' when multi && entry.value is List => _sanitizeSqlItems(entry.value as List<dynamic>),
            'items' when (multi || sqlBatch) && entry.value is List => _sanitizeSqlItems(entry.value as List<dynamic>),
            _ => _sanitizeNested(entry.value),
          },
      // An unsuccessful I/O lookup requires an explicit null execution identity.
      if (result['found'] == false &&
          result['reason'] == 'not_found_in_retention_window' &&
          result.containsKey('execution_id') &&
          result['execution_id'] == null)
        'execution_id': null,
      // A null receipt count means unknown delivery, not an omitted property.
      if (result['execution_id'] is String &&
          result['message_id'] is String &&
          result['sequence'] is int &&
          result.containsKey('confirmed_bytes') &&
          result['confirmed_bytes'] == null)
        'confirmed_bytes': null,
      if (result.containsKey('directlyAffectedRows') && result['directlyAffectedRows'] == null)
        'directlyAffectedRows': null,
    };
  }

  /// Strips `null` values from a prepared `rpc:response` wire object (single or batch).
  static dynamic sanitizeRpcResponseWirePayload(dynamic payload) {
    if (payload is Map<String, dynamic>) {
      return _sanitizeRpcResponseWireMap(payload);
    }
    if (payload is List<dynamic>) {
      return payload
          .map(
            (dynamic item) => item is Map<String, dynamic> ? _sanitizeRpcResponseWireMap(item) : item,
          )
          .toList(growable: false);
    }
    return payload;
  }

  static Map<String, dynamic> _sanitizeRpcResponseWireMap(Map<String, dynamic> wire) {
    final sanitized = Map<String, dynamic>.from(wire);
    final result = sanitized['result'];
    if (result is Map<String, dynamic>) {
      sanitized['result'] = _sanitizeResult(result);
    } else if (result is Map) {
      sanitized['result'] = _sanitizeResult(Map<String, dynamic>.from(result));
    }
    return sanitized;
  }

  /// Removes `null` optional fields from an [RpcResponse] `result` before replay/cache use.
  static RpcResponse sanitizeRpcResponse(RpcResponse response) {
    final result = response.result;
    if (result is! Map<String, dynamic>) {
      return response;
    }
    return RpcResponse(
      jsonrpc: response.jsonrpc,
      id: response.id,
      result: _sanitizeResult(result),
      error: response.error,
      apiVersion: response.apiVersion,
      meta: response.meta,
    );
  }
}
