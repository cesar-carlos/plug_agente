import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plug_agente/application/services/client_token_validation_service.dart';
import 'package:plug_agente/application/services/sql_operation_classifier.dart';
import 'package:plug_agente/application/use_cases/authorize_sql_operation.dart';
import 'package:plug_agente/core/constants/authorization_context_constants.dart';
import 'package:plug_agente/core/utils/client_token_credential.dart';
import 'package:plug_agente/core/utils/prepared_sql.dart';
import 'package:plug_agente/domain/entities/client_token_policy.dart';
import 'package:plug_agente/domain/entities/client_token_rule.dart';
import 'package:plug_agente/domain/errors/failures.dart' show ConfigurationFailure, NetworkFailure;
import 'package:plug_agente/domain/repositories/i_authorization_decision_cache.dart';
import 'package:plug_agente/domain/repositories/i_authorization_policy_resolver.dart';
import 'package:plug_agente/domain/value_objects/client_permission_set.dart';
import 'package:plug_agente/domain/value_objects/database_resource.dart';
import 'package:plug_agente/infrastructure/stores/in_memory_authorization_decision_cache.dart';
import 'package:result_dart/result_dart.dart';

class MockAuthorizationPolicyResolver extends Mock implements ILiveAuthorizationPolicyResolver {}

void main() {
  group('AuthorizeSqlOperation', () {
    late MockAuthorizationPolicyResolver resolver;
    late AuthorizeSqlOperation useCase;
    late InMemoryAuthorizationDecisionCache decisionCache;

    setUp(() {
      resolver = MockAuthorizationPolicyResolver();
      decisionCache = InMemoryAuthorizationDecisionCache();
      useCase = AuthorizeSqlOperation(
        SqlOperationClassifier(),
        ClientTokenValidationService(resolver),
        decisionCache: decisionCache,
      );
    });

    test('transactional operations require exact resources without changing legacy fallback', () async {
      const policy = ClientTokenPolicy(
        clientId: 'client',
        allTables: false,
        allViews: false,
        payload: {'database': 'fixture'},
        rules: [
          ClientTokenRule(
            resource: DatabaseResource(resourceType: DatabaseResourceType.table, name: 'trusted.orders'),
            permissions: ClientPermissionSet(canRead: true, canUpdate: true, canDelete: true),
            effect: ClientTokenRuleEffect.allow,
          ),
        ],
      );
      when(() => resolver.resolvePolicy(any())).thenAnswer((_) async => const Success(policy));
      const wrong = 'UPDATE other.orders SET amount=:amount WHERE id=:id';
      expect((await useCase.call(token: 'token', sql: wrong, requestDatabase: 'fixture')).isSuccess(), isTrue);
      clearInteractions(resolver);
      expect(
        (await useCase.call(
          token: 'token',
          sql: wrong,
          requestDatabase: 'fixture',
          method: 'sql.operation.execute',
        )).isError(),
        isTrue,
      );
      verify(() => resolver.resolvePolicy('token')).called(1);
      clearInteractions(resolver);
      expect((await useCase.call(token: 'token', sql: wrong, requestDatabase: 'fixture')).isSuccess(), isTrue);
      verifyNever(() => resolver.resolvePolicy(any()));
      expect(
        (await useCase.call(
          token: 'token',
          sql: 'UPDATE orders SET amount=:amount WHERE id=:id',
          requestDatabase: 'fixture',
          method: 'sql.operation.execute',
        )).isError(),
        isTrue,
      );
      expect(
        (await useCase.call(
          token: 'token',
          sql: 'UPDATE "trusted"."orders" SET amount=:amount WHERE id=:id',
          requestDatabase: 'fixture',
          method: 'sql.operation.execute',
        )).isSuccess(),
        isTrue,
      );
    });
    test('guarded reads require agent binding and exact resources without seeding legacy decisions', () async {
      const policy = ClientTokenPolicy(
        clientId: 'client',
        agentId: 'agent',
        allTables: false,
        allViews: false,
        payload: {'database': 'fixture'},
        rules: [
          ClientTokenRule(
            resource: DatabaseResource(resourceType: DatabaseResourceType.table, name: 'trusted.orders'),
            permissions: ClientPermissionSet(canRead: true, canUpdate: false, canDelete: false),
            effect: ClientTokenRuleEffect.allow,
          ),
        ],
      );
      when(() => resolver.resolvePolicy(any())).thenAnswer((_) async => const Success(policy));
      when(() => resolver.resolveLivePolicy(any())).thenAnswer((_) async => const Success(policy));
      Future<Result<void>> check(String agent, String table) => useCase.call(
        token: 'token',
        sql: 'SELECT id FROM $table',
        requestDatabase: 'fixture',
        method: 'sql.execute.verified',
        expectedAgentId: agent,
      );
      expect((await check('agent', 'trusted.orders')).isSuccess(), isTrue);
      expect((await check('other', 'trusted.orders')).isError(), isTrue);
      expect((await check('agent', 'other.orders')).isError(), isTrue);
      clearInteractions(resolver);
      expect(
        (await useCase.call(
          token: 'token',
          sql: 'SELECT id FROM trusted.orders',
          requestDatabase: 'fixture',
        )).isSuccess(),
        isTrue,
      );
      verify(() => resolver.resolvePolicy('token')).called(1);
    });
    test('verified queries never reuse legacy allow decisions or a policy without mandatory database', () async {
      when(() => resolver.resolvePolicy(any())).thenAnswer((_) async => Success(_buildFullAccessPolicy()));
      expect(
        (await useCase.call(token: 'token', sql: 'SELECT id FROM orders', requestDatabase: 'fixture')).isSuccess(),
        isTrue,
      );
      clearInteractions(resolver);
      final verified = await useCase.call(
        token: 'token',
        sql: 'SELECT id FROM orders',
        requestDatabase: 'fixture',
        method: 'sql.execute.verified',
      );
      expect(verified.isError(), isTrue);
      verify(() => resolver.resolvePolicy('token')).called(1);
    });
    test(
      'should authorize documented JOIN when global read is enabled',
      () async {
        when(
          () => resolver.resolvePolicy(any()),
        ).thenAnswer((_) async => Success(_buildFullAccessPolicy()));

        final result = await useCase.call(
          token: 'bearer-token',
          sql: '''
/* CONTA RECEBER */
SELECT cr.CodEmpresa
FROM ContaReceber cr
INNER JOIN Cliente c ON c.CodCliente = cr.CodCliente
''',
        );

        expect(result.isSuccess(), isTrue);
      },
    );

    test(
      'should authorize identically when PreparedSql is supplied',
      () async {
        when(
          () => resolver.resolvePolicy(any()),
        ).thenAnswer((_) async => Success(_buildFullAccessPolicy()));

        const sql = '''
/* CONTA RECEBER */
SELECT cr.CodEmpresa
FROM ContaReceber cr
INNER JOIN Cliente c ON c.CodCliente = cr.CodCliente
''';
        final prepared = PreparedSql.parse(sql);

        final withoutPrepared = await useCase.call(
          token: 'bearer-token',
          sql: sql,
        );
        final withPrepared = await useCase.call(
          token: 'bearer-token',
          sql: sql,
          preparedSql: prepared,
        );

        expect(withoutPrepared.isSuccess(), isTrue);
        expect(withPrepared.isSuccess(), isTrue);
      },
    );

    test(
      'should authorize when global scope is on even if a deny rule matches',
      () async {
        when(
          () => resolver.resolvePolicy(any()),
        ).thenAnswer(
          (_) async => const Success(
            ClientTokenPolicy(
              clientId: 'client-acme',
              allTables: true,
              allViews: true,
              globalPermissions: ClientPermissionSet.fullAccess,
              rules: [
                ClientTokenRule(
                  resource: DatabaseResource(
                    resourceType: DatabaseResourceType.unknown,
                    name: 'dbo.users',
                  ),
                  permissions: ClientPermissionSet(
                    canRead: true,
                    canUpdate: true,
                    canDelete: true,
                  ),
                  effect: ClientTokenRuleEffect.deny,
                ),
              ],
            ),
          ),
        );

        final result = await useCase.call(
          token: 'bearer-token',
          sql: 'SELECT * FROM dbo.users',
        );

        expect(result.isSuccess(), isTrue);
      },
    );

    test(
      'should authorize CTE query using underlying table permission',
      () async {
        when(
          () => resolver.resolvePolicy(any()),
        ).thenAnswer((_) async => Success(_buildAllowedPolicy()));

        final result = await useCase.call(
          token: 'bearer-token',
          sql: 'WITH cte AS (SELECT * FROM dbo.users) SELECT * FROM cte',
        );

        expect(result.isSuccess(), isTrue);
      },
    );

    test('should deny operation when permission does not exist', () async {
      when(
        () => resolver.resolvePolicy(any()),
      ).thenAnswer((_) async => Success(_buildReadOnlyPolicy()));

      final result = await useCase.call(
        token: 'bearer-token',
        sql: 'DELETE FROM dbo.users WHERE id = 1',
      );

      expect(result.isError(), isTrue);
      result.fold(
        (_) => fail('Expected failure'),
        (failure) {
          final authFailure = failure as ConfigurationFailure;
          expect(authFailure.context['reason'], equals(AuthorizationContextConstants.missingPermissionReason));
          expect(
            authFailure.context['denied_resources'],
            equals(<String>['dbo.users']),
          );
          expect(authFailure.context['resource'], equals('dbo.users'));
          final um = authFailure.context['user_message'] as String?;
          expect(um, isNotNull);
          expect(um, contains('dbo.users'));
          expect(um, contains('excluir'));
        },
      );
    });

    test(
      'should list all denied resources when multiple tables lack permission',
      () async {
        when(
          () => resolver.resolvePolicy(any()),
        ).thenAnswer((_) async => Success(_buildNoAccessPolicy()));

        final result = await useCase.call(
          token: 'bearer-token',
          sql: 'SELECT * FROM dbo.users u JOIN dbo.orders o ON u.id = o.user_id',
        );

        expect(result.isError(), isTrue);
        result.fold(
          (_) => fail('Expected failure'),
          (failure) {
            final f = failure as ConfigurationFailure;
            final denied = f.context['denied_resources'] as List<dynamic>?;
            expect(denied, isNotNull);
            expect(denied!.map((e) => e as String).toList(), hasLength(2));
            final names = denied.map((e) => e as String).toList()..sort();
            expect(names, equals(['dbo.orders', 'dbo.users']));
          },
        );
      },
    );

    test(
      'should list only resources denied in a join when one table is allowed',
      () async {
        when(
          () => resolver.resolvePolicy(any()),
        ).thenAnswer((_) async => Success(_buildAllowedPolicy()));

        final result = await useCase.call(
          token: 'bearer-token',
          sql: 'SELECT * FROM dbo.users u JOIN dbo.orders o ON u.id = o.user_id',
        );

        expect(result.isError(), isTrue);
        result.fold(
          (_) => fail('Expected failure'),
          (failure) {
            final f = failure as ConfigurationFailure;
            expect(
              f.context['denied_resources'],
              equals(<String>['dbo.orders']),
            );
            expect(f.context['resource'], equals('dbo.orders'));
          },
        );
      },
    );

    test(
      'should deny the same resources when PreparedSql is supplied',
      () async {
        when(
          () => resolver.resolvePolicy(any()),
        ).thenAnswer((_) async => Success(_buildAllowedPolicy()));

        const sql = 'SELECT * FROM dbo.users u JOIN dbo.orders o ON u.id = o.user_id';
        final withoutPrepared = await useCase.call(
          token: 'bearer-token-a',
          sql: sql,
        );
        final withPrepared = await useCase.call(
          token: 'bearer-token-b',
          sql: sql,
          preparedSql: PreparedSql.parse(sql),
        );

        expect(withoutPrepared.isError(), isTrue);
        expect(withPrepared.isError(), isTrue);
        withoutPrepared.fold(
          (_) => fail('Expected failure'),
          (failure) {
            final f = failure as ConfigurationFailure;
            expect(f.context['denied_resources'], equals(<String>['dbo.orders']));
          },
        );
        withPrepared.fold(
          (_) => fail('Expected failure'),
          (failure) {
            final f = failure as ConfigurationFailure;
            expect(f.context['denied_resources'], equals(<String>['dbo.orders']));
          },
        );
      },
    );

    test('should reuse cached decision and avoid resolver call', () async {
      when(
        () => resolver.resolvePolicy(any()),
      ).thenAnswer((_) async => Success(_buildAllowedPolicy()));

      final first = await useCase.call(
        token: 'bearer-token',
        sql: 'SELECT * FROM dbo.users',
      );
      final second = await useCase.call(
        token: 'bearer-token',
        sql: 'SELECT * FROM dbo.users',
      );

      expect(first.isSuccess(), isTrue);
      expect(second.isSuccess(), isTrue);
      verify(() => resolver.resolvePolicy(any())).called(1);
    });

    test(
      'should hit full decision cache when only some resource keys were stored',
      () async {
        when(
          () => resolver.resolvePolicy(any()),
        ).thenAnswer((_) async => Success(_buildAllowedPolicy()));

        await useCase.call(
          token: 'tok',
          sql: 'SELECT * FROM dbo.users u JOIN dbo.orders o ON u.id = o.user_id',
        );
        await useCase.call(
          token: 'tok',
          sql: 'SELECT * FROM dbo.users u JOIN dbo.orders o ON u.id = o.user_id',
        );

        verify(() => resolver.resolvePolicy(any())).called(1);
      },
    );

    test(
      'should not overwrite cached allow entries when validate fails for pending only',
      () async {
        when(() => resolver.resolvePolicy(any())).thenAnswer(
          (_) async => Failure(
            ConfigurationFailure.withContext(
              message: 'Token not found',
              context: const {
                'authorization': true,
                'reason': AuthorizationContextConstants.tokenNotFoundReason,
              },
            ),
          ),
        );

        const token = 'opaque-token';
        final tokenHash = hashClientCredentialToken(token);
        final usersKey = '$tokenHash|read|dbo.users';
        decisionCache.put(
          usersKey,
          AuthorizationDecisionCacheEntry(
            allowed: true,
            expiresAt: DateTime.now().add(const Duration(minutes: 1)),
          ),
        );

        final result = await useCase.call(
          token: token,
          sql: 'SELECT * FROM dbo.users u INNER JOIN dbo.orders o ON u.id = o.user_id',
        );

        expect(result.isError(), isTrue);
        final usersStill = decisionCache.get(usersKey);
        expect(usersStill, isNotNull);
        expect(usersStill!.allowed, isTrue);

        final ordersKey = '$tokenHash|read|dbo.orders';
        final ordersEntry = decisionCache.get(ordersKey);
        expect(ordersEntry, isNotNull);
        expect(ordersEntry!.allowed, isFalse);
      },
    );

    test('should authorize DDL when matching rule grants ddl permission', () async {
      when(
        () => resolver.resolvePolicy(any()),
      ).thenAnswer((_) async => Success(_buildDdlPolicy()));

      final result = await useCase.call(
        token: 'bearer-token',
        sql: 'DROP TABLE dbo.users',
      );

      expect(result.isSuccess(), isTrue);
    });

    test('should deny when payload database exists and request database is missing', () async {
      when(
        () => resolver.resolvePolicy(any()),
      ).thenAnswer((_) async => Success(_buildDatabaseScopedPolicy()));

      final result = await useCase.call(
        token: 'bearer-token',
        sql: 'SELECT * FROM dbo.users',
      );

      expect(result.isError(), isTrue);
      result.fold(
        (_) => fail('Expected failure'),
        (failure) {
          final authFailure = failure as ConfigurationFailure;
          expect(authFailure.context['reason'], equals(AuthorizationContextConstants.databaseRequiredReason));
          expect(authFailure.context['expected_database'], equals('erp_main'));
        },
      );
    });

    test('should deny when request database does not match payload.database', () async {
      when(
        () => resolver.resolvePolicy(any()),
      ).thenAnswer((_) async => Success(_buildDatabaseScopedPolicy()));

      final result = await useCase.call(
        token: 'bearer-token',
        sql: 'SELECT * FROM dbo.users',
        requestDatabase: 'erp_secondary',
      );

      expect(result.isError(), isTrue);
      result.fold(
        (_) => fail('Expected failure'),
        (failure) {
          final authFailure = failure as ConfigurationFailure;
          expect(authFailure.context['reason'], equals(AuthorizationContextConstants.databaseMismatchReason));
          expect(authFailure.context['expected_database'], equals('erp_main'));
          expect(
            authFailure.context['request_database'],
            equals('erp_secondary'),
          );
        },
      );
    });

    test('should not cache denial when token resolver returns NetworkFailure', () async {
      when(() => resolver.resolvePolicy(any())).thenAnswer(
        (_) async => Failure(NetworkFailure.withContext(message: 'Hub unreachable')),
      );

      final first = await useCase.call(
        token: 'bearer-token',
        sql: 'SELECT * FROM dbo.users',
      );
      final second = await useCase.call(
        token: 'bearer-token',
        sql: 'SELECT * FROM dbo.users',
      );

      expect(first.isError(), isTrue);
      expect(second.isError(), isTrue);
      verify(() => resolver.resolvePolicy(any())).called(2);

      final tokenHash = hashClientCredentialToken('bearer-token');
      expect(decisionCache.get('$tokenHash|read|dbo.users'), isNull);
    });

    test('should normalize request database before matching payload.database', () async {
      when(
        () => resolver.resolvePolicy(any()),
      ).thenAnswer((_) async => Success(_buildDatabaseScopedPolicy()));

      final first = await useCase.call(
        token: 'bearer-token',
        sql: 'SELECT * FROM dbo.users',
        requestDatabase: ' ERP_MAIN ',
      );
      final second = await useCase.call(
        token: 'bearer-token',
        sql: 'SELECT * FROM dbo.users',
        requestDatabase: 'erp_main',
      );

      expect(first.isSuccess(), isTrue);
      expect(second.isSuccess(), isTrue);
      verify(() => resolver.resolvePolicy(any())).called(1);
    });

    test('should authorize nested CTE lookup when global read is enabled', () async {
      when(
        () => resolver.resolvePolicy(any()),
      ).thenAnswer((_) async => Success(_buildFullAccessPolicy()));

      final result = await useCase.call(
        token: 'bearer-token',
        sql: _municipioLookupSql,
      );

      expect(result.isSuccess(), isTrue);
    });

    test(
      'should deny nested CTE lookup when the token only allows another table',
      () async {
        when(
          () => resolver.resolvePolicy(any()),
        ).thenAnswer((_) async => Success(_buildAllowedPolicy()));

        final result = await useCase.call(
          token: 'bearer-token',
          sql: _municipioLookupSql,
        );

        expect(result.isError(), isTrue);
        result.fold(
          (_) => fail('Expected failure'),
          (failure) {
            final authFailure = failure as ConfigurationFailure;
            expect(
              authFailure.context['reason'],
              equals(AuthorizationContextConstants.missingPermissionReason),
            );
            expect(authFailure.context['denied_resources'], equals(<String>['municipio']));
          },
        );
      },
    );

    group('calculated SELECT', () {
      Future<Result<void>> run(String sql, {String? db = 'fixture', String method = 'sql.execute'}) => useCase.call(
        token: 'fixture-token',
        sql: sql,
        preparedSql: PreparedSql.parse(sql),
        method: method,
        requestDatabase: db,
      );

      String? reason(Result<void> result) =>
          (result.exceptionOrNull()! as ConfigurationFailure).context['reason'] as String?;

      test('allows literal calculations only with an active global reader, without caching', () async {
        var policy = _buildFullAccessPolicy();
        when(() => resolver.resolvePolicy(any())).thenAnswer((_) async => Success(policy));
        expect((await run('SELECT 1')).isSuccess(), isTrue);
        policy = const ClientTokenPolicy(
          clientId: 'reader',
          allTables: true,
          allViews: true,
          rules: [],
          globalPermissions: ClientPermissionSet(canRead: true, canUpdate: false, canDelete: false),
          payload: {'database': 'fixture'},
        );
        expect((await run('SELECT 1')).isSuccess(), isTrue);
        expect(reason(await run('SELECT 1', db: null)), AuthorizationContextConstants.databaseRequiredReason);
        expect(reason(await run('SELECT 1', db: 'other')), AuthorizationContextConstants.databaseMismatchReason);
        policy = const ClientTokenPolicy(
          clientId: 'revoked',
          allPermissions: true,
          allTables: true,
          allViews: true,
          rules: [],
          isRevoked: true,
        );
        expect(reason(await run('SELECT 1')), AuthorizationContextConstants.tokenRevokedReason);
        policy = ClientTokenPolicy(
          clientId: 'expired',
          allPermissions: true,
          allTables: true,
          allViews: true,
          rules: [],
          credentialExpiresAt: DateTime.utc(2000),
        );
        expect(reason(await run('SELECT 1')), AuthorizationContextConstants.tokenExpiredReason);
        verify(() => resolver.resolvePolicy('fixture-token')).called(6);
      });

      test('denies limited and write-only policies', () async {
        for (final policy in const [
          ClientTokenPolicy(clientId: 'limited', allTables: false, allViews: false, rules: []),
          ClientTokenPolicy(clientId: 'tables', allTables: true, allViews: false, rules: []),
          ClientTokenPolicy(clientId: 'views', allTables: false, allViews: true, rules: []),
          ClientTokenPolicy(
            clientId: 'write',
            allTables: true,
            allViews: true,
            rules: [],
            globalPermissions: ClientPermissionSet(canRead: false, canUpdate: true, canDelete: false),
          ),
        ]) {
          when(() => resolver.resolvePolicy(any())).thenAnswer((_) async => Success(policy));
          expect(reason(await run('SELECT 1')), AuthorizationContextConstants.missingPermissionReason);
        }
      });

      test('never treats an unknown resource, a write or a stripped comment as a calculation', () async {
        for (final sql in [
          'SELECT 1 INTO new_table',
          'SELECT 1 /* not part of the grammar */',
          'SELECT 1; SELECT 2',
          'SELECT current_user',
          'SELECT CASE WHEN 1 = 1 THEN 0 ELSE side_effect() END',
          'SELECT t.n FROM (SELECT 1 AS n UNION ALL SELECT side_effect()) t',
        ]) {
          expect(reason(await run(sql)), AuthorizationContextConstants.unsupportedSqlReason, reason: sql);
        }
        verifyNever(() => resolver.resolvePolicy(any()));
      });

      test('propagates an unavailable token resolver and does not cache the failure', () async {
        when(
          () => resolver.resolvePolicy(any()),
        ).thenAnswer((_) async => Failure(NetworkFailure.withContext(message: 'offline')));
        expect((await run('SELECT 1')).exceptionOrNull(), isA<NetworkFailure>());
        when(() => resolver.resolvePolicy(any())).thenAnswer((_) async => Success(_buildFullAccessPolicy()));
        expect((await run('SELECT 1')).isSuccess(), isTrue);
        verify(() => resolver.resolvePolicy('fixture-token')).called(2);
      });

      test('does not extend other methods, split statements or mismatched prepared text', () async {
        for (final method in [
          'sql.execute.verified',
          'sql.operation.execute',
          'sql.executeBatch',
          'sql.describeQuery',
        ]) {
          expect(reason(await run('SELECT 1', method: method)), AuthorizationContextConstants.unsupportedSqlReason);
        }
        for (final prepared in [null, PreparedSql.parse('SELECT 1')]) {
          final result = await useCase.call(
            token: 'token',
            method: 'sql.execute',
            sql: prepared == null ? 'SELECT 1' : 'SELECT current_user',
            preparedSql: prepared,
          );
          expect(reason(result), AuthorizationContextConstants.unsupportedSqlReason);
        }
        verifyNever(() => resolver.resolvePolicy(any()));
      });
    });

    test('should deny unclassifiable SQL with unsupported_sql instead of invalid_policy', () async {
      final result = await useCase.call(
        token: 'bearer-token',
        sql: 'SELECT * FROM users; DELETE FROM users WHERE id = 1',
      );

      expect(result.isError(), isTrue);
      verifyNever(() => resolver.resolvePolicy(any()));
      result.fold(
        (_) => fail('Expected failure'),
        (failure) {
          final authFailure = failure as ConfigurationFailure;
          expect(
            authFailure.context['reason'],
            equals(AuthorizationContextConstants.unsupportedSqlReason),
          );
          expect(
            authFailure.context['reason'],
            isNot(equals(AuthorizationContextConstants.invalidPolicyReason)),
          );
          expect(
            authFailure.context['classification_reason'],
            equals(SqlClassificationReasons.multipleStatements),
          );
          expect(authFailure.context['user_message'], isNotEmpty);
        },
      );
    });

    test('should deny SQL above the derived-table nesting limit with unsupported_sql', () async {
      final result = await useCase.call(
        token: 'bearer-token',
        sql: _wrapDerivedTables(
          depth: SqlOperationClassifier.maxDerivedTableDepth + 1,
          inner: 'SELECT * FROM Municipio',
        ),
      );

      expect(result.isError(), isTrue);
      verifyNever(() => resolver.resolvePolicy(any()));
      result.fold(
        (_) => fail('Expected failure'),
        (failure) {
          final authFailure = failure as ConfigurationFailure;
          expect(
            authFailure.context['reason'],
            equals(AuthorizationContextConstants.unsupportedSqlReason),
          );
          expect(
            authFailure.context['classification_reason'],
            equals(SqlClassificationReasons.nestingLimit),
          );
        },
      );
    });

    for (final global in [false, true]) {
      for (final insert in [true, false]) {
        test('separate insert=$insert and update on global=$global survives cached decisions', () async {
          final grants = {'read': true, 'insert': insert, 'update': !insert};
          final policy = ClientTokenPolicy.fromJson({
            'client_id': 'test',
            'all_tables': global,
            if (global)
              'global_permissions': grants
            else
              'rules': [
                {'resource': 'dbo.sales', 'resource_type': 'table', ...grants},
              ],
          });
          when(() => resolver.resolvePolicy(any())).thenAnswer((_) async => Success(policy));
          Future<bool> allowed(String sql) async => (await useCase.call(token: 'restricted', sql: sql)).isSuccess();
          for (var repeat = 0; repeat < 2; repeat++) {
            expect(await allowed('INSERT INTO dbo.sales (id) VALUES (7)'), insert);
            expect(await allowed('UPDATE dbo.sales SET n = 4 WHERE id = 7'), !insert);
            expect(await allowed('DELETE FROM dbo.sales WHERE id = 7'), isFalse);
            expect(await allowed('INSERT INTO dbo.sales (id) ON EXISTING UPDATE VALUES (7)'), isFalse);
            expect(
              await allowed('INSERT INTO dbo.sales (id) VALUES (7) ON CONFLICT (id) DO UPDATE SET n = 1'),
              isFalse,
            );
            expect(
              await allowed(
                'MERGE INTO dbo.sales t USING dbo.sales s ON t.id=s.id WHEN NOT MATCHED THEN INSERT (id) VALUES (s.id)',
              ),
              isFalse,
            );
          }
        });
      }
    }
    test('should authorize INSERT SELECT when global scope grants update and read', () async {
      when(
        () => resolver.resolvePolicy(any()),
      ).thenAnswer((_) async => Success(_buildFullAccessPolicy()));

      final result = await useCase.call(
        token: 'bearer-token',
        sql: 'INSERT INTO dbo.target (id) SELECT id FROM dbo.source',
      );

      expect(result.isSuccess(), isTrue);
    });

    test(
      'should deny INSERT SELECT source when the token only allows update on the target',
      () async {
        when(
          () => resolver.resolvePolicy(any()),
        ).thenAnswer((_) async => Success(_buildUpdateOnlyTargetPolicy()));

        final result = await useCase.call(
          token: 'bearer-token',
          sql: 'INSERT INTO dbo.target (id) SELECT id FROM dbo.source',
        );

        expect(result.isError(), isTrue);
        result.fold(
          (_) => fail('Expected failure'),
          (failure) {
            final authFailure = failure as ConfigurationFailure;
            expect(
              authFailure.context['reason'],
              equals(AuthorizationContextConstants.missingPermissionReason),
            );
            expect(authFailure.context['denied_resources'], equals(<String>['dbo.source']));
            expect(authFailure.context['operation'], equals('read'));
            final userMessage = authFailure.context['user_message'] as String;
            expect(userMessage, contains('consultar'));
            expect(userMessage, contains('dbo.source'));
            expect(userMessage, isNot(contains('alterar')));
          },
        );
      },
    );
  });
}

ClientTokenPolicy _buildFullAccessPolicy() {
  return const ClientTokenPolicy(
    clientId: 'client-acme',
    allTables: true,
    allViews: true,
    globalPermissions: ClientPermissionSet.fullAccess,
    rules: <ClientTokenRule>[],
  );
}

ClientTokenPolicy _buildUpdateOnlyTargetPolicy() {
  return const ClientTokenPolicy(
    clientId: 'client-acme',
    allTables: false,
    allViews: false,
    allPermissions: false,
    rules: <ClientTokenRule>[
      ClientTokenRule(
        resource: DatabaseResource(
          resourceType: DatabaseResourceType.unknown,
          name: 'dbo.target',
        ),
        permissions: ClientPermissionSet(
          canRead: false,
          canUpdate: true,
          canDelete: false,
        ),
        effect: ClientTokenRuleEffect.allow,
      ),
    ],
  );
}

ClientTokenPolicy _buildAllowedPolicy() {
  return const ClientTokenPolicy(
    clientId: 'client-acme',
    allTables: false,
    allViews: false,
    allPermissions: false,
    rules: <ClientTokenRule>[
      ClientTokenRule(
        resource: DatabaseResource(
          resourceType: DatabaseResourceType.unknown,
          name: 'dbo.users',
        ),
        permissions: ClientPermissionSet(
          canRead: true,
          canUpdate: true,
          canDelete: true,
        ),
        effect: ClientTokenRuleEffect.allow,
      ),
    ],
  );
}

ClientTokenPolicy _buildReadOnlyPolicy() {
  return const ClientTokenPolicy(
    clientId: 'client-acme',
    allTables: false,
    allViews: false,
    allPermissions: false,
    rules: <ClientTokenRule>[
      ClientTokenRule(
        resource: DatabaseResource(
          resourceType: DatabaseResourceType.unknown,
          name: 'dbo.users',
        ),
        permissions: ClientPermissionSet(
          canRead: true,
          canUpdate: false,
          canDelete: false,
        ),
        effect: ClientTokenRuleEffect.allow,
      ),
    ],
  );
}

ClientTokenPolicy _buildNoAccessPolicy() {
  return const ClientTokenPolicy(
    clientId: 'client-acme',
    allTables: false,
    allViews: false,
    allPermissions: false,
    rules: <ClientTokenRule>[],
  );
}

ClientTokenPolicy _buildDdlPolicy() {
  return const ClientTokenPolicy(
    clientId: 'client-acme',
    allTables: false,
    allViews: false,
    allPermissions: false,
    rules: <ClientTokenRule>[
      ClientTokenRule(
        resource: DatabaseResource(
          resourceType: DatabaseResourceType.table,
          name: 'dbo.users',
        ),
        permissions: ClientPermissionSet(
          canRead: false,
          canUpdate: false,
          canDelete: false,
          canDdl: true,
        ),
        effect: ClientTokenRuleEffect.allow,
      ),
    ],
  );
}

ClientTokenPolicy _buildDatabaseScopedPolicy() {
  return const ClientTokenPolicy(
    clientId: 'client-acme',
    allTables: false,
    allViews: false,
    allPermissions: false,
    payload: <String, dynamic>{'database': 'ERP_MAIN'},
    rules: <ClientTokenRule>[
      ClientTokenRule(
        resource: DatabaseResource(
          resourceType: DatabaseResourceType.unknown,
          name: 'dbo.users',
        ),
        permissions: ClientPermissionSet(
          canRead: true,
          canUpdate: false,
          canDelete: false,
        ),
        effect: ClientTokenRuleEffect.allow,
      ),
    ],
  );
}

String _wrapDerivedTables({required int depth, required String inner}) {
  var sql = inner;
  for (var i = 0; i < depth; i++) {
    sql = 'SELECT * FROM ($sql) q$i';
  }
  return sql;
}

const _municipioLookupSql = '''
WITH Parametros AS (
  SELECT CAST(:limit AS INTEGER) AS MaxRows,
         CAST(:searchPattern AS VARCHAR(255)) AS SearchPattern
),
Base AS (
  SELECT DISTINCT NomeMunicipio FROM (
    SELECT UPPER(REPLACE(LTRIM(RTRIM(COALESCE(NomeOriginal, ''))), CHAR(39), '')) AS NomeMunicipio
    FROM (
      SELECT b.Nome AS NomeOriginal
      FROM Municipio b
      WHERE b.Nome IS NOT NULL AND LTRIM(RTRIM(b.Nome)) <> ''
    ) Origem
  ) N
),
Filtered AS (
  SELECT b.NomeMunicipio
  FROM Base b
  CROSS JOIN Parametros p
  WHERE LEN(b.NomeMunicipio) > 3
    AND (p.SearchPattern IS NULL OR b.NomeMunicipio LIKE p.SearchPattern)
),
Numbered AS (
  SELECT f.NomeMunicipio, ROW_NUMBER() OVER (ORDER BY f.NomeMunicipio) AS Rn
  FROM Filtered f
)
SELECT n.NomeMunicipio
FROM Numbered n
CROSS JOIN Parametros p
WHERE n.Rn <= p.MaxRows
ORDER BY n.Rn
''';
