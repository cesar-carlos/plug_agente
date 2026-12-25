import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/settings/app_settings_store.dart';
import 'package:plug_agente/domain/protocol/sql_operation_capability.dart';
import 'package:plug_agente/infrastructure/external_services/transport/transport_local_capabilities_builder.dart';

void main() {
  test('the same steps select protected batching only on the two batch routes', () {
    const payload = {'steps': <Object?>[]};
    expect(SqlOperationCapability.isProtectedBatch('sql.operation.execute', payload), isFalse);
    expect(SqlOperationCapability.isProtectedBatch('sql.executeBatch', payload), isTrue);
    expect(SqlOperationCapability.isProtectedBatch('sql.bulkInsert', payload), isTrue);
  });

  test('each protected field prevents fallback, even when its value is invalid', () {
    final routes = <String, Map<String, bool>>{};
    for (final method in ['sql.executeBatch', 'sql.bulkInsert']) {
      final decisions = <String, bool>{};
      routes[method] = decisions;
      for (final field in [
        'protectedOperation',
        'operationId',
        'steps',
        'fingerprint',
        'sourcePhysicalId',
        'expectedSource',
        'expectedStructure',
        'contractVersion',
      ]) {
        final guarded = SqlOperationCapability.isProtectedBatch(method, {field: null});
        expect(guarded, isTrue, reason: '$method $field');
        decisions[field] = guarded;
      }
      expect(SqlOperationCapability.isProtectedBatch(method, {'commands': <Object?>[]}), isFalse);
      final missing = SqlOperationCapability.isProtectedBatch(method, null);
      expect(missing, isFalse);
      decisions['missing'] = missing;
    }
    expect(SqlOperationCapability.isProtectedBatch('sql.execute', {'steps': <Object?>[]}), isFalse);
    expect(routes['sql.bulkInsert'], routes['sql.executeBatch']);
  });

  test('protectedBatch needs exact v1 support on both ends', () {
    const local = SqlOperationCapability.advertisement;
    final absent = SqlOperationCapability.supportsProtectedBatch(null);
    expect(absent, isFalse);
    // The double equals the supported version but has the wrong wire type.
    for (final v in [1.0, null, true, '1', 2]) {
      final remote = {...local, 'protectedBatch': v};
      expect(SqlOperationCapability.negotiate(local, remote)!.containsKey('protectedBatch'), isFalse);
      expect(SqlOperationCapability.negotiate(remote, local)!.containsKey('protectedBatch'), isFalse);
    }
    final version = SqlOperationCapability.negotiate(local, local)!['protectedBatch'];
    expect(version, allOf(isA<int>(), 1));
    final advertisement = jsonDecode(jsonEncode(local)) as Map<String, dynamic>;
    final advertisedVersion = advertisement['protectedBatch'];
    expect(advertisedVersion, allOf(isA<int>(), 1));
    final missingPeer = SqlOperationCapability.negotiate(local, null);
    expect(absent, missingPeer?.containsKey('protectedBatch') ?? false);
    expect(jsonEncode(version), jsonEncode(advertisedVersion));
    expect(jsonEncode(version), jsonEncode(local['protectedBatch']));
  });
  test('structure guard is negotiated only when both peers explicitly support it', () {
    expect(
      SqlOperationCapability.supportsStructure({...SqlOperationCapability.advertisement, 'structureGuard': 1.0}),
      isFalse,
    );
    final old = {...SqlOperationCapability.advertisement}..remove('structureGuard');
    expect(
      SqlOperationCapability.negotiate(old, SqlOperationCapability.advertisement)!.containsKey('structureGuard'),
      isFalse,
    );
    expect(
      SqlOperationCapability.negotiate(SqlOperationCapability.advertisement, old)!.containsKey('structureGuard'),
      isFalse,
    );
    expect(
      SqlOperationCapability.negotiate(
        SqlOperationCapability.advertisement,
        SqlOperationCapability.advertisement,
      )!['structureGuard'],
      1,
    );
  });
  test('advertises only after explicit opt-in and a new negotiation snapshot', () async {
    final flags = FeatureFlags(
      InMemoryAppSettingsStore({
        'feature_enable_agent_actions': false,
        'feature_enable_remote_agent_actions': false,
      }),
    );
    final builder = TransportLocalCapabilitiesBuilder(featureFlags: flags);
    expect(builder.build().extensions.containsKey(SqlOperationCapability.key), isFalse);
    await flags.setEnableSqlOperations(true);
    builder.invalidateCache();
    expect(builder.build().extensions[SqlOperationCapability.key], SqlOperationCapability.advertisement);
    await flags.setEnableSqlOperations(false);
    builder.invalidateCache();
    expect(builder.build().extensions.containsKey(SqlOperationCapability.key), isFalse);
  });
}
