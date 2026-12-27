/// Guards must be recognized even when optional JSON Schema validation is off.
abstract final class SqlQueryGuard {
  static const describeMethod = 'sql.describeQuery';
  static const describe = 'sqlDescribeQuery';
  static const readOnly = 'sqlReadOnly';
  static bool v1(Object? value) => value is int && value == 1;

  static bool _marked(Object? raw) => raw is Map && (raw.containsKey('read_only') || raw.containsKey('readOnly'));

  static bool requested(Object? method, Object? params) {
    if (method == describeMethod) return true;
    if (params is! Map || method is! String || !method.startsWith('sql.')) return false;
    if (_marked(params) || _marked(params['options'])) return true;
    final commands = params['commands'];
    return method == 'sql.executeBatch' &&
        commands is List &&
        commands.any((c) => c is Map && (_marked(c) || _marked(c['options'])));
  }

  static bool valid(Object? method, Object? id, Object? params) {
    if ((id is! String && id is! num) || params is! Map<String, dynamic>) return false;
    final token = params['client_token'];
    final database = params['database'];
    final sql = params['sql'];
    if (token is! String ||
        token.trim().isEmpty ||
        database is! String ||
        database.trim().isEmpty ||
        database.length > 500 ||
        RegExp(r'[;{}\r\n\x00]').hasMatch(database) ||
        sql is! String ||
        sql.trim().isEmpty ||
        sql.length > 1048576 ||
        (params.containsKey('params') && params['params'] is! Map<String, dynamic>) ||
        (params.containsKey('expectedStructure') && !params.containsKey('expectedSource'))) {
      return false;
    }
    const common = {'client_token', 'database', 'sql', 'params', 'expectedSource', 'expectedStructure'};
    if (method == describeMethod) {
      return v1(params['contractVersion']) && params.keys.every((k) => common.contains(k) || k == 'contractVersion');
    }
    final options = params['options'];
    const allowedOptions = {
      'read_only',
      'timeout_ms',
      'max_rows',
      'page',
      'page_size',
      'cursor',
      'execution_mode',
      'preserve_sql',
      'multi_result',
      'prefer_db_streaming',
    };
    return method == 'sql.execute' &&
        params.keys.every((k) => common.contains(k) || k == 'options') &&
        options is Map<String, dynamic> &&
        options['read_only'] == true &&
        options.keys.every(allowedOptions.contains) &&
        (!options.containsKey('multi_result') || options['multi_result'] == false) &&
        (!options.containsKey('prefer_db_streaming') || options['prefer_db_streaming'] == false);
  }

  static const maxColumns = 1024;
  static const maxColumnName = 256;

  static bool validColumns(Object? raw) {
    if (raw is! List || raw.isEmpty || raw.length > maxColumns) return false;
    const numbers = {'size', 'precision', 'scale'};
    const fields = {'name', 'ordinal', 'odbc_type', 'type_system', 'native_type', 'nullable', ...numbers};
    for (final (index, col) in raw.indexed) {
      if (col is! Map || !col.keys.every(fields.contains)) return false;
      final name = col['name'];
      final native = col['native_type'];
      if (name is! String ||
          name.trim().isEmpty ||
          name.contains('\x00') ||
          name.runes.length > maxColumnName ||
          col['ordinal'] is! int ||
          col['ordinal'] != index + 1 ||
          col.containsKey('odbc_type') != col.containsKey('type_system') ||
          col.containsKey('odbc_type') &&
              (col['odbc_type'] is! int || !const {'odbc_fast', 'odbc'}.contains(col['type_system'])) ||
          col.containsKey('native_type') &&
              (native is! String ||
                  native.trim().isEmpty ||
                  native.contains('\x00') ||
                  native.runes.length > maxColumnName) ||
          col.containsKey('nullable') && col['nullable'] is! bool ||
          numbers.any((k) => col.containsKey(k) && (col[k] is! int || (col[k] as int) < 0))) {
        return false;
      }
    }
    return true;
  }
}
