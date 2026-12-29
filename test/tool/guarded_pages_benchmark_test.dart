import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage_windows/flutter_secure_storage_windows.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plug_agente/application/services/query_normalizer_service.dart';
import 'package:plug_agente/application/validation/query_normalizer.dart';
import 'package:plug_agente/domain/entities/query_response.dart';
import 'package:plug_agente/domain/value_objects/hub_auth_secrets.dart';
import 'package:plug_agente/infrastructure/actions/action_resource_diagnostics.dart';
import 'package:plug_agente/infrastructure/stores/flutter_secure_hub_auth_secret_store.dart';

class _PrivatePaths extends PathProviderPlatform {
  _PrivatePaths(this.directory);

  final Directory directory;

  @override
  Future<String> getApplicationSupportPath() async => directory.path;
}

const _rounds = 4;
const _pages = 100;
const _warmup = 12;

int _cpuMicros() {
  final value = ActionResourceDiagnostics.readNativeAgentResources()['agent_process_own_cpu_us'];
  if (value is! int) throw StateError('Process CPU time unavailable');
  return value;
}

int _percentile(List<int> sorted, int percent) => sorted[(sorted.length * percent / 100).ceil() - 1];

QueryResponse _input(int size) {
  final day = DateTime(2026, 12);
  return QueryResponse(
    id: 'fixture',
    requestId: 'fixture',
    agentId: 'fixture',
    timestamp: day,
    data: List.generate(
      size,
      (i) => {
        'id': i + 1,
        'empresa': 1,
        'filial': 3,
        'data_venda': i < size ~/ 2 ? day : DateTime(2026, 12, 31),
        'valor_total': '10.00',
      },
    ),
  );
}

Future<Map<String, Object>> _measure(
  FlutterSecureHubAuthSecretStore store,
  QueryResponse input,
  int concurrency,
) async {
  final service = QueryNormalizerService(QueryNormalizer());
  final expected = service.normalizeRows(input.data);
  final samples = <int>[];
  Future<void> page() async {
    final watch = Stopwatch()..start();
    final secrets = await store.readSecrets('fixture');
    final output = await service.normalizeAsync(input);
    watch.stop();
    if (secrets.authToken != 'token' ||
        secrets.refreshToken != 'refresh' ||
        secrets.authPassword != 'password' ||
        output.data.length != expected.length ||
        output.data.first['data_venda'] != expected.first['data_venda'] ||
        output.data.last['id'] != expected.length) {
      throw StateError('Invalid synthetic page');
    }
    samples.add(watch.elapsedMicroseconds);
  }

  Future<void> run(int count) async {
    for (var i = 0; i < count; i += concurrency) {
      await Future.wait([for (var j = 0; j < concurrency; j++) page()]);
    }
  }

  await run(_warmup);
  expect((await service.normalizeAsync(input)).data, expected);
  samples.clear();
  final cpu = _cpuMicros();
  await run(_pages);
  final elapsedCpu = _cpuMicros() - cpu;
  expect(samples, hasLength(_pages));
  final sorted = samples.toList()..sort();
  return {
    'rows': input.data.length,
    'concurrency': concurrency,
    'cpu_us_per_page': elapsedCpu / samples.length,
    for (final percentile in [50, 95, 99]) 'p${percentile}_us': _percentile(sorted, percentile),
    'samples_us': samples,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'measures protected page normalization and scoped Windows vault reads',
    () async {
      final original = PathProviderPlatform.instance;
      final platform = debugDefaultTargetPlatformOverride;
      final directory = await Directory.systemTemp.createTemp('plug-perf-');
      addTearDown(() async {
        debugDefaultTargetPlatformOverride = platform;
        PathProviderPlatform.instance = original;
        await directory.delete(recursive: true);
      });
      PathProviderPlatform.instance = _PrivatePaths(directory);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      FlutterSecureStorageWindows.registerWith();
      final store = FlutterSecureHubAuthSecretStore(keyPrefix: 'bench_');
      await store.saveSecrets(
        'fixture',
        const HubAuthSecrets(
          authToken: 'token',
          refreshToken: 'refresh',
          authPassword: 'password',
        ),
      );
      final scenarios = [
        for (final size in [250, 1000])
          for (final clients in [1, 2]) (size, clients),
      ];
      final results = <Map<String, Object>>[];
      for (var round = 0; round < _rounds; round++) {
        for (final (size, clients) in round.isEven ? scenarios : scenarios.reversed) {
          final row = await _measure(store, _input(size), clients);
          results.add({'round': round, ...row});
          stdout.writeln(Map.of(row)..remove('samples_us'));
        }
      }
      final build = await Directory('build').create(recursive: true);
      final folder = await build.createTemp('guarded-pages-');
      final file = File('${folder.path}/timings.json');
      await file.writeAsString(
        jsonEncode({
          'schema': 1,
          'mode': kDebugMode ? 'debug' : 'optimized',
          'runtime': Platform.version,
          'system': Platform.operatingSystemVersion,
          'processors': Platform.numberOfProcessors,
          'results': results,
        }),
        flush: true,
      );
      stdout.writeln('Measurements saved in ${file.absolute.path}');
    },
    tags: const ['perf'],
    skip: !Platform.isWindows,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
