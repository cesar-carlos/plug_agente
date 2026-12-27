import 'package:plug_agente/core/config/feature_flags.dart';
import 'package:plug_agente/core/constants/connection_constants.dart';
import 'package:plug_agente/core/logger/app_logger.dart';
import 'package:plug_agente/core/logger/log_rate_limiter.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/domain/protocol/protocol.dart';
import 'package:plug_agente/domain/repositories/i_rpc_stream_emitter.dart';
import 'package:plug_agente/infrastructure/external_services/transport/payload_frame_codec.dart';
import 'package:plug_agente/infrastructure/external_services/transport/stream_emitter_registry.dart';
import 'package:plug_agente/infrastructure/external_services/transport/transport_control_decode_sequence.dart';
import 'package:plug_agente/infrastructure/metrics/metrics_collector.dart';
import 'package:plug_agente/infrastructure/streaming/backpressure_stream_emitter.dart';
import 'package:plug_agente/infrastructure/validation/rpc_contract_validator.dart';
import 'package:result_dart/result_dart.dart';

/// Handles rpc:stream.pull credit release and backpressure stream emitters.
class RpcStreamPullHandler {
  RpcStreamPullHandler({
    required FeatureFlags featureFlags,
    required PayloadFrameCodec frameCodec,
    required RpcContractValidator contractValidator,
    required ProtocolConfig Function() protocolProvider,
    required Future<bool> Function(String event, dynamic logicalPayload) emitEventAsync,
    required void Function(String direction, String event, dynamic data) logMessage,
    MetricsCollector? metricsCollector,
    int Function()? sessionGeneration,
    bool Function()? isConnected,
  }) : _featureFlags = featureFlags,
       _frameCodec = frameCodec,
       _contractValidator = contractValidator,
       _protocolProvider = protocolProvider,
       _emitEventAsync = emitEventAsync,
       _logMessage = logMessage,
       _metricsCollector = metricsCollector,
       _streamEmitters = StreamEmitterRegistry(
         hardCeiling: ConnectionConstants.maxConcurrentRpcStreams,
         idleTtl: ConnectionConstants.rpcStreamEmitterMaxIdle,
         capProvider: () => protocolProvider().effectiveLimits.maxConcurrentStreams,
       ) {
    _pullSequence = TransportControlDecodeSequence(
      decode: (data) => _frameCodec.decodeIncoming(data, sourceEvent: 'rpc:stream.pull').getOrThrow(),
      decodeAsync: (data) async =>
          (await _frameCodec.decodeIncomingAsync(data, sourceEvent: 'rpc:stream.pull')).getOrThrow(),
      needsAsync: requiresPayloadAsyncDecode,
      apply: _applyPull,
      sessionGeneration: sessionGeneration ?? () => 0,
      isConnected: isConnected ?? () => true,
      onError: (error, stack) => AppLogger.warning('Failed to handle rpc:stream.pull', error, stack),
    );
  }

  final FeatureFlags _featureFlags;
  final PayloadFrameCodec _frameCodec;
  final RpcContractValidator _contractValidator;
  final ProtocolConfig Function() _protocolProvider;
  final Future<bool> Function(String event, dynamic logicalPayload) _emitEventAsync;
  final void Function(String direction, String event, dynamic data) _logMessage;
  final MetricsCollector? _metricsCollector;
  final StreamEmitterRegistry _streamEmitters;
  final LogRateLimiter _pullWarningLimiter = LogRateLimiter();
  late final TransportControlDecodeSequence _pullSequence;
  int get pendingPullDecodes => _pullSequence.waiting;
  Map<String, int> get streamDiagnostics => {
    ..._streamEmitters.diagnostics,
    'pending_pull_decodes': pendingPullDecodes,
    'async_pull_decodes': _pullSequence.asyncDecodes,
  };

  IRpcStreamEmitter createStreamEmitter() {
    if (!_featureFlags.enableSocketBackpressure) {
      return _PassthroughRpcStreamEmitter(_emitValidatedStreamEvent);
    }
    late final BackpressureStreamEmitter emitter;
    return emitter = BackpressureStreamEmitter(
      initialSendCredit: ConnectionConstants.recommendedStreamPullWindowSize,
      emit: _emitValidatedStreamEvent,
      onRegister: (streamId, emitter) {
        final accepted = _streamEmitters.tryRegister(streamId, emitter);
        if (!accepted) {
          final negotiated = _protocolProvider().effectiveLimits.maxConcurrentStreams;
          AppLogger.warning(
            'rpc stream emitter rejected: cap (effective='
            '${_streamEmitters.effectiveCap}, hard_ceiling='
            '${ConnectionConstants.maxConcurrentRpcStreams}, '
            'active=${_streamEmitters.activeCount}, '
            'negotiated_max_concurrent_streams=$negotiated) reached. '
            'stream_id=$streamId',
          );
        }
        return accepted;
      },
      onUnregister: (streamId) => _streamEmitters.unregister(streamId, emitter: emitter),
    );
  }

  void handlePull(dynamic data) => _pullSequence.accept(data);

  void _applyPull(dynamic payload) {
    try {
      if (payload is! Map<String, dynamic>) {
        _metricsCollector?.recordRpcStreamPullInvalid();
        AppLogger.warning('Ignoring rpc:stream.pull with non-object payload');
        return;
      }
      final pull = RpcStreamPull.fromJson(payload);
      _logMessage('INFO', 'rpc:stream.pull', {
        'stream_id': pull.streamId,
        'window_size': pull.windowSize,
      });
      final emitter = _streamEmitters.get(pull.streamId);
      if (emitter != null) {
        _streamEmitters.touch(pull.streamId);
        emitter.releaseChunks(pull.windowSize);
      } else if (!_featureFlags.enableSocketBackpressure) {
        if (_pullWarningLimiter.shouldLog('rpc_stream_pull_passthrough')) {
          AppLogger.warning(
            'Ignoring rpc:stream.pull under passthrough streaming '
            '(enableSocketBackpressure=false); credits are not applied. '
            'stream_id=${pull.streamId}',
          );
        }
      }
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'Failed to handle rpc:stream.pull',
        error,
        stackTrace,
      );
    }
  }

  void dispose() {
    _pullSequence.reset();
    _streamEmitters.dispose();
  }

  Future<bool> _emitValidatedStreamEvent(
    String event,
    Map<String, dynamic> payload,
  ) async {
    if (_featureFlags.enableSocketSchemaValidation) {
      Result<void> validation;
      if (event == 'rpc:chunk') {
        validation = _contractValidator.validateStreamChunk(payload);
      } else if (event == 'rpc:complete') {
        validation = _contractValidator.validateStreamComplete(payload);
      } else {
        validation = const Success(unit);
      }
      if (validation.isError()) {
        final failure = validation.exceptionOrNull()! as domain.Failure;
        AppLogger.error('Invalid $event payload: ${failure.message}');
        return false;
      }
    }

    return _emitEventAsync(event, payload);
  }
}

class _PassthroughRpcStreamEmitter implements IRpcStreamEmitter {
  _PassthroughRpcStreamEmitter(this._emitAsync);

  final Future<bool> Function(String event, Map<String, dynamic> payload) _emitAsync;

  @override
  Future<bool> emitChunk(RpcStreamChunk chunk) async {
    return _emitAsync('rpc:chunk', chunk.toJson());
  }

  @override
  Future<StreamCompletion> emitComplete(RpcStreamComplete complete) async {
    final emitted = await _emitAsync('rpc:complete', complete.toJson());
    if (!emitted) {
      AppLogger.warning(
        'rpc stream complete emit failed. stream_id=${complete.streamId}',
      );
      return StreamCompletion.failed;
    }
    return StreamCompletion.sent;
  }
}
