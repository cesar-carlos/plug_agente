import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/domain/errors/failures.dart' show ValidationFailure;
import 'package:plug_agente/domain/protocol/protocol_capabilities.dart';
import 'package:plug_agente/domain/protocol/rpc_error_code.dart';
import 'package:plug_agente/infrastructure/validation/rpc_method_schema_catalog.dart';
import 'package:plug_agente/infrastructure/validation/rpc_request_schema_validator.dart';
import 'package:plug_agente/infrastructure/validation/schema_loader.dart';

const _query = {'sql': 'SELECT 1'};
const _batch = <String, Object>{
  'commands': [_query],
};
const _bulk = <String, Object>{
  'table': 'fixture',
  'columns': [
    {'name': 'id', 'type': 'i32'},
  ],
  'rows': [
    [1],
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final loader = TransportSchemaLoader();
  setUpAll(loader.loadAll);

  void verify(
    String method,
    Map<String, dynamic> params, {
    String? invalidField,
    TransportLimits limits = const TransportLimits(),
    bool exceedsNegotiatedLimit = false,
  }) {
    final schemaId = const RpcMethodSchemaCatalog().paramsSchemaFor(method)!;
    final schema = loader.get(schemaId)!;
    expect(schema.validate(params).isValid, invalidField == null || exceedsNegotiatedLimit, reason: schemaId);

    final result = const RpcRequestSchemaValidator().validateSingle({
      'jsonrpc': '2.0',
      'id': 'legacy',
      'method': method,
      'params': params,
    }, limits: limits);
    if (invalidField == null) {
      expect(result.isSuccess(), isTrue, reason: '$method $params');
      return;
    }
    expect(
      result.exceptionOrNull(),
      isA<ValidationFailure>()
          .having((error) => error.context['rpc_error_code'], 'RPC code', RpcErrorCode.invalidParams)
          .having((error) => error.message, 'field', contains(invalidField)),
    );
  }

  for (final (method, params) in [('sql.execute', _query), ('sql.executeBatch', _batch), ('sql.bulkInsert', _bulk)]) {
    for (final field in ['timeout_ms', if (method != 'sql.bulkInsert') 'max_rows']) {
      test('$method requires integer $field and accepts both hub boundaries', () {
        final upper = field == 'timeout_ms' ? 300000 : 1000000;
        for (final value in [1, upper]) {
          verify(method, {
            ...params,
            'options': {field: value},
          });
        }
        verify(method, {
          ...params,
          'options': {field: 1.5},
        }, invalidField: field);
      });
    }
  }

  for (final target in ['execution_id', 'request_id']) {
    test('sql.cancel accepts $target with or without a documented credential', () {
      verify('sql.cancel', {target: 'target'});
      for (final alias in ['client_token', 'clientToken', 'auth']) {
        verify('sql.cancel', {target: 'target', alias: 'fixture-token'});
        for (final value in [null, 42]) {
          verify('sql.cancel', {target: 'target', alias: value}, invalidField: alias);
        }
      }
      verify('sql.cancel', {target: 'target', 'token': 'unknown'}, invalidField: 'token');
    });
  }

  test('sql.execute rejects multi_result with page or cursor pagination', () {
    for (final pagination in [
      {'page': 1, 'page_size': 1},
      {'cursor': 'cursor'},
    ]) {
      for (final multi in [false, true]) {
        verify('sql.execute', {
          ..._query,
          'options': {...pagination, 'multi_result': multi},
        }, invalidField: multi ? 'multi_result' : null);
      }
    }
  });

  test('sql.executeBatch allows zero as the first execution order', () {
    for (final order in [0, -1]) {
      verify('sql.executeBatch', {
        'commands': [
          {..._query, 'execution_order': order},
        ],
      }, invalidField: order == 0 ? null : 'execution_order');
    }
  });

  test('sql.bulkInsert requires a supported column type and nonnegative integer max_len', () {
    for (final (type, length, error) in [
      ('text', 0, null),
      ('bad_type', 1, 'type'),
      ('text', -1, 'max_len'),
      ('text', 1.5, 'max_len'),
    ]) {
      verify('sql.bulkInsert', {
        ..._bulk,
        'columns': [
          {'name': 'id', 'type': type, 'max_len': length},
        ],
      }, invalidField: error);
    }
  });

  for (final limits in [const TransportLimits(), const TransportLimits(maxBatchSize: 2, maxRows: 10)]) {
    test('sql.execute enforces the negotiated page size of ${limits.maxRows}', () {
      for (final extra in [0, 1]) {
        verify(
          'sql.execute',
          {
            ..._query,
            'options': {'page': 1, 'page_size': limits.maxRows + extra},
          },
          limits: limits,
          invalidField: extra == 0 ? null : 'page_size',
          exceedsNegotiatedLimit: extra > 0,
        );
      }
    });

    test('sql.executeBatch enforces the negotiated count of ${limits.maxBatchSize}', () {
      for (final extra in [0, 1]) {
        verify(
          'sql.executeBatch',
          {
            'commands': List.filled(limits.maxBatchSize + extra, _query),
          },
          limits: limits,
          invalidField: extra == 0 ? null : 'commands',
          exceedsNegotiatedLimit: extra > 0,
        );
      }
    });
  }
}
