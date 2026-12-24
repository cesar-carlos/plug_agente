import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/domain/errors/failures.dart' show ValidationFailure;
import 'package:plug_agente/domain/protocol/protocol_capabilities.dart';
import 'package:plug_agente/domain/protocol/rpc_error_code.dart';
import 'package:plug_agente/infrastructure/external_services/sql_operation_connection_string.dart';
import 'package:plug_agente/infrastructure/validation/rpc_method_schema_catalog.dart';
import 'package:plug_agente/infrastructure/validation/rpc_request_schema_validator.dart';
import 'package:plug_agente/infrastructure/validation/schema_loader.dart';

import '../../application/services/sql_operation_executor_test.dart' show envelope;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('protected wire plans require marker and source; legacy shapes stay separate', () async {
    final loader = TransportSchemaLoader();
    await loader.loadAll();
    final raw = envelope()
      ..['protectedOperation'] = 1
      ..['expectedSource'] = {'version': 1, 'dialect': 'postgres', 'identityHash': 'a' * 64};
    expect(loader.get(TransportSchemaIds.paramsSqlOperationExecute)!.validate(raw).isValid, isFalse);
    for (final method in ['sql.bulkInsert', 'sql.executeBatch']) {
      const catalog = RpcMethodSchemaCatalog();
      const gate = RpcRequestSchemaValidator();
      final request = {'id': 'id', 'method': method, 'params': raw, 'jsonrpc': '2.0'};
      const limits = TransportLimits(maxBatchSize: 2);
      expect(gate.validateSingle(request, limits: limits).isSuccess(), isTrue);
      expect(gate.validateSingle({...request}..remove('id')).isError(), isTrue);
      for (final change in <Map<String, dynamic>>[
        {'protectedOperation': 1.0},
        {'protectedOperation': 2},
        {'expectedSource': 'invalid'},
        {'steps': 'invalid'},
        {
          'steps': [...raw['steps'] as List, (raw['steps'] as List).first],
        },
      ]) {
        final rejected = gate.validateSingle({
          ...request,
          'params': {...raw, ...change},
        }, limits: limits);
        expect(rejected.exceptionOrNull(), isA<ValidationFailure>());
        final failure = rejected.exceptionOrNull()! as ValidationFailure;
        expect(failure.context['rpc_error_code'], RpcErrorCode.invalidRequest);
        expect(failure.message, 'Invalid protected SQL operation');
      }
      final schema = loader.get(catalog.paramsSchemaFor(method)!)!;
      expect(schema.validate(raw).isValid, isTrue, reason: schema.validate(raw).errors.toString());
      expect(schema.validate({...raw}..remove('expectedSource')).isValid, isFalse);
      expect(schema.validate({...raw}..remove('protectedOperation')).isValid, isFalse);
      expect(schema.validate({...raw, 'protectedOperation': 2}).isValid, isFalse);
      expect(schema.validate({...raw, 'commands': <Object?>[]}).isValid, isFalse);
      expect(schema.validate({...raw, 'steps': <Object?>[]}).isValid, isFalse);
      final result = loader.get(catalog.resultSchemaFor(method)!)!;
      expect(
        result.validate({
          'operationId': raw['operationId'],
          'fingerprint': raw['fingerprint'],
          'executionId': 'execution',
          'state': 'resultado_desconhecido',
          'directlyAffectedRows': null,
          'updatedAt': '2026-10-10T00:00:00Z',
        }).isValid,
        isTrue,
      );
    }
    ((raw['steps'] as List).first as Map)['effect'] = 'update';
    expect(loader.get(TransportSchemaIds.paramsSqlBulkInsert)!.validate(raw).isValid, isFalse);
  });

  test('all three RPC methods have real bundled strict request/result schemas', () async {
    final loader = TransportSchemaLoader();
    await loader.loadAll();
    const catalog = RpcMethodSchemaCatalog();
    for (final method in ['sql.operation.execute', 'sql.operation.get', 'sql.operation.cancel']) {
      final params = loader.get(catalog.paramsSchemaFor(method)!);
      final result = loader.get(catalog.resultSchemaFor(method)!);
      expect(params, isNotNull);
      expect(result, isNotNull);
      final raw = envelope();
      if (method != 'sql.operation.execute') {
        raw.remove('steps');
        raw.remove('timeoutMs');
        raw.remove('maxAffectedRows');
      }
      expect(params!.validate(raw).isValid, isTrue);
      expect(params.validate({...raw, 'approved': true}).isValid, isFalse);
      expect(
        result!.validate({
          'operationId': raw['operationId'],
          'fingerprint': raw['fingerprint'],
          'executionId': 'execution',
          'state': 'resultado_desconhecido',
          'directlyAffectedRows': null,
          'updatedAt': '2026-10-10T00:00:00Z',
        }).isValid,
        isTrue,
      );
    }
    final status = loader.get(TransportSchemaIds.resultSqlOperation)!;
    final receipt = {
      'operationId': envelope()['operationId'],
      'fingerprint': 'b' * 64,
      'executionId': 'execution',
      'state': 'cancelada',
      'directlyAffectedRows': null,
      'updatedAt': '2026-10-10T00:00:00Z',
      'failureCode': 'SOURCE_STRUCTURE_MISMATCH',
    };
    expect(status.validate(receipt).isValid, isTrue);
    expect(status.validate({...receipt, 'failureCode': 'PRIVATE_NATIVE_MESSAGE'}).isValid, isFalse);
    expect(status.validate({...receipt, 'state': 'concluida'}).isValid, isFalse);
    final nullScalar = envelope();
    (nullScalar['steps'] as List<Map<String, dynamic>>).first['params'] = {
      'name': {
        'kind': 'value',
        'scalar': {'type': 'null', 'value': null},
      },
    };
    expect(loader.get(TransportSchemaIds.paramsSqlOperationExecute)!.validate(nullScalar).isValid, isTrue);
  });
  test('ODBC database binding cannot modify braced passwords or connection destinations', () {
    final result = SqlOperationConnectionString.bindDatabase(
      'DRIVER={driver};PWD={password;DATABASE=secret};DATABASE=old;DBN=old;',
      'test_db',
    );
    expect(result, 'DRIVER={driver};PWD={password;DATABASE=secret};DATABASE=test_db;DBN=test_db;');
    expect(
      SqlOperationConnectionString.bindDatabase('DBNAME={old};UID=user;', r'C:\fixtures\test.fdb'),
      r'DBNAME=C:\fixtures\test.fdb;UID=user;',
    );
    expect(
      () => SqlOperationConnectionString.bindDatabase('DRIVER={driver};', 'db;SERVER=remote'),
      throwsA(isA<Exception>()),
    );
    expect(() => SqlOperationConnectionString.bindDatabase('PWD={unclosed;', 'test_db'), throwsA(isA<Exception>()));
  });
}
