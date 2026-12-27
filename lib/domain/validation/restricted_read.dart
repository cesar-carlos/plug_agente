import 'package:plug_agente/domain/errors/failures.dart';

/// Rebuild from a positive grammar. No implicit functions, sequences, escape
/// clauses, joins or raw user fragments cross the driver boundary.
final class RestrictedRead {
  const RestrictedRead._(this.owner, this.table, this.sql);
  final String owner;
  final String table;
  final String sql;
  static const _name = '[a-zA-Z_][a-zA-Z0-9_]{0,127}';
  static final _statement = RegExp(
    '^select (?:top ([1-9][0-9]{0,5}) )?(.+?) from ($_name)\\.($_name)'
    '(?: where ($_name) (=|<>|<=|>=|<|>) :($_name))?'
    '(?: order by ($_name)(?: (asc|desc))?)?\$',
    caseSensitive: false,
  );
  static final _column = RegExp('^($_name)(?: as ($_name))?\$', caseSensitive: false);
  static Never _deny() => throw ValidationFailure('Unsupported restricted SELECT.');

  static RestrictedRead parse(String input, String dialect, Map<String, dynamic>? parameters) {
    if (input.length > 32768 || !const {'mssql', 'sybase'}.contains(dialect)) _deny();
    final match = _statement.firstMatch(input.trim().replaceAll(RegExp(r'[ \t\r\n]+'), ' '));
    if (match == null) _deny();
    String quote(String name) => dialect == 'mssql' ? '[$name]' : '"$name"';
    String projection(String raw) {
      final parsed = _column.firstMatch(raw.trim());
      if (parsed == null) _deny();
      final alias = parsed[2];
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
    final name = match[7];
    if ((parameters?.length ?? 0) != (name == null ? 0 : 1) ||
        name != null &&
            (parameters?.containsKey(name) != true || parameters![name] is Iterable || parameters[name] is Map)) {
      _deny();
    }
    final sql = StringBuffer('SELECT ');
    if (match[1] != null) sql.write('TOP ${match[1]} ');
    sql.write('$list FROM ${quote(owner)}.${quote(table)}');
    if (name != null) sql.write(' WHERE ${quote(match[5]!)} ${match[6]} :$name');
    if (match[8] != null) sql.write(' ORDER BY ${quote(match[8]!)} ${(match[9] ?? 'ASC').toUpperCase()}');
    return RestrictedRead._(owner, table, sql.toString());
  }
}
