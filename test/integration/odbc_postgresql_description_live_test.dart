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
    },
    skip: enabled ? false : 'Requires a disposable loopback PostgreSQL description fixture.',
    tags: const ['live'],
  );
}
