/// A small, closed grammar for a single SELECT over literals. Parse the
/// original text: stripping comments or folding whitespace can change SQL.
final class CalculatedSelect {
  CalculatedSelect._(this._tokens);

  static const _maxLength = 16384;
  static const _maxTokens = 2048;
  static const _maxDepth = 16;
  static final _token = RegExp(
    r'[ \t\r\n]+|[A-Za-z_][A-Za-z_0-9]*|[0-9]+(?:\.[0-9]+)?|'
    "'(?:[A-Za-z0-9 _.,:+/-]|'')*'|>=|<=|<>|!=|[.,()+*/=<>;-]",
  );
  static final _literal = RegExp("^['0-9]");
  static final _identifier = RegExp(r'^[a-z_][a-z_0-9]{0,62}$');
  static const _operators = {'+', '-', '*', '/', '=', '<', '>', '<=', '>=', '<>', '!='};
  static const _reserved = {
    'select',
    'from',
    'where',
    'as',
    'into',
    'join',
    'union',
    'all',
    'order',
    'by',
    'asc',
    'desc',
    'case',
    'when',
    'then',
    'else',
    'end',
    'in',
    'nullif',
    'null',
    'exec',
    'execute',
    'go',
  };

  static bool accepts(String sql) {
    if (sql.length > _maxLength || sql.contains('--') || sql.contains('/*') || sql.contains('//')) return false;
    final tokens = <String>[];
    var offset = 0;
    while (offset < sql.length) {
      final match = _token.matchAsPrefix(sql, offset);
      if (match == null) return false;
      offset = match.end;
      final text = match[0]!;
      if (text.trim().isEmpty) continue;
      if (tokens.length == _maxTokens) return false;
      tokens.add(text.toLowerCase());
    }
    try {
      final parser = CalculatedSelect._(tokens);
      parser._query();
      parser._take(';');
      return parser._next.isEmpty;
    } on FormatException {
      return false;
    }
  }

  final List<String> _tokens;
  int _position = 0;
  final _references = <(String, String)>[];
  String get _next => _position == _tokens.length ? '' : _tokens[_position];

  bool _take(String token) {
    if (_next != token) return false;
    _position++;
    return true;
  }

  void _require(String token) {
    if (!_take(token)) _reject();
  }

  static Never _reject() => throw const FormatException('Outside calculated SELECT grammar');

  String _name() {
    if (!_identifier.hasMatch(_next) || _reserved.contains(_next)) _reject();
    return _tokens[_position++];
  }

  void _query() {
    final projection = _projection();
    if (_take('from')) {
      _require('(');
      final outerReferences = _references.length;
      final columns = _projection();
      _union(columns.width);
      if (_references.length != outerReferences) _reject();
      _require(')');
      _take('as');
      final alias = _name();
      if (_take('order')) {
        _require('by');
        do {
          _reference();
          if (!_take('asc')) _take('desc');
        } while (_take(','));
      }
      // Both the qualifier and column must be declared here. The inner
      // rows must be entirely literal, with no correlated identifiers.
      if (_references.any((ref) => ref.$1 != alias || !columns.names.contains(ref.$2))) _reject();
    } else {
      _union(projection.width);
      if (_references.isNotEmpty) _reject();
    }
  }

  void _union(int width) {
    while (_take('union')) {
      _require('all');
      if (_projection().width != width) _reject();
    }
  }

  ({int width, Set<String> names}) _projection() {
    _require('select');
    var width = 0;
    final aliases = <String>{};
    do {
      _expression(0);
      if (_take('as') && !aliases.add(_name())) _reject();
      width++;
    } while (_take(','));
    return (width: width, names: aliases);
  }

  void _reference() {
    final qualifier = _name();
    _require('.');
    _references.add((qualifier, _name()));
  }

  void _expression(int depth) {
    if (depth > _maxDepth) _reject();
    _operand(depth);
    while (_operators.contains(_next)) {
      _position++;
      _operand(depth);
    }
    if (_take('in')) {
      _require('(');
      do {
        _expression(depth + 1);
      } while (_take(','));
      _require(')');
    }
  }

  void _operand(int depth) {
    if (!_take('-')) _take('+');
    if (_take('(')) {
      _expression(depth + 1);
      _require(')');
    } else if (_take('nullif')) {
      _require('(');
      _expression(depth + 1);
      _require(',');
      _expression(depth + 1);
      _require(')');
    } else if (_take('case')) {
      do {
        _require('when');
        _expression(depth + 1);
        _require('then');
        _expression(depth + 1);
      } while (_next == 'when');
      if (_take('else')) _expression(depth + 1);
      _require('end');
    } else if (_literal.hasMatch(_next)) {
      _position++;
    } else if (!_take('null')) {
      _reference();
    }
  }
}
