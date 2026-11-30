import 'package:flutter_test/flutter_test.dart';
import 'package:odbc_fast/odbc_fast.dart' as odbc;
import 'package:uuid/uuid.dart';
import '../../test/helpers/e2e_env.dart';
import 'persona_publication_fixture.dart';

void main() {
  test('read-only installments preserve multiplicity, precedence and company scope on loopback SQL Server', () async {
    await E2EEnv.load();
    final dsn = E2EEnv.odbcSqlServerConnectionString!;
    final local = RegExp(r'(?:^|;)\s*server\s*=\s*localhost\s*(?=;|$)', caseSensitive: false);
    final temp = RegExp(r'\bdatabase\s*=\s*tempdb\s*(?=;|$)', caseSensitive: false);
    expect(local.hasMatch(dsn) && temp.hasMatch(dsn), isTrue);
    final locator = odbc.ServiceLocator()..initialize(useAsync: true);
    addTearDown(locator.shutdown);
    final svc = locator.asyncService;
    (await svc.initialize()).getOrThrow();
    final id = (await svc.connect(dsn)).getOrThrow().id;
    addTearDown(() async => (await svc.disconnect(id)).getOrThrow());
    Future<List<List<dynamic>>> sql(String text) async =>
        (await svc.executeQuery(text, connectionId: id)).getOrThrow().rows;
    expect((await sql('SELECT DB_NAME()')).single.single, 'tempdb');
    final db = 'se7e_persona_${const Uuid().v4().replaceAll('-', '').substring(0, 12)}_test';
    await sql('CREATE DATABASE [$db]');
    addTearDown(() async {
      await sql('DROP DATABASE [$db]');
    });
    final fixture = PublicationFixture(svc, dsn.replaceFirst(temp, 'Database=$db'), db, 'mssql', [
      {
        'table': installmentHeapTable,
        'readOnlyHeap': true,
        'primaryKey': <String>[],
        'columns': [
          for (final n in ['codempresa', 'codprodutovendido', 'gerafinanceiro'])
            {
              'name': n,
              'type': n == 'gerafinanceiro' ? 'string' : 'integer',
              'nullable': n == 'gerafinanceiro',
              'generated': false,
            },
        ],
      },
    ]);
    await fixture.initialize();
    final rows = [
      (1, 1, 'Nao'),
      (1, 1, 'Sim'),
      (1, 1, 'Sim'),
      (1, 2, 'Nao'),
      (1, 2, null),
      (1, 3, null),
      (1, 4, null),
      (2, 2, 'Sim'),
    ];
    await fixture.prepare([
      {
        'table': installmentHeapTable,
        'rows': [
          for (final (company, sale, flag) in rows)
            {
              'codempresa': {'type': 'integer', 'value': '$company'},
              'codprodutovendido': {'type': 'integer', 'value': '$sale'},
              'gerafinanceiro': {'type': flag == null ? 'null' : 'string', 'value': flag},
            },
        ],
      },
    ]);
    final t = '[$db].$installmentHeapTable';
    expect(
      (await sql(
        "SELECT COUNT(*) FROM $t WHERE codempresa=1 AND codprodutovendido=1 AND gerafinanceiro='Sim'",
      )).single.single.toString(),
      '2',
    );
    const correlation = 'p.codempresa=v.empresa AND p.codprodutovendido=v.venda';
    final result = await sql("""
      SELECT CASE WHEN EXISTS(SELECT 1 FROM $t p WHERE $correlation AND p.gerafinanceiro='Sim') THEN 'SIM'
                  WHEN EXISTS(SELECT 1 FROM $t p WHERE $correlation AND p.gerafinanceiro IS NOT NULL) THEN 'NAO'
                  WHEN v.op='S' THEN 'SIM' ELSE 'NAO' END
      FROM (VALUES (1,1,'N'),(1,2,'S'),(1,3,'S'),(1,4,'N'),(1,5,'S'),(1,6,'N'),(2,2,'N')) v(empresa,venda,op)
      ORDER BY v.empresa,v.venda
    """);
    expect(result.map((r) => r.single), ['SIM', 'NAO', 'SIM', 'NAO', 'SIM', 'NAO', 'SIM']);
    await fixture.clear();
    expect((await sql('SELECT COUNT(*) FROM $t')).single.single.toString(), '0');
  });
}
