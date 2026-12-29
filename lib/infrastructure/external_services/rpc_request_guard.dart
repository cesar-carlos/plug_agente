import 'dart:collection';

import 'package:plug_agente/domain/protocol/rpc_request.dart';
import 'package:plug_agente/domain/protocol/rpc_wire_ack_id.dart';

enum RpcRequestGuardResult {
  allow,
  rateLimited,
  replayDetected,
}

class RpcRequestGuard {
  RpcRequestGuard({
    DateTime Function()? nowProvider,
    Duration rateLimitWindow = const Duration(minutes: 1),
    int maxRequestsPerWindow = 1200,
    Duration replayWindow = const Duration(minutes: 2),
  }) : _nowProvider = nowProvider ?? DateTime.now,
       _rateLimitWindow = rateLimitWindow,
       _maxRequestsPerWindow = maxRequestsPerWindow,
       _replayWindow = replayWindow;

  final DateTime Function() _nowProvider;
  final Duration _rateLimitWindow;
  final int _maxRequestsPerWindow;
  final Duration _replayWindow;
  final Queue<DateTime> _rpcRequestTimeline = Queue<DateTime>();
  final Map<String, DateTime> _recentRpcRequestIds = <String, DateTime>{};

  RpcRequestGuardResult evaluate(RpcRequest request) {
    final now = _nowProvider();
    _evictExpiredFromTimeline(now);
    final limited = _rpcRequestTimeline.length >= _maxRequestsPerWindow;
    if (_maxRequestsPerWindow > 0) {
      // Refusals count too. Only the most recent N attempts can affect
      // admission of the next request, even under sustained overload.
      if (limited) _rpcRequestTimeline.removeFirst();
      _rpcRequestTimeline.addLast(now);
    }
    if (limited) {
      return RpcRequestGuardResult.rateLimited;
    }

    final replayKey = resolveRpcReplayGuardKey(request);
    if (replayKey == null || replayKey.trim().isEmpty) {
      return RpcRequestGuardResult.allow;
    }

    _cleanupReplayCache(now);
    if (_recentRpcRequestIds.containsKey(replayKey)) {
      return RpcRequestGuardResult.replayDetected;
    }

    _recentRpcRequestIds[replayKey] = now;
    return RpcRequestGuardResult.allow;
  }

  /// Delay at the last evaluation, assuming no intervening requests.
  /// The cutoff itself still belongs to the window.
  int? get retryAfterMs {
    if (_rpcRequestTimeline.isEmpty || _rpcRequestTimeline.length < _maxRequestsPerWindow) return null;
    final age = _rpcRequestTimeline.last.difference(_rpcRequestTimeline.first);
    return (_rateLimitWindow - age).inMilliseconds + 1;
  }

  void _evictExpiredFromTimeline(DateTime now) {
    final cutoff = now.subtract(_rateLimitWindow);
    while (_rpcRequestTimeline.isNotEmpty && _rpcRequestTimeline.first.isBefore(cutoff)) {
      _rpcRequestTimeline.removeFirst();
    }
  }

  void _cleanupReplayCache(DateTime now) {
    final cutoff = now.subtract(_replayWindow);
    _recentRpcRequestIds.removeWhere((_, time) => time.isBefore(cutoff));
  }

  /// Clears the replay-detection window.
  ///
  /// Must be called on socket disconnect/reconnect so that legitimate hub
  /// at-least-once retries arriving on a new connection are not blocked by
  /// IDs seen on the previous session. Cross-session double-execution is
  /// prevented by the idempotency cache (`DriftIdempotencyStore`) when
  /// `enableSocketIdempotency` is on.
  void clearReplayCache() {
    _recentRpcRequestIds.clear();
  }
}
