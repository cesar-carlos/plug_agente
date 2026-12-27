import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:odbc_fast/odbc_fast.dart';
import 'package:plug_agente/core/constants/connection_constants.dart';
import 'package:plug_agente/domain/entities/cancellation_token.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/streaming/streaming_cancel_reason.dart';
import 'package:plug_agente/infrastructure/external_services/i_odbc_batched_streaming_query_source.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_streaming_gateway.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_streaming_native_options.dart';
import 'package:plug_agente/infrastructure/external_services/odbc_streaming_session_cache.dart';
import 'package:plug_agente/infrastructure/metrics/metrics_collector.dart';
import 'package:plug_agente/infrastructure/pool/direct_odbc_connection_limiter.dart';
import 'package:result_dart/result_dart.dart';

import '../../helpers/mock_odbc_connection_settings.dart';

class MockOdbcService extends Mock implements OdbcService {}

class MockBatchedStreamingQuerySource extends Mock implements IOdbcBatchedStreamingQuerySource {}

void main() {
  setUpAll(() {
    registerFallbackValue(
      OdbcStreamingNativeOptions.resolve(
        fetchSize: 1000,
        chunkSizeBytes: 1024 * 1024,
        settingsMaxResultBufferMb: 16,
      ),
    );
  });

  group('OdbcStreamingGateway', () {
    late MockOdbcService mockService;
    late MockOdbcConnectionSettings mockSettings;
    late MetricsCollector metrics;
    late OdbcStreamingGateway gateway;

    setUp(() {
      mockService = MockOdbcService();
      mockSettings = MockOdbcConnectionSettings();
      metrics = MetricsCollector()..clear();
      gateway = OdbcStreamingGateway(
        mockService,
        mockSettings,
        metricsCollector: metrics,
        cancelDisconnectTimeout: const Duration(milliseconds: 20),
      );
    });

    test('expired streaming timeout never initializes the driver', () async {
      for (final result in [
        await gateway.executeQueryStream('SELECT 1', 'DSN=Test', (_) async {}, queryTimeout: Duration.zero),
        await gateway.executeMultiResultQueryStream('SELECT 1', 'DSN=Test', (_) async {}, queryTimeout: Duration.zero),
      ]) {
        expect(result.exceptionOrNull(), isA<domain.QueryExecutionFailure>());
        expect((result.exceptionOrNull()! as domain.Failure).context['timeout'], true);
      }
      verifyNever(() => mockService.initialize());
    });

    test('connection acquisition consumes the query budget and releases the lease before dispatch', () async {
      when(() => mockService.initialize()).thenAnswer((_) async => const Success(unit));
      when(() => mockService.connect(any(), options: any(named: 'options'))).thenAnswer((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return Success(Connection(id: 'late', connectionString: 'DSN=Test', createdAt: DateTime.now(), isActive: true));
      });
      when(() => mockService.disconnect('late')).thenAnswer((_) async => const Success(unit));
      const timeout = Duration(milliseconds: 1);
      for (final result in [
        await gateway.executeQueryStream('SELECT 1', 'DSN=Test', (_) async {}, queryTimeout: timeout),
        await gateway.executeMultiResultQueryStream('SELECT 1', 'DSN=Test', (_) async {}, queryTimeout: timeout),
      ]) {
        expect(result.exceptionOrNull(), isA<domain.QueryExecutionFailure>());
        expect((result.exceptionOrNull()! as domain.Failure).context['timeout'], true);
      }
      verify(() => mockService.disconnect('late')).called(2);
      verifyNever(
        () => mockService.streamQuery(
          'late',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      );
      verifyNever(
        () => mockService.streamQueryMultiBatches(
          'late',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      );
    });

    test('should split streamed rows by fetchSize', () async {
      final controller = StreamController<Result<QueryResult>>();
      final receivedChunks = <List<Map<String, dynamic>>>[];

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async => Success(
          Connection(
            id: 'conn-1',
            connectionString: 'DSN=Test',
            createdAt: DateTime.now(),
            isActive: true,
          ),
        ),
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => mockService.streamQuery(
          'conn-1',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer((_) => controller.stream);
      when(
        () => mockService.disconnect('conn-1'),
      ).thenAnswer((_) async => const Success(unit));

      final execution = gateway.executeQueryStream(
        'SELECT * FROM users',
        'DSN=Test',
        (c) async => receivedChunks.add(c),
        fetchSize: 2,
      );

      controller.add(
        const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id'],
            rows: [
              [1],
              [2],
              [3],
            ],
            rowCount: 3,
          ),
        ),
      );
      await controller.close();

      final result = await execution;

      expect(result.isSuccess(), isTrue);
      expect(receivedChunks.length, 2);
      expect(receivedChunks[0].length, 2);
      expect(receivedChunks[1].length, 1);
    });

    test('should stream SQL Anywhere through forced row-major batched source', () async {
      final batchedSource = MockBatchedStreamingQuerySource();
      gateway = OdbcStreamingGateway(
        mockService,
        mockSettings,
        batchedQuerySource: batchedSource,
        metricsCollector: metrics,
        cancelDisconnectTimeout: const Duration(milliseconds: 20),
      );

      final controller = StreamController<Result<QueryResult>>();
      final receivedChunks = <List<Map<String, dynamic>>>[];
      const sqlAnywhereConnectionString = 'Driver={SQL Anywhere 17};dbf=C:/data.db;';

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async => Success(
          Connection(
            id: '42',
            connectionString: sqlAnywhereConnectionString,
            createdAt: DateTime.now(),
            isActive: true,
          ),
        ),
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => batchedSource.streamRowMajorQuery(
          42,
          any(),
          any(),
          lazyStrings: any(named: 'lazyStrings'),
          namedParameters: any(named: 'namedParameters'),
        ),
      ).thenAnswer((_) => controller.stream);
      when(
        () => mockService.disconnect('42'),
      ).thenAnswer((_) async => const Success(unit));

      final execution = gateway.executeQueryStream(
        'SELECT * FROM Cliente',
        sqlAnywhereConnectionString,
        (c) async => receivedChunks.add(c),
      );

      controller.add(
        const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['CodCliente', 'Nome', 'DataCadastro'],
            rows: [
              [1, 'ACME', '2024-06-15 12:00:00'],
            ],
            rowCount: 1,
          ),
        ),
      );
      await controller.close();

      final result = await execution;

      expect(result.isSuccess(), isTrue);
      expect(receivedChunks, [
        [
          {
            'CodCliente': 1,
            'Nome': 'ACME',
            'DataCadastro': '2024-06-15 12:00:00',
          },
        ],
      ]);
      verifyNever(() => mockService.streamQuery(any(), any()));
      verifyNever(() => mockService.streamQuery(any(), any()));
      verify(
        () => batchedSource.streamRowMajorQuery(
          42,
          'SELECT * FROM Cliente',
          any(),
          lazyStrings: true,
          namedParameters: any(named: 'namedParameters'),
        ),
      ).called(1);
    });

    test('should stream SQL Anywhere through row-major path with string dates', () async {
      final controller = StreamController<Result<QueryResult>>();
      final receivedChunks = <List<Map<String, dynamic>>>[];
      const sqlAnywhereConnectionString = 'Driver={SQL Anywhere 17};dbf=C:/data.db;';

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async => Success(
          Connection(
            id: 'conn-sa',
            connectionString: sqlAnywhereConnectionString,
            createdAt: DateTime.now(),
            isActive: true,
          ),
        ),
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => mockService.streamQuery(
          'conn-sa',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer((_) => controller.stream);
      when(
        () => mockService.disconnect('conn-sa'),
      ).thenAnswer((_) async => const Success(unit));

      final execution = gateway.executeQueryStream(
        'SELECT * FROM Produto',
        sqlAnywhereConnectionString,
        (c) async => receivedChunks.add(c),
      );

      controller.add(
        const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id', 'data_cadastro'],
            rows: [
              [1, '2024-06-15 12:00:00'],
            ],
            rowCount: 1,
          ),
        ),
      );
      await controller.close();

      final result = await execution;

      expect(result.isSuccess(), isTrue);
      expect(receivedChunks, [
        [
          {
            'id': 1,
            'data_cadastro': '2024-06-15 12:00:00',
          },
        ],
      ]);
      verifyNever(() => mockService.streamQuery(any(), any()));
    });

    test('should invoke onSetupComplete after connect before consuming chunks', () async {
      final controller = StreamController<Result<QueryResult>>();
      var setupCompleteCalled = false;
      var chunkReceived = false;

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async => Success(
          Connection(
            id: 'conn-setup',
            connectionString: 'DSN=Test',
            createdAt: DateTime.now(),
            isActive: true,
          ),
        ),
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => mockService.streamQuery(
          'conn-setup',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer((_) => controller.stream);
      when(
        () => mockService.disconnect('conn-setup'),
      ).thenAnswer((_) async => const Success(unit));

      final execution = gateway.executeQueryStream(
        'SELECT * FROM users',
        'DSN=Test',
        (_) async {
          chunkReceived = true;
        },
        onSetupComplete: () {
          setupCompleteCalled = true;
        },
      );

      await Future<void>.delayed(Duration.zero);
      expect(setupCompleteCalled, isTrue);
      expect(chunkReceived, isFalse);

      controller.add(
        const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id'],
            rows: [
              [1],
            ],
            rowCount: 1,
          ),
        ),
      );
      await controller.close();

      final result = await execution;
      expect(result.isSuccess(), isTrue);
    });

    test('should cancel active streaming and stop with failure', () async {
      final controller = StreamController<Result<QueryResult>>();
      final receivedChunks = <List<Map<String, dynamic>>>[];

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async => Success(
          Connection(
            id: 'conn-cancel',
            connectionString: 'DSN=Test',
            createdAt: DateTime.now(),
            isActive: true,
          ),
        ),
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => mockService.streamQuery(
          'conn-cancel',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer((_) => controller.stream);
      when(
        () => mockService.disconnect(any()),
      ).thenAnswer((_) async => const Success(unit));

      final execution = gateway.executeQueryStream(
        'SELECT * FROM users',
        'DSN=Test',
        (chunk) async {
          receivedChunks.add(chunk);
          if (receivedChunks.length == 1) {
            unawaited(gateway.cancelActiveStream());
          }
        },
        fetchSize: 2,
      );

      controller.add(
        const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id'],
            rows: [
              [1],
              [2],
            ],
            rowCount: 2,
          ),
        ),
      );

      // Second event makes the loop check cancellation and abort.
      controller.add(
        const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id'],
            rows: [
              [3],
            ],
            rowCount: 1,
          ),
        ),
      );
      await controller.close();

      final result = await execution;

      expect(result.isError(), isTrue);
      expect(metrics.streamCancelRequestCount, 1);
      verify(
        () => mockService.disconnect('conn-cancel'),
      ).called(greaterThan(0));
    });

    test('should stop before connect when cancellation token is already cancelled', () async {
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      final cancellationToken = CancellationToken()..cancel();

      final result = await gateway.executeQueryStream(
        'SELECT * FROM users',
        'DSN=Test',
        (_) async {},
        cancellationToken: cancellationToken,
        cancellationReasonProvider: () => StreamingCancelReason.socketDisconnect,
      );

      expect(result.isError(), isTrue);
      expect(gateway.activeStreamCount, 0);
      verifyNever(
        () => mockService.connect(any(), options: any(named: 'options')),
      );
    });

    test(
      'should return success when cancelled for playground row cap',
      () async {
        final controller = StreamController<Result<QueryResult>>();

        when(
          () => mockService.connect(any(), options: any(named: 'options')),
        ).thenAnswer(
          (_) async => Success(
            Connection(
              id: 'conn-cap',
              connectionString: 'DSN=Test',
              createdAt: DateTime.now(),
              isActive: true,
            ),
          ),
        );
        when(() => mockService.initialize()).thenAnswer(
          (_) async => const Success(unit),
        );
        when(
          () => mockService.streamQuery(
            'conn-cap',
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSize: any(named: 'chunkSize'),
          ),
        ).thenAnswer((_) => controller.stream);
        when(
          () => mockService.disconnect(any()),
        ).thenAnswer((_) async => const Success(unit));

        final execution = gateway.executeQueryStream(
          'SELECT * FROM users',
          'DSN=Test',
          (_) async {
            unawaited(
              gateway.cancelActiveStream(
                reason: StreamingCancelReason.playgroundRowCap,
              ),
            );
          },
          fetchSize: 10,
        );

        controller.add(
          const Success<QueryResult, Exception>(
            QueryResult(
              columns: ['id'],
              rows: [
                [1],
              ],
              rowCount: 1,
            ),
          ),
        );
        controller.add(
          const Success<QueryResult, Exception>(
            QueryResult(
              columns: ['id'],
              rows: [
                [2],
              ],
              rowCount: 1,
            ),
          ),
        );
        await controller.close();

        final result = await execution;

        expect(result.isSuccess(), isTrue);
        expect(metrics.streamCancelRequestCount, 1);
      },
    );

    test(
      'should return failure when cancelled for socket disconnect',
      () async {
        final controller = StreamController<Result<QueryResult>>();

        when(
          () => mockService.connect(any(), options: any(named: 'options')),
        ).thenAnswer(
          (_) async => Success(
            Connection(
              id: 'conn-disconnect',
              connectionString: 'DSN=Test',
              createdAt: DateTime.now(),
              isActive: true,
            ),
          ),
        );
        when(() => mockService.initialize()).thenAnswer(
          (_) async => const Success(unit),
        );
        when(
          () => mockService.streamQuery(
            'conn-disconnect',
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSize: any(named: 'chunkSize'),
          ),
        ).thenAnswer((_) => controller.stream);
        when(
          () => mockService.disconnect(any()),
        ).thenAnswer((_) async => const Success(unit));

        final execution = gateway.executeQueryStream(
          'SELECT * FROM users',
          'DSN=Test',
          (chunk) async {
            if (chunk.isNotEmpty) {
              unawaited(
                gateway.cancelActiveStream(
                  reason: StreamingCancelReason.socketDisconnect,
                ),
              );
            }
          },
          fetchSize: 2,
        );

        controller.add(
          const Success<QueryResult, Exception>(
            QueryResult(
              columns: ['id'],
              rows: [
                [1],
                [2],
              ],
              rowCount: 2,
            ),
          ),
        );

        controller.add(
          const Success<QueryResult, Exception>(
            QueryResult(
              columns: ['id'],
              rows: [
                [3],
              ],
              rowCount: 1,
            ),
          ),
        );
        await controller.close();

        final result = await execution;

        expect(result.isError(), isTrue);
        expect(metrics.streamCancelRequestCount, 1);
        verify(
          () => mockService.disconnect('conn-disconnect'),
        ).called(greaterThan(0));
      },
    );

    test(
      'cancel disconnect failure keeps direct connection lease reserved '
      'after execution unwinds when cleanup remains unconfirmed',
      () async {
        final controller = StreamController<Result<QueryResult>>();
        mockSettings.poolSize = 1;
        final limiter = DirectOdbcConnectionLimiter(
          maxConcurrent: 1,
          acquireTimeout: const Duration(milliseconds: 30),
          metricsCollector: metrics,
        );
        gateway = OdbcStreamingGateway(
          mockService,
          mockSettings,
          directConnectionLimiter: limiter,
          metricsCollector: metrics,
          cancelDisconnectTimeout: const Duration(milliseconds: 20),
        );

        var connectionCounter = 0;
        when(
          () => mockService.connect(any(), options: any(named: 'options')),
        ).thenAnswer((_) async {
          connectionCounter++;
          return Success(
            Connection(
              id: 'conn-$connectionCounter',
              connectionString: 'DSN=Test',
              createdAt: DateTime.now(),
              isActive: true,
            ),
          );
        });
        when(() => mockService.initialize()).thenAnswer(
          (_) async => const Success(unit),
        );
        when(
          () => mockService.streamQuery(
            'conn-1',
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSize: any(named: 'chunkSize'),
          ),
        ).thenAnswer((_) => controller.stream);
        when(
          () => mockService.streamQuery(
            'conn-2',
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSize: any(named: 'chunkSize'),
          ),
        ).thenAnswer(
          (_) => Stream<Result<QueryResult>>.fromIterable([
            const Success<QueryResult, Exception>(
              QueryResult(
                columns: ['id'],
                rows: [
                  [2],
                ],
                rowCount: 1,
              ),
            ),
          ]),
        );
        when(
          () => mockService.disconnect('conn-1'),
        ).thenAnswer((_) async => Failure(Exception('disconnect failed')));
        when(
          () => mockService.disconnect('conn-2'),
        ).thenAnswer((_) async => const Success(unit));

        final firstExecution = gateway.executeQueryStream(
          'SELECT * FROM users',
          'DSN=Test',
          (_) async {},
        );

        await Future<void>.delayed(Duration.zero);
        expect(gateway.hasActiveStream, isTrue);

        final cancelResult = await gateway.cancelActiveStream();
        expect(cancelResult.isSuccess(), isTrue);
        expect(metrics.streamCancelDisconnectFailureCount, 1);

        final secondBeforeUnwind = await gateway.executeQueryStream(
          'SELECT 2',
          'DSN=Test',
          (_) async {},
        );
        expect(secondBeforeUnwind.isError(), isTrue);
        expect(secondBeforeUnwind.exceptionOrNull(), isA<domain.ConnectionFailure>());
        expect(connectionCounter, 1);

        controller.add(
          const Success<QueryResult, Exception>(
            QueryResult(
              columns: ['id'],
              rows: [
                [1],
              ],
              rowCount: 1,
            ),
          ),
        );
        await controller.close();

        final firstResult = await firstExecution;
        expect(firstResult.isError(), isTrue);

        final secondAfterUnwind = await gateway.executeQueryStream(
          'SELECT 2',
          'DSN=Test',
          (_) async {},
        );
        expect(secondAfterUnwind.isError(), isTrue);
        expect(connectionCounter, 1);
      },
    );

    test(
      'should return success when cancel disconnect times out '
      '(metrics still record disconnect timeout)',
      () async {
        final controller = StreamController<Result<QueryResult>>();

        when(
          () => mockService.connect(any(), options: any(named: 'options')),
        ).thenAnswer(
          (_) async => Success(
            Connection(
              id: 'conn-cancel-timeout',
              connectionString: 'DSN=Test',
              createdAt: DateTime.now(),
              isActive: true,
            ),
          ),
        );
        when(() => mockService.initialize()).thenAnswer(
          (_) async => const Success(unit),
        );
        when(
          () => mockService.streamQuery(
            'conn-cancel-timeout',
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSize: any(named: 'chunkSize'),
          ),
        ).thenAnswer((_) => controller.stream);
        when(
          () => mockService.disconnect('conn-cancel-timeout'),
        ).thenAnswer((_) => Completer<Result<void>>().future);

        final execution = gateway.executeQueryStream(
          'SELECT * FROM users',
          'DSN=Test',
          (_) async {},
        );

        await Future<void>.delayed(Duration.zero);
        final cancelResult = await gateway.cancelActiveStream();
        controller.add(
          const Success<QueryResult, Exception>(
            QueryResult(
              columns: ['id'],
              rows: [
                [1],
              ],
              rowCount: 1,
            ),
          ),
        );
        await controller.close();
        final executionResult = await execution;

        expect(cancelResult.isSuccess(), isTrue);
        expect(executionResult.isError(), isTrue);
        expect(metrics.streamCancelDisconnectTimeoutCount, 1);
      },
    );

    test(
      'cancel disconnect treats invalid connection id as successful cleanup',
      () async {
        final controller = StreamController<Result<QueryResult>>();

        when(
          () => mockService.connect(any(), options: any(named: 'options')),
        ).thenAnswer(
          (_) async => Success(
            Connection(
              id: 'conn-invalid-id',
              connectionString: 'DSN=Test',
              createdAt: DateTime.now(),
              isActive: true,
            ),
          ),
        );
        when(() => mockService.initialize()).thenAnswer(
          (_) async => const Success(unit),
        );
        when(
          () => mockService.streamQuery(
            'conn-invalid-id',
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSize: any(named: 'chunkSize'),
          ),
        ).thenAnswer((_) => controller.stream);
        when(
          () => mockService.disconnect('conn-invalid-id'),
        ).thenAnswer(
          (_) async => const Failure(
            ConnectionError(message: 'Invalid connection ID: 1000000'),
          ),
        );

        final execution = gateway.executeQueryStream(
          'SELECT * FROM users',
          'DSN=Test',
          (_) async {},
        );

        await Future<void>.delayed(Duration.zero);
        final cancelResult = await gateway.cancelActiveStream();
        controller.add(
          const Success<QueryResult, Exception>(
            QueryResult(
              columns: ['id'],
              rows: [
                [1],
              ],
              rowCount: 1,
            ),
          ),
        );
        await controller.close();
        final executionResult = await execution;

        expect(cancelResult.isSuccess(), isTrue);
        expect(executionResult.isError(), isTrue);
        expect(metrics.streamCancelDisconnectFailureCount, 0);
      },
    );

    test('should keep structured ODBC error for streaming failures', () async {
      final controller = StreamController<Result<QueryResult>>();

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async => Success(
          Connection(
            id: 'conn-error',
            connectionString: 'DSN=Test',
            createdAt: DateTime.now(),
            isActive: true,
          ),
        ),
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => mockService.streamQuery(
          'conn-error',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer((_) => controller.stream);
      when(
        () => mockService.disconnect(any()),
      ).thenAnswer((_) async => const Success(unit));

      final execution = gateway.executeQueryStream(
        'SELECT * FROM users',
        'DSN=Test',
        (_) async {},
      );

      controller.add(const Failure(ConnectionError(message: 'network lost')));
      await controller.close();

      final result = await execution;

      expect(result.isError(), isTrue);
      final failure = result.exceptionOrNull()! as domain.Failure;
      expect(failure.cause, isA<ConnectionError>());
    });

    test('should reject duplicate executionId before connect', () async {
      final controller = StreamController<Result<QueryResult>>();

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async => Success(
          Connection(
            id: 'conn-dup',
            connectionString: 'DSN=Test',
            createdAt: DateTime.now(),
            isActive: true,
          ),
        ),
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => mockService.streamQuery(
          'conn-dup',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer((_) => controller.stream);
      when(
        () => mockService.disconnect(any()),
      ).thenAnswer((_) async => const Success(unit));

      final firstExecution = gateway.executeQueryStream(
        'SELECT * FROM users',
        'DSN=Test',
        (_) async {},
        executionId: 'shared-exec',
      );

      // Give the first call enough time to register the active stream.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(gateway.activeStreamCount, 1);

      final duplicate = await gateway.executeQueryStream(
        'SELECT * FROM users',
        'DSN=Test',
        (_) async {},
        executionId: 'shared-exec',
      );

      expect(duplicate.isError(), isTrue);
      final failure = duplicate.exceptionOrNull()! as domain.Failure;
      expect(failure.context['executionId'], equals('shared-exec'));
      // The early check skips connect entirely on the duplicate path; only the
      // first execution should have hit mockService.connect.
      verify(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).called(1);

      await controller.close();
      await firstExecution;
    });

    test('should record single-chunk native path metric for one ODBC chunk', () async {
      final controller = StreamController<Result<QueryResult>>();

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async => Success(
          Connection(
            id: 'conn-single',
            connectionString: 'DSN=Test',
            createdAt: DateTime.now(),
            isActive: true,
          ),
        ),
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => mockService.streamQuery(
          'conn-single',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer((_) => controller.stream);
      when(
        () => mockService.disconnect('conn-single'),
      ).thenAnswer((_) async => const Success(unit));

      final execution = gateway.executeQueryStream(
        'SELECT 1',
        'DSN=Test',
        (_) async {},
      );

      controller.add(
        const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id'],
            rows: [
              [1],
            ],
            rowCount: 1,
          ),
        ),
      );
      await controller.close();

      await execution;

      expect(metrics.streamingSingleChunkPathCount, 1);
      expect(metrics.streamingBatchedPathCount, 0);
    });

    test('should propagate fetch and chunk options to batched query source', () async {
      final batchedSource = MockBatchedStreamingQuerySource();
      gateway = OdbcStreamingGateway(
        mockService,
        mockSettings,
        batchedQuerySource: batchedSource,
        metricsCollector: metrics,
        cancelDisconnectTimeout: const Duration(milliseconds: 20),
      );

      final controller = StreamController<Result<QueryResult>>();

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async => Success(
          Connection(
            id: '42',
            connectionString: 'DSN=Test',
            createdAt: DateTime.now(),
            isActive: true,
          ),
        ),
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => batchedSource.streamRowMajorQuery(
          42,
          any(),
          any(),
          lazyStrings: any(named: 'lazyStrings'),
          namedParameters: any(named: 'namedParameters'),
        ),
      ).thenAnswer((_) => controller.stream);
      when(
        () => mockService.disconnect('42'),
      ).thenAnswer((_) async => const Success(unit));

      final execution = gateway.executeQueryStream(
        'SELECT * FROM users',
        'DSN=Test',
        (_) async {},
        fetchSize: 250,
        chunkSizeBytes: 256 * 1024,
      );

      await Future<void>.delayed(Duration.zero);

      final captured = verify(
        () => batchedSource.streamRowMajorQuery(
          42,
          captureAny(),
          captureAny(),
          lazyStrings: any(named: 'lazyStrings'),
          namedParameters: any(named: 'namedParameters'),
        ),
      ).captured;
      final nativeOptions = captured.last as OdbcStreamingNativeOptions;
      expect(nativeOptions.fetchSize, 250);
      expect(nativeOptions.nativeChunkSizeBytes, 256 * 1024);

      controller.add(
        const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id'],
            rows: [
              [1],
            ],
            rowCount: 1,
          ),
        ),
      );
      await controller.close();
      await execution;

      verifyNever(() => mockService.streamQuery(any(), any()));
    });

    test('should record batched native path metric for multiple ODBC chunks', () async {
      final controller = StreamController<Result<QueryResult>>();

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async => Success(
          Connection(
            id: 'conn-multi',
            connectionString: 'DSN=Test',
            createdAt: DateTime.now(),
            isActive: true,
          ),
        ),
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => mockService.streamQuery(
          'conn-multi',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer((_) => controller.stream);
      when(
        () => mockService.disconnect('conn-multi'),
      ).thenAnswer((_) async => const Success(unit));

      final execution = gateway.executeQueryStream(
        'SELECT * FROM large',
        'DSN=Test',
        (_) async {},
      );

      controller.add(
        const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id'],
            rows: [
              [1],
              [2],
            ],
            rowCount: 2,
          ),
        ),
      );
      controller.add(
        const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id'],
            rows: [
              [3],
            ],
            rowCount: 1,
          ),
        ),
      );
      await controller.close();

      await execution;

      expect(metrics.streamingBatchedPathCount, 1);
      expect(metrics.streamingSingleChunkPathCount, 0);
    });

    test('should reuse cached streaming connection on back-to-back PostgreSQL streams', () async {
      final sessionCache = OdbcStreamingSessionCache(
        ttl: const Duration(seconds: 30),
      );
      gateway = OdbcStreamingGateway(
        mockService,
        mockSettings,
        metricsCollector: metrics,
        cancelDisconnectTimeout: const Duration(milliseconds: 20),
        streamingSessionCache: sessionCache,
      );

      const connectionString = 'Driver={PostgreSQL};Server=localhost;';
      var connectCount = 0;
      var disconnectCount = 0;

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async {
          connectCount++;
          return Success(
            Connection(
              id: 'conn-reuse',
              connectionString: connectionString,
              createdAt: DateTime.now(),
              isActive: true,
            ),
          );
        },
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => mockService.streamQuery(
          'conn-reuse',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer((_) async* {
        yield const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id'],
            rows: [
              [1],
            ],
            rowCount: 1,
          ),
        );
      });
      when(
        () => mockService.disconnect('conn-reuse'),
      ).thenAnswer((_) async {
        disconnectCount++;
        return const Success(unit);
      });

      final first = await gateway.executeQueryStream(
        'SELECT 1',
        connectionString,
        (_) async {},
      );
      final second = await gateway.executeQueryStream(
        'SELECT 2',
        connectionString,
        (_) async {},
      );

      expect(first.isSuccess(), isTrue);
      expect(second.isSuccess(), isTrue);
      expect(connectCount, 1);
      expect(disconnectCount, 0);
      expect(sessionCache.entryCount, 1);
    });

    test('does not reuse SQL Anywhere or SQL Server streaming sessions', () async {
      Future<void> expectNoReuse(String connectionString) async {
        final sessionCache = OdbcStreamingSessionCache(ttl: const Duration(seconds: 30));
        gateway = OdbcStreamingGateway(
          mockService,
          mockSettings,
          metricsCollector: metrics,
          cancelDisconnectTimeout: const Duration(milliseconds: 20),
          streamingSessionCache: sessionCache,
        );
        var connectCount = 0;
        when(
          () => mockService.connect(any(), options: any(named: 'options')),
        ).thenAnswer(
          (_) async {
            connectCount++;
            return Success(
              Connection(
                id: 'conn-$connectCount',
                connectionString: connectionString,
                createdAt: DateTime.now(),
                isActive: true,
              ),
            );
          },
        );
        when(() => mockService.initialize()).thenAnswer((_) async => const Success(unit));
        when(
          () => mockService.streamQuery(
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSize: any(named: 'chunkSize'),
          ),
        ).thenAnswer((_) async* {
          yield const Success(
            QueryResult(
              columns: ['id'],
              rows: [
                [1],
              ],
              rowCount: 1,
            ),
          );
        });
        when(
          () => mockService.streamQuery(
            any(),
            any(),
            fetchSize: any(named: 'fetchSize'),
            chunkSize: any(named: 'chunkSize'),
          ),
        ).thenAnswer((_) async* {
          yield const Success<QueryResult, Exception>(
            QueryResult(
              columns: ['id'],
              rows: [
                [1],
              ],
              rowCount: 1,
            ),
          );
        });
        when(() => mockService.disconnect(any())).thenAnswer((_) async => const Success(unit));

        final first = await gateway.executeQueryStream('SELECT 1', connectionString, (_) async {});
        final second = await gateway.executeQueryStream('SELECT 2', connectionString, (_) async {});

        expect(first.isSuccess(), isTrue);
        expect(second.isSuccess(), isTrue);
        expect(connectCount, 2);
        expect(sessionCache.entryCount, 0);
      }

      await expectNoReuse('Driver={SQL Anywhere 17};dbf=C:/data.db;');
      await expectNoReuse('Driver={ODBC Driver 18 for SQL Server};Server=localhost;');
    });

    test('cancelled last chunk does not offer the streaming session for reuse', () async {
      final sessionCache = OdbcStreamingSessionCache(
        ttl: const Duration(seconds: 30),
      );
      gateway = OdbcStreamingGateway(
        mockService,
        mockSettings,
        metricsCollector: metrics,
        cancelDisconnectTimeout: const Duration(milliseconds: 20),
        streamingSessionCache: sessionCache,
      );

      const connectionString = 'Driver={PostgreSQL};Server=localhost;';
      var connectCount = 0;
      var disconnectCount = 0;

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async {
          connectCount++;
          return Success(
            Connection(
              id: 'conn-cancel-reuse',
              connectionString: connectionString,
              createdAt: DateTime.now(),
              isActive: true,
            ),
          );
        },
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => mockService.streamQuery(
          'conn-cancel-reuse',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer((_) async* {
        yield const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id'],
            rows: [
              [1],
            ],
            rowCount: 1,
          ),
        );
      });
      when(
        () => mockService.disconnect('conn-cancel-reuse'),
      ).thenAnswer((_) async {
        disconnectCount++;
        return const Success(unit);
      });

      final first = await gateway.executeQueryStream(
        'SELECT 1',
        connectionString,
        (_) async {
          await gateway.cancelActiveStream();
        },
      );
      final second = await gateway.executeQueryStream(
        'SELECT 2',
        connectionString,
        (_) async {},
      );

      expect(first.isError(), isTrue);
      expect(second.isSuccess(), isTrue);
      expect(sessionCache.entryCount, 1);
      expect(connectCount, 2);
      expect(disconnectCount, 1);
    });

    test('streaming connect applies blockFetchBatchSize and stream chunk size', () async {
      ConnectionOptions? capturedOptions;
      when(() => mockService.initialize()).thenAnswer((_) async => const Success(unit));
      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer((invocation) async {
        capturedOptions = invocation.namedArguments[#options] as ConnectionOptions?;
        return Success(
          Connection(
            id: 'conn-knobs',
            connectionString: 'DSN=Test',
            createdAt: DateTime.now(),
            isActive: true,
          ),
        );
      });
      when(
        () => mockService.streamQuery(
          'conn-knobs',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer((_) async* {
        yield const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id'],
            rows: [
              [1],
            ],
            rowCount: 1,
          ),
        );
      });
      when(
        () => mockService.disconnect('conn-knobs'),
      ).thenAnswer((_) async => const Success(unit));

      final result = await gateway.executeQueryStream(
        'SELECT 1',
        'DSN=Test',
        (_) async {},
        fetchSize: 250,
        chunkSizeBytes: 256 * 1024,
      );

      expect(result.isSuccess(), isTrue);
      expect(capturedOptions?.blockFetchBatchSize, ConnectionConstants.defaultBlockFetchBatchSize);
      expect(capturedOptions?.streamChunkSizeBytes, 256 * 1024);
      verify(
        () => mockService.streamQuery(
          'conn-knobs',
          'SELECT 1',
          fetchSize: 250,
          chunkSize: 256 * 1024,
        ),
      ).called(1);
    });

    test('invalidateAfterWorkerRecovery drains cached streaming sessions without leaking handles', () async {
      var disconnectCount = 0;
      final sessionCache = OdbcStreamingSessionCache(
        ttl: const Duration(seconds: 30),
        disconnectConnection: (connectionId) async {
          disconnectCount++;
          return mockService.disconnect(connectionId);
        },
      );
      gateway = OdbcStreamingGateway(
        mockService,
        mockSettings,
        metricsCollector: metrics,
        cancelDisconnectTimeout: const Duration(milliseconds: 20),
        streamingSessionCache: sessionCache,
      );

      const connectionString = 'Driver={PostgreSQL};Server=localhost;';

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async => Success(
          Connection(
            id: 'conn-shutdown',
            connectionString: connectionString,
            createdAt: DateTime.now(),
            isActive: true,
          ),
        ),
      );
      when(() => mockService.initialize()).thenAnswer(
        (_) async => const Success(unit),
      );
      when(
        () => mockService.streamQuery(
          'conn-shutdown',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer((_) async* {
        yield const Success<QueryResult, Exception>(
          QueryResult(
            columns: ['id'],
            rows: [
              [1],
            ],
            rowCount: 1,
          ),
        );
      });
      when(
        () => mockService.disconnect('conn-shutdown'),
      ).thenAnswer((_) async => const Success(unit));

      final streamResult = await gateway.executeQueryStream(
        'SELECT 1',
        connectionString,
        (_) async {},
      );

      expect(streamResult.isSuccess(), isTrue);
      expect(sessionCache.entryCount, 1);

      await gateway.invalidateAfterWorkerRecovery();

      expect(sessionCache.entryCount, 0);
      expect(disconnectCount, 1);
    });

    test('executeMultiResultQueryStream forwards native fetchSize and chunkSize', () async {
      when(() => mockService.initialize()).thenAnswer((_) async => const Success(unit));
      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer(
        (_) async => Success(
          Connection(
            id: 'conn-multi',
            connectionString: 'DSN=Test',
            createdAt: DateTime.now(),
            isActive: true,
          ),
        ),
      );
      when(
        () => mockService.streamQueryMultiBatches(
          'conn-multi',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer(
        (_) => Stream<Result<QueryResultMultiBatchItem>>.fromIterable(const [
          Success(
            QueryResultMultiBatchItem.resultSet(
              QueryResult(
                columns: ['id'],
                rows: [
                  [1],
                ],
                rowCount: 1,
              ),
            ),
          ),
          Success(QueryResultMultiBatchItem.rowCount(1)),
        ]),
      );
      when(
        () => mockService.disconnect('conn-multi'),
      ).thenAnswer((_) async => const Success(unit));

      final chunks = <Object?>[];
      final result = await gateway.executeMultiResultQueryStream(
        'SELECT 1; UPDATE t SET a = 1;',
        'DSN=Test',
        (chunk) async {
          chunks.add(chunk.rowCountOnly ?? chunk.rows.length);
        },
      );

      expect(result.isSuccess(), isTrue);
      expect(chunks, [1, 1]);
      verify(
        () => mockService.streamQueryMultiBatches(
          'conn-multi',
          'SELECT 1; UPDATE t SET a = 1;',
          chunkSize: OdbcStreamingNativeOptions.hubStreamingChunkSizeBytes,
        ),
      ).called(1);
    });

    test('executeMultiResultQueryStream applies lazyStrings and remembers buffer expansion', () async {
      when(() => mockService.initialize()).thenAnswer((_) async => const Success(unit));
      ConnectionOptions? capturedOptions;
      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer((invocation) async {
        capturedOptions = invocation.namedArguments[#options] as ConnectionOptions?;
        return Success(
          Connection(
            id: 'conn-multi-buf',
            connectionString: 'Driver={ODBC Driver 18 for SQL Server};Server=localhost;',
            createdAt: DateTime.now(),
            isActive: true,
          ),
        );
      });
      when(
        () => mockService.streamQueryMultiBatches(
          'conn-multi-buf',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer(
        (_) => Stream<Result<QueryResultMultiBatchItem>>.error(
          Exception('ODBC result buffer too small for query'),
        ),
      );
      when(
        () => mockService.disconnect('conn-multi-buf'),
      ).thenAnswer((_) async => const Success(unit));

      final first = await gateway.executeMultiResultQueryStream(
        'SELECT * FROM big_table; SELECT 1;',
        'Driver={ODBC Driver 18 for SQL Server};Server=localhost;',
        (_) async {},
      );
      expect(first.isError(), isTrue);
      expect(capturedOptions?.lazyStrings, isTrue);

      when(
        () => mockService.connect(any(), options: any(named: 'options')),
      ).thenAnswer((invocation) async {
        capturedOptions = invocation.namedArguments[#options] as ConnectionOptions?;
        return Success(
          Connection(
            id: 'conn-multi-buf-2',
            connectionString: 'Driver={ODBC Driver 18 for SQL Server};Server=localhost;',
            createdAt: DateTime.now(),
            isActive: true,
          ),
        );
      });
      when(
        () => mockService.streamQueryMultiBatches(
          'conn-multi-buf-2',
          any(),
          fetchSize: any(named: 'fetchSize'),
          chunkSize: any(named: 'chunkSize'),
        ),
      ).thenAnswer(
        (_) => Stream<Result<QueryResultMultiBatchItem>>.fromIterable(const [
          Success(QueryResultMultiBatchItem.rowCount(0)),
        ]),
      );
      when(
        () => mockService.disconnect('conn-multi-buf-2'),
      ).thenAnswer((_) async => const Success(unit));

      final second = await gateway.executeMultiResultQueryStream(
        'SELECT * FROM big_table; SELECT 1;',
        'Driver={ODBC Driver 18 for SQL Server};Server=localhost;',
        (_) async {},
      );
      expect(second.isSuccess(), isTrue);
      expect(
        capturedOptions?.maxResultBufferBytes,
        greaterThan(ConnectionConstants.defaultInitialResultBufferBytes),
      );
    });
  });
}
