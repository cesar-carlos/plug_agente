import 'package:plug_agente/domain/entities/query_pagination.dart';
import 'package:plug_agente/domain/errors/failures.dart';

/// Rebuild from a positive grammar. No implicit functions, sequences, escape
/// clauses, joins or raw user fragments cross the driver boundary.
final class RestrictedRead {
  const RestrictedRead._(this.owner, this.table, this.sql, this.bindings);
  final String owner;
  final String table;
  final String sql;
  final Map<String, dynamic> bindings;
  static const _name = '[a-zA-Z_][a-zA-Z0-9_]{0,127}';
  static final _statement = RegExp(
    '^select (?:top ([1-9][0-9]{0,5}) )?(.+?) from ($_name)\\.($_name)'
    '(?: where (.+?))?'
    '(?: order by ($_name)(?: (asc|desc))?)?\$',
    caseSensitive: false,
  );
  static final _column = RegExp('^($_name)(?: as ($_name))?\$', caseSensitive: false);
  static final _predicate = RegExp('^($_name) *(=|<>|<=|>=|<|>) *:($_name)\$');
  static final _and = RegExp(' and ', caseSensitive: false);
  static const _seek = 'plug_guarded_key';
  static Never _deny() => throw ValidationFailure('Unsupported restricted SELECT.');

  /// Bound values may only be RHS filters, never projected expressions.
  /// Describe their shape without passing a value or executing the SELECT.
  static String descriptionSql(String sql, Map<String, dynamic>? parameters) {
    if (parameters?.isNotEmpty != true && !sql.contains(':')) return sql;
    parse(sql, 'sybase', parameters);
    return sql.replaceAll(RegExp(':$_name'), 'NULL');
  }

  static RestrictedRead parse(
    String input,
    String dialect,
    Map<String, dynamic>? parameters, {
    QueryPaginationRequest? pagination,
  }) {
    if (input.length > 32768 || !const {'mssql', 'sybase'}.contains(dialect)) _deny();
    final match = _statement.firstMatch(input.trim().replaceAll(RegExp(r'[ \t\r\n]+'), ' '));
    if (match == null) _deny();
    String quote(String name) => dialect == 'mssql' ? '[$name]' : '"$name"';
    final outputs = <String, String>{};
    String projection(String raw) {
      final parsed = _column.firstMatch(raw.trim());
      if (parsed == null) _deny();
      final alias = parsed[2];
      final output = (alias ?? parsed[1]!).toLowerCase();
      if (pagination != null && outputs.containsKey(output)) _deny();
      outputs[output] = parsed[1]!;
      return quote(parsed[1]!) + (alias == null ? '' : ' AS ${quote(alias)}');
    }

    final fields = match[2]!;
    final columns = fields.split(',');
    if (columns.length > 1024) _deny();
    final list = fields == '*'
        ? '*'
        : fields.toLowerCase() == '1 as plug_probe'
        ? '1 AS plug_probe'
        : columns.map(projection).join(', ');
    final owner = match[3]!;
    final table = match[4]!;
    final predicates = <String>[];
    final bindings = <String, dynamic>{};
    for (final raw in match[5]?.split(_and) ?? const <String>[]) {
      final condition = _predicate.firstMatch(raw);
      if (condition == null || predicates.length >= 32) _deny();
      final name = condition[3]!;
      final value = parameters?[name];
      if (parameters == null ||
          !parameters.containsKey(name) ||
          value != null && value is! String && value is! bool && !(value is num && value.isFinite)) {
        _deny();
      }
      bindings[name] = value;
      predicates.add('${quote(condition[1]!)} ${condition[2]} :$name');
    }
    if (bindings.length != (parameters?.length ?? 0)) _deny();
    final sql = StringBuffer('SELECT ');
    if (match[1] != null) sql.write('TOP ${match[1]} ');
    final order = match[6];
    final direction = (match[7] ?? 'ASC').toUpperCase();
    if (pagination != null) {
      if (match[1] != null ||
          order == null ||
          pagination.orderBy.length != 1 ||
          !QueryPaginationRequest.hasValidBounds(pagination.page, pagination.pageSize, offset: pagination.offset) ||
          pagination.pageSize > 50000) {
        _deny();
      }
      final key = outputs[order.toLowerCase()];
      final term = pagination.orderBy.single;
      if (key == null ||
          term.lookupKey.toLowerCase() != order.toLowerCase() ||
          term.descending != (direction == 'DESC')) {
        _deny();
      }
      if (pagination.usesStableCursor) {
        if (bindings.keys.any((k) => k.toLowerCase() == _seek)) _deny();
        bindings[_seek] = pagination.lastRowValues.single;
        predicates.add("${quote(key)} ${term.descending ? '<' : '>'} :$_seek");
      }
      if (dialect == 'sybase') {
        sql.write('TOP ${pagination.fetchSizeWithLookAhead} ');
        if (!pagination.usesStableCursor) sql.write('START AT ${pagination.offset + 1} ');
      }
    }
    sql.write('$list FROM ${quote(owner)}.${quote(table)}');
    if (predicates.isNotEmpty) sql.write(' WHERE ${predicates.join(' AND ')}');
    if (order != null) sql.write(' ORDER BY ${quote(order)} $direction');
    if (pagination != null && dialect == 'mssql') {
      sql.write(
        ' OFFSET ${pagination.usesStableCursor ? 0 : pagination.offset} ROWS '
        'FETCH NEXT ${pagination.fetchSizeWithLookAhead} ROWS ONLY',
      );
    }
    return RestrictedRead._(owner, table, sql.toString(), bindings);
  }
}
