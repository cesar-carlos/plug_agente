import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/infrastructure/streaming/backpressure_stream_emitter.dart';

void main() {
  group('BackpressureStreamEmitter', () {
    late List<({String event, Map<String, dynamic> payload})> emitted;

    BackpressureStreamEmitter createEmitter({
      bool Function(String streamId, BackpressureStreamEmitter)? onRegister,
      void Function(String streamId)? onUnregister,
    }) {
      emitted = [];
      return BackpressureStreamEmitter(
        emit: (event, payload) async {
          emitted.add((event: event, payload: payload));
          return true;
        },
        onRegister: onRegister ?? (_, _) => true,
        onUnregister: onUnregister ?? (_) {},
      );
    }

    for (final status in StreamTerminalStatus.values) {
      test('should release queued chunks on ${status.name} without another pull', () async {
        final released = <String>[];
        final emitter = createEmitter(onUnregister: released.add);
        for (var index = 0; index < 3; index++) {
          await emitter.emitChunk(
            RpcStreamChunk(
              streamId: 's',
              requestId: 'r',
              chunkIndex: index,
              rows: const [],
              columnar: const {'row_count': 2},
            ),
          );
        }
        await emitter.emitComplete(
          RpcStreamComplete(
            streamId: 's',
            requestId: 'r',
            totalRows: 6,
            terminalStatus: status,
          ),
        );
        expect(released, ['s']);
        emitter.releaseChunks(10);
        await Future<void>.delayed(Duration.zero);
        expect(emitted.map((e) => e.event), ['rpc:chunk', 'rpc:complete']);
        expect(emitted.last.payload['total_rows'], 2);
        expect(emitted.last.payload['terminal_status'], status.name);
        expect(emitter.queuedChunks, 0);
      });
    }

    test('should emit first chunk immediately with initial credit 1', () async {
      final emitter = createEmitter();

      await emitter.emitChunk(
        RpcStreamChunk(
          streamId: 's-1',
          requestId: 'req-1',
          chunkIndex: 0,
          rows: [
            {'id': 1},
          ],
        ),
      );

      check(emitted).length.equals(1);
      check(emitted.first.event).equals('rpc:chunk');
      check(emitted.first.payload['chunk_index']).equals(0);
    });

    test(
      'should queue chunks when credit exhausted and emit after releaseChunks',
      () async {
        final emitter = createEmitter();

        await emitter.emitChunk(
          RpcStreamChunk(
            streamId: 's-1',
            requestId: 'req-1',
            chunkIndex: 0,
            rows: [
              {'id': 1},
            ],
          ),
        );
        await emitter.emitChunk(
          RpcStreamChunk(
            streamId: 's-1',
            requestId: 'req-1',
            chunkIndex: 1,
            rows: [
              {'id': 2},
            ],
          ),
        );
        await emitter.emitChunk(
          RpcStreamChunk(
            streamId: 's-1',
            requestId: 'req-1',
            chunkIndex: 2,
            rows: [
              {'id': 3},
            ],
          ),
        );

        check(emitted).length.equals(1);
        check(emitted.first.payload['chunk_index']).equals(0);

        emitter.releaseChunks(2);

        await Future<void>.delayed(Duration.zero);

        check(emitted).length.equals(3);
        check(emitted[1].payload['chunk_index']).equals(1);
        check(emitted[2].payload['chunk_index']).equals(2);
      },
    );

    test('should emit complete only after all chunks sent', () async {
      final emitter = createEmitter();

      await emitter.emitChunk(
        RpcStreamChunk(
          streamId: 's-1',
          requestId: 'req-1',
          chunkIndex: 0,
          rows: [
            {'id': 1},
          ],
        ),
      );
      await emitter.emitChunk(
        RpcStreamChunk(
          streamId: 's-1',
          requestId: 'req-1',
          chunkIndex: 1,
          rows: [
            {'id': 2},
          ],
        ),
      );
      await emitter.emitComplete(
        RpcStreamComplete(
          streamId: 's-1',
          requestId: 'req-1',
          totalRows: 2,
        ),
      );

      check(emitted).length.equals(1);
      check(emitted.first.event).equals('rpc:chunk');

      emitter.releaseChunks(1);

      await Future<void>.delayed(Duration.zero);

      check(emitted).length.equals(3);
      check(emitted[1].event).equals('rpc:chunk');
      check(emitted[2].event).equals('rpc:complete');
      check(emitted[2].payload['total_rows']).equals(2);
    });

    test(
      'should call onRegister on first chunk and onUnregister after complete',
      () async {
        var registeredId = '';
        var unregisteredId = '';
        final emitter = createEmitter(
          onRegister: (id, _) {
            registeredId = id;
            return true;
          },
          onUnregister: (id) => unregisteredId = id,
        );

        await emitter.emitChunk(
          RpcStreamChunk(
            streamId: 's-1',
            requestId: 'req-1',
            chunkIndex: 0,
            rows: [
              {'id': 1},
            ],
          ),
        );
        check(registeredId).equals('s-1');
        check(unregisteredId).equals('');

        await emitter.emitComplete(
          RpcStreamComplete(
            streamId: 's-1',
            requestId: 'req-1',
            totalRows: 1,
          ),
        );
        check(unregisteredId).equals('s-1');
      },
    );

    test(
      'should return false on buffer overflow instead of dropping chunks',
      () async {
        const maxSize = 5;
        emitted = [];
        final emitterWithSmallLimit = BackpressureStreamEmitter(
          emit: (event, payload) async {
            emitted.add((event: event, payload: payload));
            return true;
          },
          onRegister: (_, _) => true,
          onUnregister: (_) {},
          maxQueueSize: maxSize,
        );
        await emitterWithSmallLimit.emitChunk(
          RpcStreamChunk(
            streamId: 's-1',
            requestId: 'req-1',
            chunkIndex: 0,
            rows: [
              {'id': 1},
            ],
          ),
        );
        check(emitted).length.equals(1);
        for (var i = 1; i <= maxSize; i++) {
          final accepted = await emitterWithSmallLimit.emitChunk(
            RpcStreamChunk(
              streamId: 's-1',
              requestId: 'req-1',
              chunkIndex: i,
              rows: [
                {'id': i},
              ],
            ),
          );
          check(accepted).isTrue;
        }
        final overflowed = await emitterWithSmallLimit.emitChunk(
          RpcStreamChunk(
            streamId: 's-1',
            requestId: 'req-1',
            chunkIndex: maxSize + 1,
            rows: [
              {'id': 999},
            ],
          ),
        );
        check(overflowed).isFalse;
        check(emitted).length.equals(1);
      },
    );

    test('should ignore releaseChunks with windowSize <= 0', () async {
      final emitter = createEmitter();

      await emitter.emitChunk(
        RpcStreamChunk(
          streamId: 's-1',
          requestId: 'req-1',
          chunkIndex: 0,
          rows: [
            {'id': 1},
          ],
        ),
      );
      await emitter.emitChunk(
        RpcStreamChunk(
          streamId: 's-1',
          requestId: 'req-1',
          chunkIndex: 1,
          rows: [
            {'id': 2},
          ],
        ),
      );

      emitter.releaseChunks(0);
      await Future<void>.delayed(Duration.zero);
      check(emitted).length.equals(1);

      emitter.releaseChunks(-1);
      await Future<void>.delayed(Duration.zero);
      check(emitted).length.equals(1);
    });

    test('should fail immediately when registration is rejected', () async {
      final emitter = createEmitter(
        onRegister: (_, _) => false,
      );

      final accepted = await emitter.emitChunk(
        RpcStreamChunk(
          streamId: 's-rejected',
          requestId: 'req-1',
          chunkIndex: 0,
          rows: const [
            {'id': 1},
          ],
        ),
      );

      check(accepted).isFalse;
      check(emitted).isEmpty;
    });

    group('fault recovery', () {
      test('should mark emitter as faulted when emit returns false', () async {
        var emitCount = 0;
        var unregisteredId = '';
        final emitter = BackpressureStreamEmitter(
          emit: (event, payload) async {
            emitCount++;
            return false;
          },
          onRegister: (_, _) => true,
          onUnregister: (id) => unregisteredId = id,
        );

        final firstResult = await emitter.emitChunk(
          RpcStreamChunk(
            streamId: 's-false',
            requestId: 'req-1',
            chunkIndex: 0,
            rows: const [
              {'id': 1},
            ],
          ),
        );

        check(emitCount).equals(1);
        check(firstResult).isFalse;
        check(emitter.isFaulted).isTrue;
        check(unregisteredId).equals('s-false');
      });

      test('should mark emitter as faulted when emit throws', () async {
        var emitCount = 0;
        var unregisteredId = '';
        final emitter = BackpressureStreamEmitter(
          emit: (event, payload) async {
            emitCount++;
            throw StateError('transport blew up');
          },
          onRegister: (_, _) => true,
          onUnregister: (id) => unregisteredId = id,
        );

        final firstResult = await emitter.emitChunk(
          RpcStreamChunk(
            streamId: 's-fault',
            requestId: 'req-1',
            chunkIndex: 0,
            rows: const [
              {'id': 1},
            ],
          ),
        );

        check(emitCount).equals(1);
        check(firstResult).isFalse;
        check(emitter.isFaulted).isTrue;
        check(unregisteredId).equals('s-fault');
      });

      test(
        'should keep returning false on emitChunk after a fault without invoking emit again',
        () async {
          var emitCount = 0;
          final emitter = BackpressureStreamEmitter(
            emit: (event, payload) async {
              emitCount++;
              throw StateError('boom');
            },
            onRegister: (_, _) => true,
            onUnregister: (_) {},
          );

          await emitter.emitChunk(
            RpcStreamChunk(
              streamId: 's-fault',
              requestId: 'req-1',
              chunkIndex: 0,
              rows: const [
                {'id': 1},
              ],
            ),
          );

          final follow = await emitter.emitChunk(
            RpcStreamChunk(
              streamId: 's-fault',
              requestId: 'req-1',
              chunkIndex: 1,
              rows: const [
                {'id': 2},
              ],
            ),
          );

          check(follow).isFalse;
          check(emitCount).equals(1);
        },
      );

      test('should ignore releaseChunks after a fault', () async {
        var emitCount = 0;
        final emitter = BackpressureStreamEmitter(
          emit: (event, payload) async {
            emitCount++;
            throw StateError('boom');
          },
          onRegister: (_, _) => true,
          onUnregister: (_) {},
        );

        await emitter.emitChunk(
          RpcStreamChunk(
            streamId: 's-fault',
            requestId: 'req-1',
            chunkIndex: 0,
            rows: const [
              {'id': 1},
            ],
          ),
        );

        emitter.releaseChunks(10);
        await Future<void>.delayed(Duration.zero);

        check(emitCount).equals(1);
        check(emitter.isFaulted).isTrue;
      });

      test('should not emit complete after a fault', () async {
        var emitCount = 0;
        final emitter = BackpressureStreamEmitter(
          emit: (event, payload) async {
            emitCount++;
            throw StateError('boom');
          },
          onRegister: (_, _) => true,
          onUnregister: (_) {},
        );

        await emitter.emitChunk(
          RpcStreamChunk(
            streamId: 's-fault',
            requestId: 'req-1',
            chunkIndex: 0,
            rows: const [
              {'id': 1},
            ],
          ),
        );

        await emitter.emitComplete(
          RpcStreamComplete(
            streamId: 's-fault',
            requestId: 'req-1',
            totalRows: 1,
          ),
        );

        check(emitCount).equals(1);
      });
    });
  });
}
