import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/application/rpc/guarded_query_handler.dart';
import 'package:plug_agente/application/services/protocol_negotiator.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/settings/app_settings_store.dart';
import 'package:plug_agente/domain/protocol/protocol_capabilities.dart';
import 'package:plug_agente/domain/protocol/sql_query_guard.dart';
import 'package:plug_agente/infrastructure/external_services/transport/transport_local_capabilities_builder.dart';
import 'package:plug_agente/infrastructure/validation/rpc_method_schema_catalog.dart';
import 'package:plug_agente/infrastructure/validation/rpc_request_schema_validator.dart';
import 'package:plug_agente/infrastructure/validation/schema_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final loader = TransportSchemaLoader();
  setUpAll(loader.loadAll);
  const common = {'database': 'fixture', 'client_token': 'test', 'sql': 'SELECT id FROM fixture'};
  const describe = <String, dynamic>{...common, 'contractVersion': 1};
  const read = <String, dynamic>{
    ...common,
    'options': {'read_only': true},
  };
  const validator = RpcRequestSchemaValidator();
  const catalog = RpcMethodSchemaCatalog();
  test('protected continuation expires and is scoped to the dispatcher and the exact request', () {
    var clock = DateTime.utc(2026);
    final pages = GuardedCursors(now: () => clock);
    final cursor = pages.seal('position', 'agent', read);
    expect(pages.open(cursor, 'agent', read), 'position');
    expect(pages.open(cursor.replaceFirst('position', 'posiTion'), 'agent', read), isNull);
    expect(pages.open(cursor, 'other', read), isNull);
    expect(
      pages.open(cursor, 'agent', {
        ...read,
        'expectedSource': {'version': 1},
      }),
      isNull,
    );
    expect(GuardedCursors(now: () => clock).open(cursor, 'agent', read), isNull);
    clock = clock.add(const Duration(minutes: 10));
    expect(pages.open(cursor, 'agent', read), isNull);
  });
  test('opt-ins and v1 negotiation are independent and exact', () {
    for (final (key, flag) in [
      ('sqlReadOnly', 'feature_enable_sql_read_only'),
      ('sqlGuardedPagination', 'feature_enable_sql_read_only'),
      ('sqlDescribeQuery', 'feature_enable_sql_describe_query'),
      ('sqlDescribeQueryParams', 'feature_enable_sql_describe_query'),
    ]) {
      final caps = TransportLocalCapabilitiesBuilder(
        featureFlags: FeatureFlags(InMemoryAppSettingsStore({flag: true})),
      ).build();
      expect(caps.extensions[key], 1);
      expect(caps.extensions.containsKey(flag.endsWith('read_only') ? 'sqlDescribeQuery' : 'sqlReadOnly'), isFalse);
      expect(ProtocolCapabilities.defaultCapabilities().extensions.containsKey(key), isFalse);
      for (final value in [null, true, 1.0, '1', 2, 1]) {
        final other = ProtocolCapabilities.fromJson({
          ...caps.toJson(),
          'extensions': {key: value},
        });
        final agreed = ProtocolNegotiator().negotiate(agentCapabilities: caps, serverCapabilities: other);
        expect(agreed.negotiatedExtensions[key], value is int && value == 1 ? 1 : null);
      }
    }
  });
  for (final (method, params) in [('sql.execute', read), ('sql.describeQuery', describe)]) {
    test('$method requires a single identified request and canonical token', () {
      final schema = loader.get(catalog.paramsSchemaFor(method)!)!;
      final request = <String, dynamic>{'jsonrpc': '2.0', 'method': method, 'id': 0, 'params': params};
      expect(schema.validate(params).isValid, isTrue);
      expect(validator.validateSingle(request).isSuccess(), isTrue);
      expect(validator.validateSingle({...request, 'id': null}).isError(), isTrue);
      expect(validator.validateBatch([request]).isError(), isTrue);
      for (final invalid in [
        {...params}..remove('database'),
        {...params}..remove('client_token'),
        {...params, 'auth': 'test'},
        {...params, 'client_token': ' '},
        {...params, 'idempotency_key': 'x'},
        {
          ...params,
          'options': {'read_only': false},
        },
        {
          ...params,
          'options': {'read_only': true, 'prefer_db_streaming': true},
        },
      ]) {
        expect(schema.validate(invalid).isValid, isFalse, reason: invalid.toString());
        expect(validator.validateSingle({...request, 'params': invalid}).isError(), isTrue);
      }
    });
  }
  test('descriptions are closed and require ordered, bounded, typed columns', () {
    final schema = loader.get(catalog.resultSchemaFor('sql.describeQuery')!)!;
    const column = {'name': 'id', 'ordinal': 1, 'odbc_type': 2, 'type_system': 'odbc_fast'};
    const result = {
      'contractVersion': 1,
      'column_metadata': [column],
    };
    expect(schema.validate(result).isValid, isTrue);
    expect(schema.validate({...result, 'rows': <Object?>[]}).isValid, isFalse);
    for (final invalid in [
      {...column}..remove('type_system'),
      {...column}..remove('odbc_type'),
      {...column, 'scale': -1},
      {...column, 'ordinal': 0},
      {...column, 'native_type': 'a' * 257},
      {...column, 'rows': <Object?>[]},
    ]) {
      expect(SqlQueryGuard.validColumns([invalid]), isFalse);
      expect(
        schema.validate({
          ...result,
          'column_metadata': [invalid],
        }).isValid,
        isFalse,
        reason: invalid.toString(),
      );
    }
    expect(SqlQueryGuard.validColumns([column, column]), isFalse);
  });
}
