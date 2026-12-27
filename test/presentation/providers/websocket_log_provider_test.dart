import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/core/constants/app_constants.dart';
import 'package:plug_agente/core/constants/connection_constants.dart';
import 'package:plug_agente/core/utils/sql_rpc_log_payload_compactor.dart';
import 'package:plug_agente/domain/entities/query_response.dart';
import 'package:plug_agente/domain/repositories/i_transport_client.dart';
import 'package:plug_agente/domain/value_objects/hub_lifecycle_notification.dart';
import 'package:plug_agente/infrastructure/external_services/transport/payload_log_summarizer.dart';
import 'package:plug_agente/presentation/providers/websocket_log_provider.dart';
import 'package:result_dart/result_dart.dart';

class _RecordingTransport implements ITransportClient {
  void Function(String, String, dynamic)? messageCallback;

  @override
  Future<Result<void>> connect(String url, String agentId, {String? authToken}) async => const Success(unit);

  @override
  Future<Result<void>> disconnect() async => const Success(unit);

  @override
  Future<Result<void>> sendResponse(QueryResponse response) async => const Success(unit);

  @override
  bool get isConnected => false;

  @override
  String get agentId => 'agent-test';

  @override
  void setMessageCallback(void Function(String, String, dynamic)? callback) => messageCallback = callback;

  @override
  void setHubSqlDashboardCapturePauseHandler(void Function(bool paused)? handler) {}

  @override
  void setOnTokenExpired(void Function()? callback) {}

  @override
  void setOnReconnectionNeeded(void Function()? callback) {}

  @override
  void setOnHubLifecycle(void Function(HubLifecycleNotification)? callback) {}

  @override
  void setResilienceLogContext(String? recoveryId) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WebSocketMessage', () {
    test('should compute formattedData once and include JSON for map data', () {
      final message = WebSocketMessage(
        timestamp: DateTime.utc(2026),
        direction: 'IN',
        event: 'rpc:request',
        data: {'id': 1, 'method': 'test'},
      );

      expect(message.formattedData, contains('id'));
      expect(message.formattedData, contains('test'));
      expect(message.displayText, contains('IN'));
      expect(message.displayText, contains('rpc:request'));
    });

    test('should truncate large formatted payload', () {
      final large = List.filled(9000, 'a').join();
      final message = WebSocketMessage(
        timestamp: DateTime.utc(2026),
        direction: 'IN',
        event: 'big',
        data: large,
      );

      expect(message.formattedData.length, lessThan(8500));
      expect(message.formattedData, contains('[truncated'));
    });
  });

  group('WebSocketLogProvider', () {
    test('snapshots redacted frame and I/O data before a delayed dashboard flush', () {
      fakeAsync((async) {
        final transport = _RecordingTransport();
        final provider = WebSocketLogProvider(transportClient: transport);
        provider.pauseForHubSqlCapture();
        final frame = <String, dynamic>{
          'enc': 'msgpack',
          'cmp': 'gzip',
          'requestId': 'original',
          'payload': <int>[112, 114, 105, 118, 97, 116, 101],
        };
        transport.messageCallback?.call('IN', 'rpc:request', frame);
        transport.messageCallback?.call('OUT', 'rpc:response', {
          'result': {
            'events': [
              {'stream': 'stderr', 'data_base64': 'cHJpdmF0ZQ=='},
            ],
          },
        });
        frame['requestId'] = 'changed-after-capture';
        provider.resumeAfterHubSqlCapture();
        async.elapse(const Duration(milliseconds: 60));
        final captured = provider.messages.singleWhere((message) => message.direction == 'IN');
        expect((captured.data as Map)['requestId'], 'original');
        expect((captured.data as Map)['payload'], '[REDACTED]');
        final output = provider.messages.singleWhere((message) => message.direction == 'OUT');
        expect(output.formattedData, contains('[REDACTED]'));
        expect(output.formattedData, isNot(contains('cHJpdmF0ZQ==')));
        expect(frame['payload'], <int>[112, 114, 105, 118, 97, 116, 101]);
        provider.dispose();
      });
    });
    test('should forward transport messages when logging is enabled', () async {
      final transport = _RecordingTransport();
      final provider = WebSocketLogProvider(transportClient: transport);

      transport.messageCallback?.call('OUT', 'rpc:response', {'ok': true});
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(provider.messages, hasLength(1));
      expect(provider.messages.first.direction, 'OUT');
      expect(provider.messages.first.event, 'rpc:response');
    });

    for (final columnar in [false, true]) {
      test('keeps chunk identity and row count without retaining cells (columnar: $columnar)', () {
        fakeAsync((async) {
          final provider = WebSocketLogProvider();
          final rows = columnar
              ? <Map<String, dynamic>>[]
              : [
                  {'value': 'x' * 9000},
                ];
          final payload = <String, dynamic>{
            'chunk_index': 7,
            'stream_id': 'stream',
            'request_id': 'request',
            'rows': rows,
            if (columnar)
              'columnar': {
                'row_count': 2,
                'columns': [
                  {
                    'name': 'id',
                    'type': 'int32',
                    'values': [1, null],
                  },
                ],
              },
          };
          final compact = SqlRpcLogPayloadCompactor.compactSocketLogPayload('rpc:chunk', payload);
          final tracer = PayloadLogSummarizer(
            thresholdBytes: ConnectionConstants.socketLogPayloadSummaryThresholdBytes,
          );
          provider.addMessage('SENT', 'rpc:chunk', tracer.summarize('SENT', 'rpc:chunk', compact));
          async.elapse(const Duration(milliseconds: 60));
          final message = provider.messages.single;
          final count = columnar ? 2 : 1;
          expect(message.formattedData, contains('chunk_index=7 rows=$count'));
          expect(message.data, {
            'chunk_index': 7,
            'request_id': 'request',
            'stream_id': 'stream',
            'rows': 'omitted',
            'row_count': count,
          });
          expect(payload['rows'], same(rows));
          if (columnar) expect(payload, contains('columnar'));
          provider.dispose();
        });
      });
    }

    test('keeps newest entries first across capped batches with redaction', () {
      fakeAsync((async) {
        final provider = WebSocketLogProvider()..setMaxMessages(3);
        for (var i = 0; i < 4; i++) {
          provider.addMessage('IN', 'agent:heartbeat', {'order': i, 'password': 'private'});
          if (i.isOdd) async.elapse(const Duration(milliseconds: 60));
        }
        expect(provider.messages.map((m) => (m.data as Map)['order']), [3, 2, 1]);
        for (final message in provider.messages) {
          expect(message.data, containsPair('password', '[REDACTED]'));
          expect(message.formattedData, isNot(contains('private')));
        }
        provider.dispose();
      });
    });

    test('should defer flush while hub sql capture is paused', () async {
      final transport = _RecordingTransport();
      final provider = WebSocketLogProvider(transportClient: transport);

      provider.pauseForHubSqlCapture();
      transport.messageCallback?.call('SENT', 'rpc:chunk', <String, dynamic>{
        'chunk_index': 0,
        'rows': <Map<String, dynamic>>[],
      });
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(provider.messages, isEmpty);

      provider.resumeAfterHubSqlCapture();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(provider.messages, hasLength(1));
    });

    test('should flush once after rapid pause/resume toggles', () {
      final transport = _RecordingTransport();
      final provider = WebSocketLogProvider(transportClient: transport);

      fakeAsync((async) {
        provider.pauseForHubSqlCapture();
        transport.messageCallback?.call('RECEIVED', 'rpc:request', {'id': '1'});

        provider.resumeAfterHubSqlCapture();
        provider.pauseForHubSqlCapture();
        provider.resumeAfterHubSqlCapture();
        async.flushMicrotasks();
        expect(provider.messages, hasLength(1));
      });
    });

    test('should batch hub sql socket events into one flush', () {
      fakeAsync((async) {
        final transport = _RecordingTransport();
        var notifications = 0;
        final provider = WebSocketLogProvider(transportClient: transport, debounceDelay: Duration.zero)
          ..addListener(() => notifications++);

        transport.messageCallback?.call('RECEIVED', 'rpc:request', {
          'id': '1',
          'method': 'sql.execute',
          'params': {'sql': 'SELECT 1'},
        });
        transport.messageCallback?.call('SENT', 'rpc:chunk', {
          'chunk_index': 0,
          'rows': [
            {'CodCliente': 'x'},
          ],
        });
        transport.messageCallback?.call('SENT', 'rpc:response', <String, dynamic>{'result': <String, dynamic>{}});

        expect(provider.messages, isEmpty);
        async.elapse(const Duration(milliseconds: 49));
        expect(provider.messages, isEmpty);
        async.elapse(const Duration(milliseconds: 1));

        expect(provider.messages, hasLength(3));
        expect(notifications, 1);
        final chunkMessage = provider.messages.firstWhere((m) => m.event == 'rpc:chunk');
        expect(chunkMessage.formattedData, contains('rows=1'));
        expect(
          chunkMessage.formattedData,
          isNot(contains('CodCliente')),
        );
        expect(chunkMessage.data, containsPair('rows', 'omitted'));
        expect(chunkMessage.data.toString(), isNot(contains('CodCliente')));
        provider.dispose();
      });
    });

    test('should not retain raw chunk rows while hub sql capture is paused', () async {
      final transport = _RecordingTransport();
      final provider = WebSocketLogProvider(transportClient: transport);

      provider.pauseForHubSqlCapture();
      transport.messageCallback?.call('SENT', 'rpc:chunk', {
        'chunk_index': 0,
        'rows': [
          {'large_secret_value': 'raw-row-should-not-be-retained'},
        ],
      });

      provider.resumeAfterHubSqlCapture();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final chunkMessage = provider.messages.single;
      expect(chunkMessage.formattedData, contains('rows=1'));
      expect(chunkMessage.data.toString(), isNot(contains('raw-row-should-not-be-retained')));
    });

    test('should not retain raw materialized rpc response rows', () {
      fakeAsync((async) {
        final transport = _RecordingTransport();
        final provider = WebSocketLogProvider(transportClient: transport);

        transport.messageCallback?.call('SENT', 'rpc:response', {
          'id': 'req-codcliente-001',
          'result': {
            'execution_id': 'exec-1',
            'started_at': '2026-05-31T21:09:00.000Z',
            'finished_at': '2026-05-31T21:09:00.045Z',
            'row_count': 1,
            'affected_rows': 1,
            'rows': [
              {'CodCliente': 1, 'raw_payload': 'raw-row-should-not-be-retained'},
            ],
            'column_metadata': [
              {'name': 'CodCliente', 'type': 'int'},
            ],
          },
        });

        async.elapse(const Duration(milliseconds: 60));

        final responseMessage = provider.messages.single;
        expect(responseMessage.formattedData, contains('row_count=1'));
        expect(responseMessage.formattedData, contains('columns=1'));
        expect(responseMessage.formattedData, contains('row payload omitted'));
        expect(responseMessage.formattedData, isNot(contains('raw-row-should-not-be-retained')));
        expect(responseMessage.data.toString(), isNot(contains('raw-row-should-not-be-retained')));
        final data = responseMessage.data as Map;
        final result = data['result'] as Map;
        expect(result['rows'], 'omitted');
        expect(result['column_metadata_count'], 1);
        provider.dispose();
      });
    });

    test('should not retain raw sql.executeBatch item rows', () async {
      final transport = _RecordingTransport();
      final provider = WebSocketLogProvider(transportClient: transport);

      transport.messageCallback?.call('SENT', 'rpc:response', {
        'id': 'batch-1',
        'result': {
          'execution_id': 'exec-batch-1',
          'started_at': '2026-05-31T22:17:27.285Z',
          'finished_at': '2026-05-31T22:17:27.402Z',
          'items': [
            {
              'index': 0,
              'ok': true,
              'rows': [
                {'CodCliente': 1, 'raw_payload': 'raw-batch-row-should-not-be-retained'},
              ],
              'row_count': 1,
              'column_metadata': [
                {'name': 'CodCliente'},
              ],
            },
            {
              'index': 1,
              'ok': true,
              'rows': [
                {'Nome': 'CONSUMIDOR'},
              ],
              'row_count': 1,
              'column_metadata': [
                {'name': 'Nome'},
              ],
            },
          ],
          'total_commands': 2,
          'successful_commands': 2,
          'failed_commands': 0,
        },
      });

      await Future<void>.delayed(const Duration(milliseconds: 60));

      final responseMessage = provider.messages.single;
      expect(responseMessage.formattedData, contains('row_count=2'));
      expect(responseMessage.formattedData, contains('items=2'));
      expect(responseMessage.formattedData, isNot(contains('raw-batch-row-should-not-be-retained')));
      expect(responseMessage.data.toString(), isNot(contains('raw-batch-row-should-not-be-retained')));
      final data = responseMessage.data as Map;
      final result = data['result'] as Map;
      expect(result['item_count'], 2);
      expect(result['total_item_rows'], 2);
      final items = result['items'] as List<dynamic>;
      expect((items.first as Map)['rows'], 'omitted');
      expect((items.first as Map)['column_metadata_count'], 1);
    });

    test('should summarize rpc response rows already compacted by transport', () {
      fakeAsync((async) {
        final transport = _RecordingTransport();
        final provider = WebSocketLogProvider(transportClient: transport);

        transport.messageCallback?.call('SENT', 'rpc:response', {
          'id': 'req-codcliente-001',
          'result': {
            'execution_id': 'exec-1',
            'row_count': 1,
            'affected_rows': 1,
            'rows': 'omitted_from_socket_log',
            'column_metadata_count': 3,
          },
        });

        async.elapse(const Duration(seconds: 1));

        final responseMessage = provider.messages.single;
        expect(responseMessage.formattedData, contains('row_count=1'));
        expect(responseMessage.formattedData, contains('columns=3'));
        final data = responseMessage.data as Map;
        final result = data['result'] as Map;
        expect(result['rows'], 'omitted');
        expect(result['column_metadata_count'], 3);
        provider.dispose();
      });
    });

    test('should cap paused pending queue and publish synthetic overflow summary', () async {
      final transport = _RecordingTransport();
      final provider = WebSocketLogProvider(transportClient: transport)..setMaxMessages(2000);
      const totalMessages = AppConstants.dashboardDiagnosticFeedMaxItems + 25;
      const dropped = totalMessages - AppConstants.dashboardDiagnosticFeedMaxItems;

      provider.pauseForHubSqlCapture();
      for (var index = 0; index < totalMessages; index++) {
        transport.messageCallback?.call('RECEIVED', 'test:event', {'seq': index});
      }

      provider.resumeAfterHubSqlCapture();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(provider.messages.length, AppConstants.dashboardDiagnosticFeedMaxItems + 1);
      final overflowMessage = provider.messages.firstWhere((message) => message.event == 'dashboard:pending_overflow');
      expect(overflowMessage.formattedData, contains('Dropped $dropped pending dashboard logs'));
      expect(overflowMessage.data, containsPair('dropped', dropped));
      expect(
        overflowMessage.data,
        containsPair('pending_cap', AppConstants.dashboardDiagnosticFeedMaxItems),
      );

      final seqValues = provider.messages
          .where((message) => message.data is Map && (message.data as Map).containsKey('seq'))
          .map((message) => ((message.data as Map)['seq'] as num).toInt())
          .toList();
      expect(seqValues, isNotEmpty);
      expect(seqValues.every((value) => value >= dropped), isTrue);
      expect(seqValues.contains(dropped - 1), isFalse);
    });

    test('should ignore pending microtasks after dispose', () async {
      final transport = _RecordingTransport();
      final provider = WebSocketLogProvider(transportClient: transport);

      transport.messageCallback?.call('SENT', 'rpc:chunk', {
        'chunk_index': 0,
        'rows': [
          {'value': 'ignored'},
        ],
      });
      provider.dispose();

      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(provider.messages, isEmpty);
    });

    test('should ignore transport messages when logging is disabled', () {
      final transport = _RecordingTransport();
      final provider = WebSocketLogProvider(transportClient: transport)..setEnabled(false);

      transport.messageCallback?.call('IN', 'ping', null);

      expect(provider.messages, isEmpty);
    });
  });
}
