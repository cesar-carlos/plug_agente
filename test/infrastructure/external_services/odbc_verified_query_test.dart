import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:odbc_fast/odbc_fast.dart' as odbc;
import 'package:plug_agente/core/utils/rpc_wire_map.dart';
import 'package:plug_agente/domain/entities/expected_source.dart';
import 'package:plug_agente/domain/entities/expected_structure.dart';
import 'package:plug_agente/domain/entities/query_pagination.dart';
import 'package:plug_agente/domain/entities/query_request.dart';
import 'package:plug_agente/domain/entities/query_response.dart';
import 'package:plug_agente/domain/entities/source_schema.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/validation/restricted_read.dart';
import 'package:plug_agente/domain/validation/sql_validator.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_guarded_query.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_restricted_reader.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_source_discovery.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_verified_query.dart';
import 'package:plug_agente/infrastructure/external_services/source_schema_sql.dart';
import 'package:plug_agente/infrastructure/pool/direct_odbc_connection_limiter.dart';
import 'package:plug_agente/infrastructure/validation/rpc_request_schema_sql_params_validator.dart';
import 'package:plug_agente/infrastructure/validation/schema_loader.dart';
import 'package:result_dart/result_dart.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../application/services/sql_operation_executor_test.dart' show fixtureConfig;
import 'odbc_sql_operation_transaction_test.dart' show Native, Strings, info;

class BrokenResponseResult extends Mock implements odbc.QueryResult {}

void main() {
  setUpAll(() => registerFallbackValue(const odbc.ConnectionOptions()));
  late Native native;
  late Strings strings;
  late DirectOdbcConnectionLimiter limiter;
  late OdbcSourceDiscovery sessions;
  late OdbcVerifiedQuery query;
  final metadataSql = OdbcSourceDiscovery.metadataSql('postgres');
  const metadata = odbc.QueryResult(
    columns: ['db', 'cluster_id', 'db_id'],
    rows: [
      ['test_db', 'cluster', '17'],
    ],
    rowCount: 1,
  );
  setUp(() {
    native = Native();
    strings = Strings();
    limiter = DirectOdbcConnectionLimiter(maxConcurrent: 1, acquireTimeout: const Duration(seconds: 1));
    sessions = OdbcSourceDiscovery(native, strings, limiter);
    query = OdbcVerifiedQuery(sessions);
    when(() => strings.resolveConnectionString(fixtureConfig)).thenReturn('DRIVER={fixture};DATABASE=test_db;');
    when(() => native.connect(any(), options: any(named: 'options'))).thenAnswer(
      (_) async => Success(
        odbc.Connection(id: 'dedicated', connectionString: '', createdAt: DateTime.utc(2026), isActive: true),
      ),
    );
    when(() => native.disconnect('dedicated')).thenAnswer((_) async => const Success(unit));
    when(() => native.getConnectionDbmsInfo('dedicated')).thenAnswer((_) async => Success(info('postgres')));
    when(
      () => native.executeQueryNamed('dedicated', metadataSql, const {}),
    ).thenAnswer((_) async => const Success(metadata));
    when(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any())).thenAnswer(
      (_) async => const Success(
        odbc.QueryResult(
          columns: ['id'],
          rows: [
            [7],
          ],
          rowCount: 1,
        ),
      ),
    );
  });
  group('guarded requests', () {
    const select = 'SELECT id FROM fixture';
    const db = 'test_db';
    const id = 'dedicated';
    final config = fixtureConfig.copyWith(agentId: 'agent');
    Future<Result<QueryResponse>> run(
      QueryProtection protection, {
      String sql = select,
      Map<String, dynamic>? params,
    }) => query.execute(
      QueryRequest(
        id: 'req',
        agentId: 'agent',
        query: sql,
        parameters: params,
        timestamp: DateTime.utc(2026),
        protection: protection,
      ),
      config,
      db,
      const Duration(seconds: 3),
    );
    const sessionReadOnly = "SELECT pg_catalog.set_config('default_transaction_read_only', 'on', false) AS mode";
    void postgres({String mode = 'on', String sessionMode = 'on', bool rollbackFails = false}) {
      when(() => native.executeQueryNamed(id, sessionReadOnly, const {})).thenAnswer(
        (_) async => Success(
          odbc.QueryResult(
            columns: const ['mode'],
            rowCount: 1,
            rows: [
              [sessionMode],
            ],
          ),
        ),
      );
      when(
        () => native.beginTransaction(id, accessMode: odbc.TransactionAccessMode.readOnly),
      ).thenAnswer((_) async => const Success(41));
      when(
        () => native.rollbackTransaction(id, 41),
      ).thenAnswer((_) async => rollbackFails ? Failure(Exception('rollback failed')) : const Success(unit));
      when(() => native.executeQueryNamed(id, OdbcGuardedQuery.readOnlyProbe, const {})).thenAnswer(
        (_) async => Success(
          odbc.QueryResult(
            columns: const ['mode'],
            rowCount: 1,
            rows: [
              [mode],
            ],
          ),
        ),
      );
    }

    void anywhere({List<List<dynamic>> rows = const [], String uuid = '6be9309b-7e6c-4c00-8831-bb0123456789'}) {
      when(() => native.getConnectionDbmsInfo(id)).thenAnswer((_) async => Success(info('sybase_asa')));
      when(() => native.executeQueryNamed(id, OdbcSourceDiscovery.metadataSql('sybase'), const {})).thenAnswer(
        (_) async => Success(
          odbc.QueryResult(
            columns: const ['db', 'uuid', 'version'],
            rowCount: 1,
            rows: [
              [db, uuid, '1'],
            ],
          ),
        ),
      );
      when(
        () => native.executeQueryNamed(id, any(that: contains('sa_describe_query(')), {'statement': select}),
      ).thenAnswer(
        (_) async => Success(odbc.QueryResult(columns: List.filled(9, 'column'), rows: rows, rowCount: rows.length)),
      );
    }

    test('SQL Anywhere checks direct and inherited permissions against the correct catalog keys', () {
      // Mirror the relevant SQL Anywhere 16 catalog columns. Only session
      // expressions are substituted so a missing column fails at prepare time.
      final catalog = sqlite.sqlite3.openInMemory();
      addTearDown(catalog.close);
      catalog.execute('''
        ATTACH DATABASE ':memory:' AS SYS;
        CREATE TABLE SYS.SYSUSER(user_id, user_name);
        CREATE TABLE SYS.SYSTAB(table_id, creator, table_name, table_type_str, server_type);
        CREATE TABLE SYS.SYSTABCOL(table_id, column_type);
        CREATE TABLE SYS.SYSTABLEPERM(stable_id, grantee, selectauth, insertauth,
          updateauth, deleteauth, alterauth, loadauth, truncateauth);
        CREATE TABLE SYS.SYSCOLPERM(table_id, grantee, privilege_type, is_grantable);
        INSERT INTO SYS.SYSUSER VALUES (1,'bi'),(2,'reader'),(3,'PUBLIC');
        INSERT INTO SYS.SYSTAB VALUES (17,1,'vendas','BASE',1);
        INSERT INTO SYS.SYSTABLEPERM VALUES (18,2,'Y','N','N','N','N','N','N');
      ''');
      String catalogSql(String mode) => OdbcRestrictedReader.anywhere
          .replaceAll('CURRENT USER', "'reader'")
          .replaceAll("DB_PROPERTY('ReadOnly')", mode)
          .replaceAll("CONNECTION_PROPERTY('quoted_identifier')", "'On'");
      bool permitted() => catalog.select(catalogSql("'Off'"), ['bi', 'vendas']).isNotEmpty;

      expect(permitted(), isFalse, reason: 'A grant on another table does not authorize Vendas.');
      catalog.execute("INSERT INTO SYS.SYSTABLEPERM VALUES (17,2,'Y','N','N','N','N','N','N')");
      expect(permitted(), isTrue);
      for (final mode in ['On', 'Off']) {
        expect(catalog.select(catalogSql("'$mode'"), ['bi', 'vendas']).single.values.toList(), ['reader', mode, '17']);
      }
      for (final invalid in ['NULL', "''", "'Off                unknown'"]) {
        expect(catalog.select(catalogSql(invalid), ['bi', 'vendas']), isEmpty);
      }
      catalog.execute("INSERT INTO SYS.SYSTABLEPERM VALUES (17,3,'N','N','Y','N','N','N','N')");
      expect(permitted(), isFalse, reason: 'PUBLIC grants UPDATE.');
      catalog.execute("UPDATE SYS.SYSTABLEPERM SET updateauth='N', truncateauth='Y' WHERE grantee=3");
      expect(permitted(), isFalse, reason: 'PUBLIC grants TRUNCATE.');
      catalog.execute('DELETE FROM SYS.SYSTABLEPERM WHERE grantee=3');
      catalog.execute("INSERT INTO SYS.SYSCOLPERM VALUES (17,2,2,'N')");
      expect(permitted(), isFalse, reason: 'The reader has a non-SELECT column permission.');
    });

    test('SQL Anywhere binds the description and keeps declared sizes separate from numeric precision', () async {
      anywhere(
        rows: [
          [1, 'id', 'numeric(9,2)', 'numeric', 0, 9, 2, 0, 2],
          [2, 'notes', 'varchar(64)', 'varchar', 1, 64, 0, 0, 2],
        ],
      );
      final result = (await run(QueryProtection.describe)).getOrThrow();
      expect(result.data, isEmpty);
      expect(result.columnMetadata, [
        {'ordinal': 1, 'name': 'id', 'native_type': 'numeric(9,2)', 'nullable': false, 'precision': 9, 'scale': 2},
        {'ordinal': 2, 'name': 'notes', 'native_type': 'varchar(64)', 'nullable': true, 'size': 64},
      ]);
      verify(
        () => native.executeQueryNamed(id, any(that: contains('sa_describe_query(')), {'statement': select}),
      ).called(1);
      verifyNever(() => native.executeQueryNamed(id, select, any()));
    });
    test('SQL Anywhere describes bound filters without passing values to the metadata engine', () async {
      anywhere();
      const raw = 'SELECT amount FROM app.sales WHERE company = :company AND branch = :branch ORDER BY amount';
      const shaped = 'SELECT amount FROM app.sales WHERE company = NULL AND branch = NULL ORDER BY amount';
      when(() => native.executeQueryNamed(id, OdbcGuardedQuery.anywhereSql, {'statement': shaped})).thenAnswer(
        (_) async => Success(
          odbc.QueryResult(
            columns: List.filled(9, 'c'),
            rowCount: 1,
            rows: const [
              [1, 'amount', 'numeric(25,6)', 'numeric', 0, 25, 6, 0, 1],
            ],
          ),
        ),
      );
      final result = (await run(
        QueryProtection.describe,
        sql: raw,
        params: {'company': 1, 'branch': "x'; DROP"},
      )).getOrThrow();
      expect(result.columnMetadata!.single['precision'], 25);
      expect(result.columnMetadata!.single['scale'], 6);
      verifyNever(() => native.executeQueryNamed(id, raw, any()));
      verifyNever(() => native.executeQueryNamed(id, shaped, any()));
    });
    test('SQL Anywhere rejects added keys, partial rows and unprovisioned sources', () async {
      for (final row in [
        [1, 'a', 'int', 'int', 0, 4, 0, 1, 1],
        [1, 'a', 'int', 'int', 0, 4, 0, 0, 2],
        [1, 'a', 'int', 'int', null, 4, 0, 0, 1],
        [1, 'a', 'numeric', 'numeric', 1, 2, 3, 0, 1],
      ]) {
        anywhere(rows: [row]);
        expect((await run(QueryProtection.describe)).exceptionOrNull(), isA<domain.ValidationFailure>());
      }
      anywhere(uuid: 'invalid');
      expect((await run(QueryProtection.describe)).exceptionOrNull(), isA<domain.DatabaseFailure>());
      verifyNever(() => native.executeQueryNamed(id, select, any()));
    });

    void sqlServer(List<List<dynamic>> rows) {
      when(() => native.getConnectionDbmsInfo(id)).thenAnswer((_) async => Success(info('sqlserver')));
      when(() => native.executeQueryNamed(id, OdbcSourceDiscovery.metadataSql('mssql'), const {})).thenAnswer(
        (_) async => const Success(
          odbc.QueryResult(
            columns: ['db', 'machine', 'instance', 'db_guid', 'fork_guid'],
            rowCount: 1,
            rows: [
              [db, 'machine', 'instance', 'guid', 'fork'],
            ],
          ),
        ),
      );
      when(() => native.executeQueryNamed(id, OdbcGuardedQuery.describeSql, {'statement': select})).thenAnswer(
        (_) async => Success(odbc.QueryResult(columns: List.filled(10, 'column'), rows: rows, rowCount: rows.length)),
      );
    }

    test('restricted projections bind values and cannot refer to implicit functions or sequences', () {
      const sql = 'SELECT TOP 10 id, nome AS label FROM DBA.orders WHERE id = :id ORDER BY nome DESC';
      final parsed = RestrictedRead.parse(sql, 'sybase', {'id': 1});
      expect(
        parsed.sql,
        'SELECT TOP 10 "id", "nome" AS "label" FROM "DBA"."orders" WHERE "id" = :id ORDER BY "nome" DESC',
      );
      for (final unsafe in [
        'SELECT s.nextval FROM DBA.orders',
        'SELECT * FROM orders',
        'SELECT * FROM DBA.orders WITH UPDLOCK',
        'SELECT * FROM DBA.orders WHERE id = :x',
        'SELECT * FROM DBA.orders, DBA.private',
        'SELECT * FROM DBA.orders; EXEC a',
        'SELECT * FROM DBA.orders ORDER BY x INTO a',
        'SELECT @@identity FROM DBA.orders',
      ]) {
        expect(() => RestrictedRead.parse(unsafe, 'sybase', null), throwsA(isA<domain.ValidationFailure>()));
      }
    });
    for (final dialect in ['sybase', 'mssql']) {
      test('$dialect binds company, branch and half-open dates without arbitrary predicates', () {
        const sql =
            'SELECT id, amount FROM app.sales WHERE company = :company AND branch = :branch '
            'AND sale_date >= :start AND sale_date < :end ORDER BY id';
        const values = {'company': 1, 'branch': 3, 'start': '2026-12-01', 'end': '2027-01-01'};
        final plan = RestrictedRead.parse(sql, dialect, values);
        expect(plan.sql, contains(dialect == 'sybase' ? '"sale_date" >= :start' : '[sale_date] >= :start'));
        expect(plan.sql, isNot(contains('2026-12-01')));
        for (final invalid in [
          sql.replaceFirst(' AND ', ' OR '),
          sql.replaceFirst(':company', ':branch'),
          sql.replaceFirst('branch = :branch', '1 = 1'),
          sql.replaceFirst('id, amount', 'id, nextval()'),
          '$sql; COMMIT',
        ]) {
          expect(() => RestrictedRead.parse(invalid, dialect, values), throwsA(isA<domain.ValidationFailure>()));
        }
        expect(
          () => RestrictedRead.parse(sql, dialect, {...values, 'extra': 1}),
          throwsA(isA<domain.ValidationFailure>()),
        );
      });
      test('$dialect pages only projected keys, binds the continuation without SQL interpolation', () {
        const sql = 'SELECT id AS sale, amount FROM app.sales WHERE company = :company ORDER BY sale DESC';
        const values = {'company': 1};
        const order = [QueryPaginationOrderTerm(expression: 'sale', lookupKey: 'sale', descending: true)];
        const first = QueryPaginationRequest(page: 1, pageSize: 1000, orderBy: order);
        final page = RestrictedRead.parse(sql, dialect, values, pagination: first);
        final asa = dialect == 'sybase';
        expect(page.sql, contains(asa ? 'TOP 1001 START AT 1' : 'OFFSET 0 ROWS FETCH NEXT 1001 ROWS ONLY'));
        const key = "a'c";
        const next = QueryPaginationRequest(
          page: 2,
          pageSize: 1000,
          orderBy: order,
          cursor: 'a',
          queryHash: 'b',
          lastRowValues: [key],
        );
        final continuation = RestrictedRead.parse(sql, dialect, values, pagination: next);
        expect(continuation.sql, contains(asa ? '"id" < :plug_guarded_key' : '[id] < :plug_guarded_key'));
        expect(continuation.sql, isNot(contains(key)));
        expect(continuation.bindings, {'company': 1, 'plug_guarded_key': key});
        for (final invalid in [
          sql.replaceFirst(' AS sale', ''),
          sql.replaceFirst('SELECT', 'SELECT TOP 1'),
          sql.replaceFirst(' DESC', ''),
          sql.replaceFirst('amount', 'amount AS sale'),
        ]) {
          expect(
            () => RestrictedRead.parse(invalid, dialect, values, pagination: first),
            throwsA(isA<domain.ValidationFailure>()),
          );
        }
      });
      for (final outcome in ['ok', 'permissions', 'role', 'drift', 'rollback', 'page', 'unnegotiated']) {
        if (dialect == 'mssql' && outcome == 'role') continue;
        test('restricted reader $dialect $outcome', () async {
          final asa = dialect == 'sybase';
          final reader = config.copyWith(username: 'reader', driverName: asa ? 'SQL Anywhere' : 'SQL Server');
          query = OdbcVerifiedQuery(sessions, requiredDialect: dialect, restrictedUser: 'reader');
          if (asa) {
            anywhere();
            when(() => native.executeQueryNamed(id, OdbcRestrictedReader.roles, const {})).thenAnswer(
              (_) async => Success(
                odbc.QueryResult(
                  columns: List.filled(5, 'r'),
                  rowCount: 1,
                  rows: [
                    [if (outcome == 'role') 'SYS_AUTH_DBA_ROLE' else 'PUBLIC', null, 'NO ADMIN', 1, 1],
                  ],
                ),
              ),
            );
          } else {
            sqlServer([]);
          }
          postgres(rollbackFails: outcome == 'rollback');
          final probe = asa ? OdbcRestrictedReader.anywhere : OdbcRestrictedReader.server;
          const args = {'owner': 'app', 'resource': 'orders'};
          var probes = 0;
          when(() => native.executeQueryNamed(id, probe, args)).thenAnswer((_) async {
            probes++;
            return Success(
              odbc.QueryResult(
                columns: List.filled(3, 'c'),
                rowCount: outcome == 'permissions' ? 0 : 1,
                rows: outcome == 'permissions'
                    ? []
                    : [
                        [
                          'reader',
                          if (asa) 'Off' else 'READ_WRITE',
                          if (probes == 2 && outcome == 'drift') '18' else '17',
                        ],
                      ],
              ),
            );
          });
          final paged = outcome == 'page' || outcome == 'unnegotiated';
          final raw = paged
              ? 'SELECT id FROM app.orders WHERE company = :x AND branch = :y ORDER BY id'
              : 'SELECT TOP 1 1 AS plug_probe FROM app.orders';
          final compiled = paged
              ? (asa
                    ? 'SELECT TOP 2 START AT 1 "id" FROM "app"."orders" WHERE "company" = :x AND "branch" = :y ORDER BY "id" ASC'
                    : 'SELECT [id] FROM [app].[orders] WHERE [company] = :x AND [branch] = :y ORDER BY [id] ASC OFFSET 0 ROWS FETCH NEXT 2 ROWS ONLY')
              : asa
              ? 'SELECT TOP 1 1 AS plug_probe FROM "app"."orders"'
              : 'SELECT TOP 1 1 AS plug_probe FROM [app].[orders]';
          when(() => native.executeQueryNamed(id, compiled, any())).thenAnswer(
            (_) async => paged
                ? const Success(
                    odbc.QueryResult(
                      columns: ['id'],
                      rows: [
                        [7],
                        [8],
                      ],
                      rowCount: 2,
                    ),
                  )
                : const Success(
                    odbc.QueryResult(
                      columns: ['plug_probe'],
                      rows: [
                        [1],
                      ],
                      rowCount: 1,
                    ),
                  ),
          );
          final result = await query.execute(
            QueryRequest(
              id: 'req',
              agentId: 'agent',
              timestamp: DateTime.utc(2026),
              query: raw,
              parameters: paged ? const {'x': 1, 'y': 3} : null,
              guardedPagination: outcome == 'page',
              pagination: paged
                  ? const QueryPaginationRequest(
                      page: 1,
                      pageSize: 1,
                      queryHash: 'hash',
                      orderBy: [QueryPaginationOrderTerm(expression: 'id', lookupKey: 'id')],
                    )
                  : null,
              protection: QueryProtection.readOnly,
            ),
            reader,
            db,
            const Duration(seconds: 3),
          );
          if (outcome == 'unnegotiated') {
            expect(result.isError(), isTrue);
            verifyNever(() => native.executeQueryNamed(id, compiled, any()));
            return;
          }
          if (paged) {
            expect(result.getOrThrow().data, [
              {'id': 7},
            ]);
            expect(QueryPaginationCursor.fromToken(result.getOrThrow().pagination!.nextCursor!).lastRowValues, [7]);
          } else if (outcome == 'ok') {
            expect(result.getOrThrow().data, [
              {'plug_probe': 1},
            ]);
          } else {
            expect(result.isError(), isTrue);
          }
          if (outcome == 'role' || outcome == 'permissions') {
            verifyNever(() => native.executeQueryNamed(id, compiled, any()));
          } else {
            expect(probes, 2);
            verify(() => native.executeQueryNamed(id, compiled, any())).called(1);
          }
          verifyNever(() => native.executeQueryNamed(id, raw, any()));
          verifyNever(() => native.executeQueryNamed(id, sessionReadOnly, any()));
          verify(() => native.rollbackTransaction(id, 41)).called(1);
        });
      }
    }
    test('read only verifies transaction around one query and rolls back', () async {
      postgres();
      final result = await run(QueryProtection.readOnly);
      expect(result.getOrThrow().data, [
        {'id': 7},
      ]);
      verifyInOrder([
        () => native.executeQueryNamed(id, sessionReadOnly, const {}),
        () => native.beginTransaction(id, accessMode: odbc.TransactionAccessMode.readOnly),
        () => native.executeQueryNamed(id, OdbcGuardedQuery.readOnlyProbe, const {}),
        () => native.executeQueryNamed(id, select, const {}),
        () => native.executeQueryNamed(id, OdbcGuardedQuery.readOnlyProbe, const {}),
        () => native.rollbackTransaction(id, 41),
      ]);
      verifyNever(() => native.commitTransaction(any(), any()));
    });
    test('an unconfirmed PostgreSQL session default stops before starting a transaction', () async {
      postgres(sessionMode: 'off');
      expect((await run(QueryProtection.readOnly)).exceptionOrNull(), isA<domain.ValidationFailure>());
      verifyNever(() => native.beginTransaction(id, accessMode: odbc.TransactionAccessMode.readOnly));
      verifyNever(() => native.executeQueryNamed(id, select, any()));
    });
    test('driver ignoring read-only mode is refused before business SQL', () async {
      postgres(mode: 'off');
      final result = await run(QueryProtection.readOnly);
      expect(result.exceptionOrNull(), isA<domain.ValidationFailure>());
      verifyNever(() => native.executeQueryNamed(id, select, any()));
      verify(() => native.rollbackTransaction(id, 41)).called(1);
    });
    test('rollback failure suppresses rows and never retries', () async {
      postgres(rollbackFails: true);
      expect((await run(QueryProtection.readOnly)).exceptionOrNull(), isA<domain.DatabaseFailure>());
      verify(() => native.executeQueryNamed(id, select, any())).called(1);
    });
    test('missing prepared description fails before transaction or business SQL', () async {
      postgres();
      expect((await run(QueryProtection.describe)).exceptionOrNull(), isA<domain.ValidationFailure>());
      verifyNever(() => native.beginTransaction(id, accessMode: odbc.TransactionAccessMode.readOnly));
      verifyNever(() => native.executeQueryNamed(id, select, any()));
      verifyNever(() => native.executeQueryNamed(id, OdbcGuardedQuery.postgresTimeout, any()));
      await Future<void>.delayed(Duration.zero);
      verify(() => native.disconnect(id)).called(1);
    });

    OdbcVerifiedQuery withPrepared(DescribePrepared describe, {bool supported = true}) => OdbcVerifiedQuery(
      sessions,
      preparedDescription: (
        supports: (connection) async {
          expect(connection, id);
          return supported;
        },
        describe: describe,
      ),
    );

    test('PostgreSQL refuses an unsupported driver before preparing, starting a transaction or executing', () async {
      postgres();
      var attempts = 0;
      query = withPrepared((_, _) async {
        attempts++;
        return [];
      }, supported: false);
      expect((await run(QueryProtection.describe)).exceptionOrNull(), isA<domain.ValidationFailure>());
      expect(attempts, 0);
      verifyNever(() => native.beginTransaction(id, accessMode: odbc.TransactionAccessMode.readOnly));
      verifyNever(() => native.executeQueryNamed(id, select, any()));
      verifyNever(() => native.executeQueryNamed(id, OdbcGuardedQuery.postgresTimeout, any()));
    });

    void allowTimeout() {
      postgres();
      when(() => native.executeQueryNamed(id, OdbcGuardedQuery.postgresTimeout, any())).thenAnswer((call) async {
        final args = call.positionalArguments.last as Map;
        expect(int.parse(args['budget'] as String), inInclusiveRange(1, 3000));
        return const Success(
          odbc.QueryResult(
            columns: ['timeout'],
            rows: [
              [1],
            ],
            rowCount: 1,
          ),
        );
      });
    }

    test('driver error during description rolls back without fallback or retry', () async {
      allowTimeout();
      var attempts = 0;
      query = withPrepared((_, _) async {
        attempts++;
        throw const odbc.QueryError(message: 'unavailable', sqlState: '42703');
      });
      expect((await run(QueryProtection.describe)).isError(), isTrue);
      expect(attempts, 1);
      verify(() => native.rollbackTransaction(id, 41)).called(1);
      verifyNever(() => native.executeQueryNamed(id, select, any()));
    });

    test('prepared metadata keeps native SQL types and only known attributes', () async {
      allowTimeout();
      query = withPrepared(
        (_, _) async => const [
          odbc.PreparedColumnMetadata(
            name: 'amount',
            ordinal: 1,
            sqlType: 3,
            nativeType: 'numeric',
            precision: 18,
            scale: 0,
            nullable: false,
          ),
          odbc.PreparedColumnMetadata(name: 'label', ordinal: 2, sqlType: -9, size: 64),
          odbc.PreparedColumnMetadata(name: 'opaque', ordinal: 3, sqlType: 0),
          odbc.PreparedColumnMetadata(name: 'unknown', ordinal: 4),
        ],
      );
      expect((await run(QueryProtection.describe)).getOrThrow().columnMetadata, [
        {
          'name': 'amount',
          'ordinal': 1,
          'odbc_type': 3,
          'type_system': 'odbc',
          'native_type': 'numeric',
          'precision': 18,
          'scale': 0,
          'nullable': false,
        },
        {'name': 'label', 'ordinal': 2, 'odbc_type': -9, 'type_system': 'odbc', 'size': 64},
        {'name': 'opaque', 'ordinal': 3},
        {'name': 'unknown', 'ordinal': 4},
      ]);
      verifyNever(() => native.executeQueryNamed(id, select, any()));
    });

    for (final entry in <String, List<odbc.PreparedColumnMetadata>>{
      'order': const [odbc.PreparedColumnMetadata(name: 'a', ordinal: 2)],
      'name': [odbc.PreparedColumnMetadata(name: 'a' * 257, ordinal: 1)],
      'type': const [odbc.PreparedColumnMetadata(name: 'a', ordinal: 1, sqlType: 32768)],
      'negative size': const [odbc.PreparedColumnMetadata(name: 'a', ordinal: 1, size: -1)],
      'count': List.generate(1025, (i) => odbc.PreparedColumnMetadata(name: 'a', ordinal: i + 1)),
    }.entries) {
      test('rejects out-of-contract prepared column ${entry.key} and rolls back', () async {
        allowTimeout();
        query = withPrepared((_, _) async => entry.value);
        expect((await run(QueryProtection.describe)).exceptionOrNull(), isA<domain.ValidationFailure>());
        verify(() => native.rollbackTransaction(id, 41)).called(1);
        verifyNever(() => native.executeQueryNamed(id, select, any()));
      });
    }

    test('PostgreSQL prepares on the verified session and always rolls back', () async {
      allowTimeout();
      var calls = 0;
      query = withPrepared(
        (connection, sql) async {
          expect(connection, id);
          expect(sql, select);
          calls++;
          return calls == 1
              ? const [
                  odbc.PreparedColumnMetadata(name: 'id', ordinal: 1, sqlType: 4),
                  odbc.PreparedColumnMetadata(name: 'text', ordinal: 2, sqlType: -9),
                ]
              : [];
        },
      );
      final result = (await run(QueryProtection.describe)).getOrThrow();
      expect(result.data, isEmpty);
      expect(result.columnMetadata, [
        {'name': 'id', 'ordinal': 1, 'odbc_type': 4, 'type_system': 'odbc'},
        {'name': 'text', 'ordinal': 2, 'odbc_type': -9, 'type_system': 'odbc'},
      ]);
      expect((await run(QueryProtection.describe)).isError(), isTrue);
      expect(calls, 2);
      verify(() => native.rollbackTransaction(id, 41)).called(2);
      verifyNever(() => native.executeQueryNamed(id, select, any()));
    });

    test('driver mismatch refuses both operations without fallback', () async {
      expect((await run(QueryProtection.describe)).exceptionOrNull(), isA<domain.ValidationFailure>());
      sqlServer([]);
      expect((await run(QueryProtection.readOnly)).exceptionOrNull(), isA<domain.ValidationFailure>());
      verifyNever(() => native.executeQueryNamed(id, select, any()));
      verifyNever(() => native.executeQueryNamed(id, OdbcGuardedQuery.describeSql, any()));
    });
    test('SQL Server binds the statement as data and never executes it', () async {
      sqlServer([
        [1, 'id', 'int', 0, 4, 10, 0, null, 0, 2],
        [2, 'notes', 'nvarchar(max)', 1, -1, 0, 0, null, 0, 2],
      ]);
      final response = (await run(QueryProtection.describe)).getOrThrow();
      expect(response.data, isEmpty);
      expect(response.columnMetadata, [
        {'name': 'id', 'ordinal': 1, 'native_type': 'int', 'nullable': false, 'size': 4, 'precision': 10, 'scale': 0},
        {'name': 'notes', 'ordinal': 2, 'native_type': 'nvarchar(max)', 'precision': 0, 'scale': 0},
      ]);
      verify(() => native.executeQueryNamed(id, OdbcGuardedQuery.describeSql, {'statement': select})).called(1);
      verifyNever(() => native.executeQueryNamed(id, select, any()));
    });
    test('ambiguous, error and partial descriptions never return metadata', () async {
      for (final row in [
        [1, null, 'int', 0, 4, 10, 0, null, 0, 1],
        [1, 'id', 'int', 0, 4, 10, 0, 500, 0, 1],
        [1, 'id', 'int', 0, 4, 10, 0, null, 0, 2],
        [2, 'id', 'int', 0, 4, 10, 0, null, 0, 1],
      ]) {
        sqlServer([row]);
        expect((await run(QueryProtection.describe)).exceptionOrNull(), isA<domain.ValidationFailure>());
        await Future<void>.delayed(Duration.zero);
      }
      verifyNever(() => native.executeQueryNamed(id, select, any()));
    });
    test('unsafe statements and unbound descriptions are refused before connect', () async {
      for (final sql in [
        'UPDATE fixture SET id=7',
        'SELECT * INTO tmp FROM fixture',
        'SELECT nextval(1) FROM fixture',
        'SELECT id FROM fixture FOR SHARE',
        'SELECT id FROM fixture; COMMIT',
        'SELECT id FROM fixture, hidden',
        'SELECT id FROM fixture SELECT id FROM hidden',
        'SELECT id FROM other.dbo.fixture',
        'SELECT id FROM ONLY hidden',
        'SELECT id FROM fixture /* comment */',
        'WITH x AS (DELETE FROM fixture) SELECT * FROM x',
      ]) {
        for (final mode in QueryProtection.values) {
          expect((await run(mode, sql: sql)).exceptionOrNull(), isA<domain.ValidationFailure>(), reason: sql);
        }
      }
      expect(
        (await run(QueryProtection.describe, params: {'id': 4})).exceptionOrNull(),
        isA<domain.ValidationFailure>(),
      );
      verifyNever(() => native.connect(any(), options: any(named: 'options')));
    });
  });

  Future<ExpectedSource> expected() async {
    final proof = await OdbcSourceDiscovery.inspectConnection(native, 'dedicated', fixtureConfig, 'test_db');
    clearInteractions(native);
    return ExpectedSource(dialect: 'postgres', identityHash: proof.identityHash);
  }

  QueryRequest request(ExpectedSource identity) => QueryRequest(
    id: 'read',
    agentId: 'agent',
    query: 'SELECT id FROM fixture',
    timestamp: DateTime.utc(2026),
    sqlHandlingMode: SqlHandlingMode.preserve,
    expectedSource: identity,
  );
  const structure = ExpectedStructure([
    ExpectedResource(SchemaResource(schema: 'public', name: 'fixture', type: 'table'), [
      {'name': 'id', 'nativeType': 'int4', 'nullable': false, 'size': 10, 'scale': 0},
    ]),
  ]);
  const tables = odbc.QueryResult(
    columns: ['TABLE_SCHEM', 'TABLE_NAME', 'TABLE_TYPE'],
    rows: [
      ['public', 'fixture', 'TABLE'],
    ],
    rowCount: 1,
  );
  const columns = odbc.QueryResult(
    columns: ['TABLE_SCHEM', 'TABLE_NAME', 'COLUMN_NAME', 'TYPE_NAME', 'NULLABLE', 'COLUMN_SIZE', 'DECIMAL_DIGITS'],
    rows: [
      ['public', 'fixture', 'id', 'int4', 0, 10, 0],
    ],
    rowCount: 1,
  );
  void catalog() {
    when(
      () => native.executeQueryNamed('dedicated', SourceSchemaSql.query('postgres', 'tables'), any()),
    ).thenAnswer((_) async => const Success(tables));
    when(
      () => native.executeQueryNamed('dedicated', SourceSchemaSql.query('postgres', 'columns'), any()),
    ).thenAnswer((_) async => const Success(columns));
  }

  QueryRequest structural(ExpectedSource identity) => QueryRequest(
    id: 'read',
    agentId: 'agent',
    query: 'SELECT id FROM fixture',
    timestamp: DateTime.utc(2026),
    sqlHandlingMode: SqlHandlingMode.preserve,
    expectedSource: identity,
    expectedStructure: structure,
  );
  test('structural proof before and after SELECT uses the same native connection', () async {
    final identity = await expected();
    catalog();
    final result = await query.execute(structural(identity), fixtureConfig, 'test_db', const Duration(seconds: 3));
    expect(result.isSuccess(), isTrue);
    verify(() => native.executeQueryNamed('dedicated', SourceSchemaSql.query('postgres', 'columns'), any())).called(2);
    verify(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any())).called(1);
    verify(() => native.connect(any(), options: any(named: 'options'))).called(1);
  });
  test('used-column drift before SELECT refuses dispatch without reconnect', () async {
    final identity = await expected();
    catalog();
    when(
      () => native.executeQueryNamed('dedicated', SourceSchemaSql.query('postgres', 'columns'), any()),
    ).thenAnswer((_) async => const Success(odbc.QueryResult(columns: [], rows: [], rowCount: 0)));
    final result = await query.execute(structural(identity), fixtureConfig, 'test_db', const Duration(seconds: 3));
    expect((result.exceptionOrNull()! as domain.Failure).code, 'SOURCE_STRUCTURE_MISMATCH');
    verifyNever(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any()));
    await Future<void>.delayed(Duration.zero);
    verify(() => native.disconnect('dedicated')).called(1);
  });
  test('used-column drift after SELECT discards the materialized rows', () async {
    final identity = await expected();
    catalog();
    var calls = 0;
    when(() => native.executeQueryNamed('dedicated', SourceSchemaSql.query('postgres', 'columns'), any())).thenAnswer(
      (_) async =>
          ++calls == 1 ? const Success(columns) : const Success(odbc.QueryResult(columns: [], rows: [], rowCount: 0)),
    );
    final result = await query.execute(structural(identity), fixtureConfig, 'test_db', const Duration(seconds: 3));
    expect((result.exceptionOrNull()! as domain.Failure).code, 'SOURCE_STRUCTURE_MISMATCH');
    verify(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any())).called(1);
    verify(() => native.connect(any(), options: any(named: 'options'))).called(1);
  });
  test('procedural and bundled schema gates accept exactly the new structural contract', () async {
    final params = <String, dynamic>{
      'sql': 'SELECT id FROM public.fixture WHERE id=:id',
      'params': {'id': 1},
      'client_token': 'fixture-token',
      'database': 'test_db',
      'expectedSource': {'version': 1, 'dialect': 'postgres', 'identityHash': 'a' * 64},
      'expectedStructure': {
        'version': 1,
        'resources': [
          {
            'resource': {'schema': 'public', 'name': 'fixture', 'type': 'table'},
            'columns': [
              {'name': 'id', 'nativeType': 'int4', 'nullable': false, 'size': 10, 'scale': 0},
            ],
          },
        ],
      },
      'options': {'execution_mode': 'preserve', 'max_rows': 100, 'timeout_ms': 30000},
    };
    const gate = RpcRequestSchemaSqlParamsValidator();
    expect(gate.validateSqlExecuteParams(params, 5000).isSuccess(), isTrue);
    final loader = TransportSchemaLoader();
    await loader.loadAll();
    expect(loader.get(TransportSchemaIds.paramsSqlExecute)!.validate(params).isValid, isTrue);
    expect(
      gate.validateSqlExecuteParams({
        ...params,
        'expectedStructure': {'sql': 'SELECT secret'},
      }, 5000).isError(),
      isTrue,
    );
    final unbound = Map<String, dynamic>.from(params)..remove('expectedSource');
    expect(gate.validateSqlExecuteParams(unbound, 5000).isError(), isTrue);
  });
  test('late structural metadata cannot launch the next command after the budget', () async {
    final identity = await expected();
    catalog();
    fakeAsync((async) {
      final pending = Completer<Result<odbc.QueryResult>>();
      when(
        () => native.executeQueryNamed('dedicated', SourceSchemaSql.query('postgres', 'tables'), any()),
      ).thenAnswer((_) => pending.future);
      domain.Failure? failure;
      query.execute(structural(identity), fixtureConfig, 'test_db', const Duration(seconds: 30)).then((result) {
        expect(result.isError(), isTrue);
        failure = result.exceptionOrNull()! as domain.Failure;
      });
      async.flushMicrotasks();
      verify(() => native.executeQueryNamed('dedicated', SourceSchemaSql.query('postgres', 'tables'), any())).called(1);
      // Advance timers without advancing the real stopwatch, reproducing an early timeout.
      async.elapse(const Duration(seconds: 30));
      expect(failure, isA<domain.DatabaseFailure>());
      expect(failure!.cause, isA<TimeoutException>());
      expect(limiter.activeCount, 1);
      verifyNever(() => native.disconnect('dedicated'));
      pending.complete(const Success(tables));
      async.flushMicrotasks();
      verifyNever(() => native.executeQueryNamed('dedicated', SourceSchemaSql.query('postgres', 'columns'), any()));
      verifyNever(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any()));
      verify(() => native.disconnect('dedicated')).called(1);
      expect(limiter.activeCount, 0);
    });
  });
  for (final afterRead in [false, true]) {
    test('constraint drift ${afterRead ? 'after' : 'before'} SELECT refuses result without replay', () async {
      final identity = await expected();
      catalog();
      final enforced = ExpectedStructure([
        ExpectedResource(structure.resources.single.resource, structure.resources.single.columns, {
          'primaryKeys': [
            {
              'name': 'pk_fixture',
              'columns': ['id'],
              'status': 'enabled',
            },
          ],
          'uniqueKeys': <Object?>[],
          'foreignKeys': <Object?>[],
        }),
      ]);
      var checks = 0;
      when(() => native.executeQueryNamed('dedicated', SourceSchemaSql.query('postgres', 'primary'), any())).thenAnswer(
        (_) async => Success(
          odbc.QueryResult(
            columns: ['PK_NAME', 'COLUMN_NAME', 'KEY_SEQ', 'CONSTRAINT_STATUS'],
            rows: [
              ['pk_fixture', 'id', 1, if (afterRead && ++checks == 1) 'enabled' else 'disabled'],
            ],
            rowCount: 1,
          ),
        ),
      );
      final result = await query.execute(
        QueryRequest(
          id: 'constraint',
          agentId: 'agent',
          query: 'SELECT id FROM fixture',
          timestamp: DateTime.utc(2026),
          sqlHandlingMode: SqlHandlingMode.preserve,
          expectedSource: identity,
          expectedStructure: enforced,
        ),
        fixtureConfig,
        'test_db',
        const Duration(seconds: 2),
      );
      expect(result.isError(), isTrue);
      expect((result.exceptionOrNull()! as domain.Failure).code, 'SOURCE_STRUCTURE_MISMATCH');
      if (afterRead) {
        verify(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any())).called(1);
      } else {
        verifyNever(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any()));
      }
    });
  }
  test('metadata nullable fields survive wire sanitization', () {
    final response =
        RpcWireMap.sanitizeRpcResponseWirePayload({
              'jsonrpc': '2.0',
              'id': 'schema',
              'result': {
                'contractVersion': 1,
                'identity': <String, Object?>{},
                'resources': [
                  {
                    'resource': {'schema': null},
                    'columns': [
                      {'nullable': null, 'size': null, 'scale': null},
                    ],
                  },
                ],
                'metadataPage': {'nextOffset': null},
              },
            })
            as Map<String, dynamic>;
    final result = response['result'] as Map<String, dynamic>;
    expect((result['metadataPage'] as Map<String, dynamic>).containsKey('nextOffset'), isTrue);
    final first = (result['resources'] as List<dynamic>).first as Map<String, dynamic>;
    expect((first['resource'] as Map<String, dynamic>).containsKey('schema'), isTrue);
  });
  test('both native checks and read use the same connection without reconnect', () async {
    final identity = await expected();
    final result = (await query.execute(
      request(identity),
      fixtureConfig,
      'test_db',
      const Duration(seconds: 1),
    )).getOrThrow();
    expect(result.data, [
      {'id': 7},
    ]);
    verify(() => native.executeQueryNamed('dedicated', metadataSql, const {})).called(2);
    verify(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any())).called(1);
    final options =
        verify(() => native.connect(any(), options: captureAny(named: 'options'))).captured.single
            as odbc.ConnectionOptions;
    expect(options.autoReconnectOnConnectionLost, isFalse);
    expect(options.replayQueriesAfterReconnect, isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(limiter.activeCount, 0);
  });
  test('verified temporal page returns continuation only after both identity checks', () async {
    final identity = await expected();
    final date = DateTime.utc(2026, 11, 17, 23, 59, 58, 123, 456);
    const sql = 'SELECT id FROM fixture ORDER BY id';
    final plan = SqlValidator.validatePaginationQuery(sql).getOrThrow();
    when(() => native.executeQueryNamed('dedicated', any(that: contains('FROM fixture')), any())).thenAnswer(
      (_) async => Success(
        odbc.QueryResult(
          columns: ['id'],
          rows: [
            [date],
            [date.add(const Duration(days: 1))],
          ],
          rowCount: 2,
        ),
      ),
    );
    final input = QueryRequest(
      id: 'temporal',
      agentId: 'agent',
      query: sql,
      timestamp: DateTime.utc(2026),
      expectedSource: identity,
      pagination: QueryPaginationRequest(page: 1, pageSize: 1, queryHash: plan.queryFingerprint, orderBy: plan.orderBy),
    );
    final result = (await query.execute(input, fixtureConfig, 'test_db', const Duration(seconds: 1))).getOrThrow();
    expect(result.data, [
      {'id': date},
    ]);
    expect(QueryPaginationCursor.fromToken(result.pagination!.nextCursor!).offset, 1);
    verify(() => native.executeQueryNamed('dedicated', metadataSql, const {})).called(2);
    verify(() => native.executeQueryNamed('dedicated', any(that: contains('FROM fixture')), any())).called(1);
  });
  test('response materialization failure keeps final guards and never repeats SELECT', () async {
    final identity = await expected();
    final broken = BrokenResponseResult();
    when(() => broken.additionalResults).thenReturn([]);
    when(() => broken.refCursorResults).thenReturn([]);
    var rowReads = 0;
    when(() => broken.rows).thenAnswer((_) {
      if (++rowReads > 1) throw StateError('synthetic response failure');
      return [
        [7],
      ];
    });
    when(() => broken.rowCount).thenReturn(1);
    when(
      () => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any()),
    ).thenAnswer((_) async => Success(broken));
    final result = await query.execute(request(identity), fixtureConfig, 'test_db', const Duration(seconds: 1));
    final failure = result.exceptionOrNull()! as domain.Failure;
    expect(failure.code, 'QUERY_RESPONSE_UNAVAILABLE', reason: failure.cause.toString());
    expect(failure.context['retryable'], isFalse);
    verify(() => native.executeQueryNamed('dedicated', metadataSql, const {})).called(2);
    verify(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any())).called(1);
    await Future<void>.delayed(Duration.zero);
    expect(limiter.activeCount, 0);
  });
  test('business SQL errors retain SQL classification instead of identity failure', () async {
    final identity = await expected();
    when(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any())).thenAnswer(
      (_) async => const Failure(odbc.QueryError(message: 'Syntax error', sqlState: '42000', nativeCode: 156)),
    );
    final result = await query.execute(request(identity), fixtureConfig, 'test_db', const Duration(seconds: 1));
    final failure = result.exceptionOrNull()! as domain.Failure;
    expect(failure, isA<domain.ValidationFailure>());
    expect(failure.context['odbc_sql_state'], '42000');
    expect(failure.context['reason'], 'sql_validation_failed');
    verify(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any())).called(1);
    verify(() => native.executeQueryNamed('dedicated', metadataSql, const {})).called(1);
  });
  test('change after SELECT discards rows; no second business read', () async {
    final identity = await expected();
    var calls = 0;
    when(() => native.executeQueryNamed('dedicated', metadataSql, const {})).thenAnswer(
      (_) async => Success(
        ++calls == 1
            ? metadata
            : const odbc.QueryResult(
                columns: ['db', 'cluster_id', 'db_id'],
                rows: [
                  ['test_db', 'cluster', '18'],
                ],
                rowCount: 1,
              ),
      ),
    );
    final result = await query.execute(request(identity), fixtureConfig, 'test_db', const Duration(seconds: 1));
    expect(result.isError(), isTrue);
    expect(result.exceptionOrNull().toString(), contains('Executing connection does not match'));
    verify(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any())).called(1);
  });
  test('late metadata cannot dispatch business SQL or release admission while native work is pending', () async {
    final identity = await expected();
    final pending = Completer<Result<odbc.QueryResult>>();
    when(() => native.executeQueryNamed('dedicated', metadataSql, const {})).thenAnswer((_) => pending.future);
    final result = await query.execute(request(identity), fixtureConfig, 'test_db', const Duration(milliseconds: 30));
    expect(result.isError(), isTrue);
    expect(limiter.activeCount, 1);
    verifyNever(() => native.disconnect('dedicated'));
    verifyNever(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any()));
    pending.complete(const Success(metadata));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    verifyNever(() => native.executeQueryNamed('dedicated', 'SELECT id FROM fixture', any()));
    verify(() => native.disconnect('dedicated')).called(1);
    expect(limiter.activeCount, 0);
  });
}
