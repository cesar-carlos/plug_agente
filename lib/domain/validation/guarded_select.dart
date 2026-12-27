import 'package:plug_agente/domain/validation/sql_validator.dart';

/// Conservative v1 subset. A transaction alone does not prevent external
/// effects of function calls, transaction escapes or advisory locks.
abstract final class GuardedSelect {
  static final _select = RegExp(r'^\s*select\s+', caseSensitive: false);
  static final _from = RegExp(r'\bfrom\b', caseSensitive: false);
  static final _resource = RegExp(r'^\s+[a-z_]\w*(?:\.[a-z_]\w*)?(?=\s|$)', caseSensitive: false);
  static final _extraSelect = RegExp(r'\bselect\b', caseSensitive: false);
  static final _unsafe = RegExp(
    r'[^a-zA-Z0-9_.,:*=<>! \t\r\n]|::|\b(?:into|for|lock|with|call|exec|execute|set|reset|show|begin|commit|rollback|'
    'insert|update|delete|merge|truncate|drop|create|alter|copy|union|intersect|except|next|openquery|openrowset|opendatasource|'
    r'only|table|join|apply|lateral|tablesample|use|grant|revoke|deny|declare|waitfor|print|backup|restore|dbcc)\b|\s\.|\.\s',
    caseSensitive: false,
  );

  static bool accepts(String sql) {
    final first = _select.firstMatch(sql);
    if (first == null || _unsafe.hasMatch(sql) || _extraSelect.hasMatch(sql.substring(first.end))) return false;
    final from = _from.firstMatch(sql);
    if (from == null) return false;
    // The authorization classifier does not enumerate comma-separated sources.
    final tail = sql.substring(from.end);
    return _resource.hasMatch(tail) &&
        !tail.contains(',') &&
        !_from.hasMatch(tail) &&
        SqlValidator.isReadOnlyQuery(sql) &&
        SqlValidator.validateSqlForExecution(sql).isSuccess();
  }
}
