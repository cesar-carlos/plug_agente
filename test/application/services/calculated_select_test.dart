import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/application/services/calculated_select.dart';

void main() {
  group('CalculatedSelect', () {
    test('recognizes a bounded calculation, union or derived dataset', () {
      for (final sql in [
        'SELECT 1',
        ' SELECT (+1 - 2) * -3.5 / NULLIF(2,0) AS total; ',
        "SELECT 'it''s', NULL UNION ALL SELECT 'ok', 1",
        'SELECT CASE WHEN 1 <> 0 THEN 2 WHEN 1 = 0 THEN NULL ELSE 3 END AS value',
        """
        SELECT CASE WHEN t.kind IN ('DH','PIX') THEN t.n ELSE 0 END AS result
        FROM (SELECT 'DH' AS kind, 1 AS n UNION ALL SELECT 'CC', 0) AS t ORDER BY t.n DESC, t.kind ASC
        """,
        'SELECT x.n FROM (SELECT 1 AS n) x',
      ]) {
        expect(CalculatedSelect.accepts(sql), isTrue, reason: sql);
      }
    });

    test('rejects unresolved names, executable expressions, hidden SQL and unconsumed input', () {
      for (final sql in [
        '',
        'SELECT',
        'SELECT 1.2.3',
        'SELECT ()',
        'SELECT 1 +',
        'SELECT 1,',
        'SELECT 1;;',
        'SELECT 1 INTO output_table',
        'SELECT 1; SELECT 2',
        'SELECT 1 FROM customers',
        'SELECT CURRENT_USER',
        'SELECT @@version',
        'SELECT NEXT VALUE FOR seq',
        'SELECT foo()',
        'SELECT owner.fn(1)',
        'SELECT NULLIF(1, fn())',
        'SELECT CASE WHEN 1 = 1 THEN 0 ELSE f() END',
        'SELECT CASE WHEN 1 IN (SELECT 1) THEN 1 END',
        'SELECT (SELECT id FROM protected_data)',
        'SELECT :parameter',
        'SELECT ?',
        'SELECT 1 /* hidden */',
        'SELECT 1--comment',
        'SELECT 1 // comment',
        "SELECT 'unclosed",
        r"SELECT 'a\'b'",
        'SELECT "name"',
        'SELECT [name]',
        'SELECT 1\x00',
        'SELECT 1 UNION SELECT 2',
        'SELECT 1 UNION ALL SELECT 2, 3',
        'SELECT 1 UNION ALL SELECT foo()',
        'SELECT n FROM (SELECT 1 AS n) t',
        'SELECT t.m FROM (SELECT 1 AS n) t',
        'SELECT x.n FROM (SELECT 1 AS n) t',
        'SELECT t.n FROM (SELECT t.n AS n) t',
        'SELECT t.n FROM (SELECT 1 AS n UNION ALL SELECT t.n) t',
        'SELECT t.n FROM (SELECT 1 AS n, 2 AS n) t',
        'SELECT t.n FROM (SELECT 1 AS n) t ORDER BY t.m',
        'SELECT t.n FROM (SELECT 1 AS n) t ORDER BY f()',
        'SELECT t.n FROM (SELECT 1 AS n) t, other',
        'SELECT t.n FROM (SELECT 1 AS n) t FOR UPDATE',
        'SELECT 1 FROM (DELETE FROM t) x',
        'WITH t AS (SELECT 1 AS n) SELECT n FROM t',
      ]) {
        expect(CalculatedSelect.accepts(sql), isFalse, reason: sql);
      }
    });

    test('bounds input, tokens and recursion before permitting a calculation', () {
      expect(CalculatedSelect.accepts('SELECT ${"1" * 16384}'), isFalse);
      expect(CalculatedSelect.accepts('SELECT ${"1+" * 1024}0'), isFalse);
      expect(CalculatedSelect.accepts('SELECT ${"(" * 16}1${")" * 16}'), isTrue);
      expect(CalculatedSelect.accepts('SELECT ${"(" * 17}1${")" * 17}'), isFalse);
      expect(CalculatedSelect.accepts('SELECT ${"CASE WHEN 1=1 THEN " * 100}1${" END" * 100}'), isFalse);
    });
  });
}
