import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/settings/app_settings_store.dart';
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/value_objects/database_driver.dart';
import 'package:plug_agente/infrastructure/pool/direct_odbc_connection_limiter.dart';

import '../helpers/e2e_env.dart';
import '../helpers/odbc_e2e_coverage_sql.dart';
import '../helpers/odbc_e2e_rpc_harness.dart';

void main() async {
  await E2EEnv.load();
  final dsn = E2EEnv.odbcPostgresqlConnectionString;
  final enabled = Platform.environment['RUN_POSTGRES_DESCRIPTION_FIXTURE'] == 'true';

  test(
    'PostgreSQL via dispatcher describes without rows, refuses bad queries and keeps read-only working',
    () async {
      if (dsn == null ||
          dsn != Platform.environment['ODBC_TEST_DSN_POSTGRESQL'] ||
          !RegExp(r'^DSN=plugdesc_[a-f0-9]{12};SERVER=127\.0\.0\.1;PORT=\d+;DATABASE=e2e;').hasMatch(dsn)) {
        fail('Explicit isolated PostgreSQL description fixture required.');
      }
      final flags = FeatureFlags(InMemoryAppSettingsStore());
      final limiter = DirectOdbcConnectionLimiter(maxConcurrent: 4, acquireTimeout: const Duration(seconds: 5));
      final h = (await OdbcE2eRpcHarness.open(
        dsn,
        OdbcE2eSqlDialect.postgresql,
        guardedFlags: flags,
        directLimiter: limiter,
      ))!;
      addTearDown(() async {
        // A dispatch can complete before the dedicated native disconnect.
        // Keep the service alive until every handle has actually closed.
        try {
          final timer = Stopwatch()..start();
          while (limiter.activeCount > 0 && timer.elapsed < const Duration(seconds: 10)) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(limiter.activeCount, 0);
          expect(limiter.closedTotal, limiter.openedTotal);
        } finally {
          await h.shutdown();
        }
      });
      const sql = 'SELECT id, amount, label FROM public.plug_describe_fixture';
      const token = 'fixture-description';
      Future<RpcResponse> dispatch(String id, String statement, {bool describe = true}) => h.dispatcher.dispatch(
        RpcRequest(
          jsonrpc: '2.0',
          id: id,
          method: describe ? 'sql.describeQuery' : 'sql.execute',
          params: {
            'client_token': token,
            'database': 'e2e',
            'sql': statement,
            if (describe) 'contractVersion': 1 else 'options': {'read_only': true, 'max_rows': 1},
          },
        ),
        'e2e-agent',
        clientToken: token,
        negotiatedExtensions: const {'sqlDescribeQuery': 1, 'sqlReadOnly': 1},
      );
      expect((await dispatch('off', sql)).error, isNotNull);
      (await flags.saveGuardedQuery(describe: true, enabled: true, driver: DatabaseDriver.postgreSQL)).getOrThrow();
      final opened = limiter.openedTotal;
      final response = await dispatch('ok', sql);
      expect(response.error, isNull);
      final result = response.result! as Map<Object?, Object?>;
      expect(result.keys, unorderedEquals(['contractVersion', 'column_metadata']));
      expect(result['contractVersion'], 1);
      final columns = (result['column_metadata']! as List<Object?>).cast<Map<Object?, Object?>>();
      expect(columns.map((c) => c['name']), ['id', 'amount', 'label']);
      expect(columns.map((c) => c['ordinal']), [1, 2, 3]);
      expect(columns.first['type_system'], 'odbc');
      expect(columns.first['odbc_type'], 4);
      expect(columns[1]['precision'], 10);
      expect(columns[1]['scale'], 2);
      final bad = await dispatch('bad', 'SELECT no_such_column FROM public.plug_describe_fixture');
      expect(bad.result, isNull);
      expect((bad.error!.data as Map<Object?, Object?>)['retryable'], isFalse);
      (await flags.saveGuardedQuery(describe: false, enabled: true, driver: DatabaseDriver.postgreSQL)).getOrThrow();
      final read = await dispatch(
        'read',
        'SELECT 1 AS plug_probe FROM public.plug_describe_fixture LIMIT 1',
        describe: false,
      );
      expect(read.error, isNull);
      expect(limiter.openedTotal - opened, 3);
      expect((read.result! as Map<Object?, Object?>)['rows'], [
        {'plug_probe': 1},
      ]);
      if (Platform.environment['RUN_GUARDED_SALES_FIXTURE'] == 'true') await _checkSales(h, limiter);
    },
    skip: enabled ? false : 'Requires a disposable loopback PostgreSQL description fixture.',
    tags: const ['live'],
  );
}

Future<void> _checkSales(OdbcE2eRpcHarness harness, DirectOdbcConnectionLimiter limiter) async {
  const token = 'fixture-description';
  const sql =
      'SELECT id, branch, amount, large_id, exact_amount FROM public.plug_sales_fixture '
      'WHERE company = :company AND branch = :branch AND sale_date >= :startdate AND sale_date < :enddate ORDER BY id';
  var sequence = 0;
  Future<RpcResponse> dispatch({
    String? cursor,
    int branch = 3,
    bool describe = false,
    String end = '2027-01-01',
    bool paged = true,
  }) => harness.dispatcher.dispatch(
    RpcRequest(
      jsonrpc: '2.0',
      id: 'sales-${++sequence}',
      method: describe ? 'sql.describeQuery' : 'sql.execute',
      params: {
        'client_token': token,
        'database': 'e2e',
        'sql': sql,
        'params': {'company': 1, 'branch': branch, 'startdate': '2026-12-01', 'enddate': end},
        if (describe)
          'contractVersion': 1
        else
          'options': {
            'read_only': true,
            'max_rows': 1000,
            if (paged) ...{
              if (cursor == null) ...{'page': 1, 'page_size': 1000} else 'cursor': cursor,
            },
          },
      },
    ),
    'e2e-agent',
    clientToken: token,
    negotiatedExtensions: const {
      'sqlDescribeQuery': 1,
      'sqlReadOnly': 1,
      'sqlGuardedPagination': 1,
      'sqlDescribeQueryParams': 1,
      'paginationModes': ['page-offset', 'cursor-keyset'],
    },
  );
  Map<String, dynamic> data(RpcResponse rpc) {
    expect(rpc.error, isNull);
    return rpc.result! as Map<String, dynamic>;
  }

  final description = data(await dispatch(describe: true));
  expect(description.containsKey('rows'), isFalse);
  final columns = (description['column_metadata'] as List<dynamic>).cast<Map<String, dynamic>>();
  expect(columns.last['precision'], 25);
  expect(columns.last['scale'], 6);
  String? cursor;
  final seen = <String>{};
  final ids = <int>[];
  for (final count in [1000, 1000, 501]) {
    final result = data(await dispatch(cursor: cursor));
    expect(result['truncated'], false);
    expect(result['row_count'], count);
    final rows = (result['rows'] as List<dynamic>).cast<Map<String, dynamic>>();
    expect(rows, hasLength(count));
    for (final row in rows) {
      expect(row['branch'], 3);
      expect(row['amount'], '10.00');
      expect(row['large_id'], '9007199254740993');
      expect(row['exact_amount'], '1234567890123456789.123456');
      ids.add(row['id'] as int);
    }
    final page = result['pagination'] as Map<String, dynamic>;
    expect(page['current_cursor'], cursor);
    cursor = page['next_cursor'] as String?;
    expect(page['has_next_page'], count == 1000);
    if (count == 1000) expect(seen.add(cursor!), isTrue);
  }
  expect(cursor, isNull);
  expect(ids, List.generate(2501, (i) => i + 1));
  final before = limiter.openedTotal;
  expect((await dispatch(cursor: seen.first, branch: 9)).error, isNotNull);
  expect(limiter.openedTotal, before);
  final empty = data(await dispatch(branch: 999));
  expect(empty['rows'], isEmpty);
  expect(empty['column_metadata'], hasLength(5));
  final exact = data(await dispatch(end: '2026-12-02'));
  expect(exact['row_count'], 1000);
  expect((exact['pagination'] as Map<String, dynamic>)['has_next_page'], false);
  expect(data(await dispatch(paged: false))['truncated'], true);
}
