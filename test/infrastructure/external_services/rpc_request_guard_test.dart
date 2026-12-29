import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/domain/protocol/rpc_request.dart';
import 'package:plug_agente/infrastructure/external_services/rpc_request_guard.dart';

void main() {
  group('RpcRequestGuard', () {
    test('default window includes the profile and recovers without clearing replay protection', () {
      var now = DateTime.utc(2026);
      final guard = RpcRequestGuard(nowProvider: () => now);
      const profile = RpcRequest(
        jsonrpc: '2.0',
        id: 'profile',
        method: 'agent.getProfile',
        params: <String, dynamic>{},
      );
      check(guard.evaluate(profile)).equals(RpcRequestGuardResult.allow);
      for (var i = 1; i < 1200; i++) {
        now = now.add(const Duration(milliseconds: 32));
        check(guard.evaluate(_requestWithId('req-$i'))).equals(RpcRequestGuardResult.allow);
      }
      check(guard.evaluate(_requestWithId('blocked'))).equals(RpcRequestGuardResult.rateLimited);
      check(guard.retryAfterMs).equals(21665);
      check(guard.evaluate(_requestWithId('other'))).equals(RpcRequestGuardResult.rateLimited);
      check(guard.retryAfterMs).equals(21697);
      now = now.add(Duration(milliseconds: guard.retryAfterMs!));
      check(guard.evaluate(_requestWithId('fresh'))).equals(RpcRequestGuardResult.allow);
      now = now.add(const Duration(seconds: 40));
      check(guard.evaluate(profile)).equals(RpcRequestGuardResult.replayDetected);
      check(guard.retryAfterMs).equals(null);
    });

    test('bounded history matches the full inclusive window through bursts and fractional milliseconds', () {
      var now = DateTime.utc(2026);
      const window = Duration(seconds: 1);
      const capacity = 5;
      final guard = RpcRequestGuard(nowProvider: () => now, rateLimitWindow: window, maxRequestsPerWindow: capacity);
      final attempts = <DateTime>[];
      for (var i = 0; i < 500; i++) {
        now = now.add(Duration(microseconds: i % 37 == 0 ? 1000000 : (i * 997) % 81000));
        attempts.removeWhere((time) => time.isBefore(now.subtract(window)));
        final limited = attempts.length >= capacity;
        attempts.add(now);
        final result = guard.evaluate(_requestWithId('unique-$i'));
        check(result).equals(limited ? RpcRequestGuardResult.rateLimited : RpcRequestGuardResult.allow);
        if (limited) {
          final wait = guard.retryAfterMs!;
          final expiry = attempts[attempts.length - capacity].add(window);
          check(now.add(Duration(milliseconds: wait)).isAfter(expiry)).equals(true);
          check(now.add(Duration(milliseconds: wait - 1)).isAfter(expiry)).equals(false);
        }
      }
    });

    test('clearing replay IDs does not reset the inclusive window', () {
      var now = DateTime.utc(2026);
      final guard = RpcRequestGuard(nowProvider: () => now, maxRequestsPerWindow: 2);
      guard.evaluate(_requestWithId('one'));
      guard.evaluate(_requestWithId('two'));
      guard.clearReplayCache();
      now = now.add(const Duration(minutes: 1));
      check(guard.evaluate(_requestWithId('three'))).equals(RpcRequestGuardResult.rateLimited);
      check(guard.retryAfterMs).equals(1);
      now = now.add(const Duration(milliseconds: 1));
      check(guard.evaluate(_requestWithId('four'))).equals(RpcRequestGuardResult.allow);
    });

    test('should allow distinct requests inside limit', () {
      final guard = RpcRequestGuard(
        maxRequestsPerWindow: 5,
      );

      final firstResult = guard.evaluate(_requestWithId('req-1'));
      final secondResult = guard.evaluate(_requestWithId('req-2'));

      check(firstResult).equals(RpcRequestGuardResult.allow);
      check(secondResult).equals(RpcRequestGuardResult.allow);
    });

    test('should detect replay when request id repeats in window', () {
      final now = DateTime.utc(2026, 3, 12, 10);
      final guard = RpcRequestGuard(
        nowProvider: () => now,
      );

      final firstResult = guard.evaluate(_requestWithId('same-id'));
      final replayResult = guard.evaluate(_requestWithId('same-id'));

      check(firstResult).equals(RpcRequestGuardResult.allow);
      check(replayResult).equals(RpcRequestGuardResult.replayDetected);
    });

    test('should allow same id again after replay window expires', () {
      var now = DateTime.utc(2026, 3, 12, 10);
      final guard = RpcRequestGuard(
        nowProvider: () => now,
        replayWindow: const Duration(seconds: 30),
      );

      final firstResult = guard.evaluate(_requestWithId('same-id'));
      now = now.add(const Duration(seconds: 31));
      final secondResult = guard.evaluate(_requestWithId('same-id'));

      check(firstResult).equals(RpcRequestGuardResult.allow);
      check(secondResult).equals(RpcRequestGuardResult.allow);
    });

    test('should apply rate limit before replay detection', () {
      final now = DateTime.utc(2026, 3, 12, 10);
      final guard = RpcRequestGuard(
        nowProvider: () => now,
        maxRequestsPerWindow: 2,
      );

      final firstResult = guard.evaluate(_requestWithId('r-1'));
      final secondResult = guard.evaluate(_requestWithId('r-2'));
      final thirdResult = guard.evaluate(_requestWithId('r-2'));

      check(firstResult).equals(RpcRequestGuardResult.allow);
      check(secondResult).equals(RpcRequestGuardResult.allow);
      check(thirdResult).equals(RpcRequestGuardResult.rateLimited);
    });

    test('should stop rate limiting after window expires', () {
      var now = DateTime.utc(2026, 3, 12, 10);
      final guard = RpcRequestGuard(
        nowProvider: () => now,
        maxRequestsPerWindow: 2,
        rateLimitWindow: const Duration(seconds: 10),
      );

      guard.evaluate(_requestWithId('r-1'));
      guard.evaluate(_requestWithId('r-2'));
      final limitedResult = guard.evaluate(_requestWithId('r-3'));

      now = now.add(const Duration(seconds: 11));
      final recoveredResult = guard.evaluate(_requestWithId('r-4'));

      check(limitedResult).equals(RpcRequestGuardResult.rateLimited);
      check(recoveredResult).equals(RpcRequestGuardResult.allow);
    });
  });
}

RpcRequest _requestWithId(String id) {
  return RpcRequest(
    jsonrpc: '2.0',
    method: 'sql.query',
    id: id,
    params: const <String, dynamic>{},
  );
}
