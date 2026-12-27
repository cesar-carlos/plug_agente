import 'dart:convert';

import 'package:plug_agente/core/constants/connection_constants.dart';
import 'package:plug_agente/core/utils/json_utf8_budget.dart';

/// Truncates payloads above a UTF-8 byte budget when shipping them to the
/// message tracer; below the budget the original object is returned untouched
/// so logs preserve diagnostic detail.
///
/// Includes a cheap structural short-circuit that skips the JSON encode/budget
/// probe for obvious "small" payloads (most heartbeats, acks, simple RPC
/// requests/responses) — saves an allocation per logged event.
class PayloadLogSummarizer {
  PayloadLogSummarizer({
    required this.thresholdBytes,
    int? shortCircuitMaxMapEntries,
    int? shortCircuitMaxStringChars,
  }) : shortCircuitMaxMapEntries = shortCircuitMaxMapEntries ?? 32,
       shortCircuitMaxStringChars = shortCircuitMaxStringChars ?? 256;

  final int thresholdBytes;
  final int shortCircuitMaxMapEntries;
  final int shortCircuitMaxStringChars;

  /// Returns [data] when the encoded JSON fits under [thresholdBytes], or a
  /// summary map describing the payload otherwise. Returns [data] unchanged on
  /// any unexpected encoding error.
  dynamic summarize(String direction, String event, dynamic data) {
    if (_isObviouslySmall(data)) {
      return data;
    }
    try {
      if (jsonUtf8BytesWithinBudget(data, thresholdBytes) != null) return data;
      return <String, Object?>{
        '_log': 'payload_summary',
        'direction': direction,
        'event': event,
        'truncated': true,
        'threshold_bytes': thresholdBytes,
        if (data is Map<String, dynamic>) ..._shallowRpcLogHints(data),
        if (data is List<dynamic>) 'list_length': data.length,
      };
    } on Object {
      return data;
    }
  }

  /// Returns `true` when the JSON-encoded representation of [payload] would
  /// exceed [budgetBytes]. Used by the transport to decide if a payload is
  /// over the negotiated logical limit before attempting to send it.
  bool exceedsByteBudget(dynamic payload, int budgetBytes) {
    if (budgetBytes <= 0) {
      return false;
    }
    // This shortcut only proves that a response fits. Never use a size
    // estimate to skip validation or reject a payload.
    if (budgetBytes == ConnectionConstants.socketOutgoingContractValidationMaxBytes &&
        payload is Map<String, dynamic> &&
        payload['result'] is Map<String, dynamic>) {
      final rows = (payload['result'] as Map<String, dynamic>)['rows'];
      if (rows is List && rows.length >= 32 && rows.length <= 2500 && _JsonBound(budgetBytes).fits(payload)) {
        return false;
      }
    }
    try {
      return jsonUtf8BytesWithinBudget(payload, budgetBytes) == null;
    } on Object {
      return false;
    }
  }

  Map<String, Object?> _shallowRpcLogHints(Map<String, dynamic> map) {
    return <String, Object?>{
      if (map.containsKey('id')) 'id': map['id'],
      if (map.containsKey('method')) 'method': map['method'],
      if (map.containsKey('jsonrpc')) 'jsonrpc': map['jsonrpc'],
    };
  }

  bool _isObviouslySmall(dynamic data) {
    if (data == null || data is num || data is bool) return true;
    if (data is String) {
      return data.length < shortCircuitMaxStringChars;
    }
    if (data is Map<String, dynamic>) {
      if (data.length >= shortCircuitMaxMapEntries) return false;
      for (final value in data.values) {
        if (value is String) {
          if (value.length >= shortCircuitMaxStringChars) return false;
          continue;
        }
        if (value is num || value is bool || value == null) continue;
        return false;
      }
      return true;
    }
    return false;
  }
}

/// Local to a single synchronous measurement. Charge the comma even after the
/// last entry and allow a six-byte escape for each UTF-16 code unit.
final class _JsonBound {
  _JsonBound(this.budget);
  final int budget;
  final _keys = <String, int>{};
  final _lists = Map<List<dynamic>, int>.identity();

  bool fits(Object? value) => _bound(value, budget, 0) <= budget;

  int _bound(Object? value, int remaining, int depth) {
    if (depth > 32 || remaining < 0) return budget + 1;
    if (value == null) return 4;
    if (value is String) return 2 + 6 * value.length;
    if (value is bool) return 5;
    if (value is int) return 20;
    if (value is double && value.isFinite) return 32;
    var size = 2;
    if (value is List<dynamic>) {
      final cached = _lists[value];
      if (cached != null) return cached;
      for (final item in value) {
        size += 1 + _bound(item, remaining - size, depth + 1);
        if (size > remaining) return budget + 1;
      }
      if (value.length > 16) _lists[value] = size;
      return size;
    }
    if (value is Map<String, dynamic>) {
      for (final entry in value.entries) {
        final key = entry.key;
        if (key.length > 1024 || _keys.length > 1024) return budget + 1;
        final cost = _keys[key] ??= utf8.encode(jsonEncode(key)).length + 2;
        size += cost + _bound(entry.value, remaining - size, depth + 1);
        if (size > remaining) return budget + 1;
      }
      return size;
    }
    return budget + 1;
  }
}
