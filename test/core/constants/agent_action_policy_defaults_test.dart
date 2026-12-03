import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/core/constants/agent_action_policy_defaults.dart';

void main() {
  group('AgentActionPolicyDefaults', () {
    setUp(dotenv.clean);
    tearDown(dotenv.clean);

    test('should use conservative defaults when env is unset', () {
      expect(AgentActionPolicyDefaults.maxConcurrentActions, 1);
      expect(AgentActionPolicyDefaults.maxQueuedActions, 100);
      expect(AgentActionPolicyDefaults.defaultQueueTimeout, const Duration(minutes: 5));
      expect(AgentActionPolicyDefaults.defaultMaxRuntime, const Duration(minutes: 30));
      expect(AgentActionPolicyDefaults.maxMaxRuntime, const Duration(hours: 24));
      expect(AgentActionPolicyDefaults.maxMaxRuntimeSeconds, 86400);
      expect(AgentActionPolicyDefaults.maxRetryAttempts, 1);
      expect(AgentActionPolicyDefaults.maxContextBytes, 256 * 1024);
      expect(AgentActionPolicyDefaults.maxCapturedOutputBytes, 64 * 1024);
      expect(AgentActionPolicyDefaults.defaultPreflightValidityDays, 30);
      expect(AgentActionPolicyDefaults.preflightValidityDuration, const Duration(days: 30));
    });

    test('should expose queue limits for capabilities', () {
      final queue = AgentActionPolicyDefaults.defaultQueueLimitsCapability;
      expect(queue['maxConcurrent'], AgentActionPolicyDefaults.maxConcurrentActions);
      expect(queue['maxQueued'], AgentActionPolicyDefaults.maxQueuedActions);
      expect(queue['queueTimeoutMs'], AgentActionPolicyDefaults.defaultQueueTimeoutMs);
    });

    test('runtime env lowers the ceiling without changing the 30 minute default', () {
      dotenv.loadFromString(envString: 'AGENT_ACTION_MAX_RUNTIME_SECONDS=120');

      expect(AgentActionPolicyDefaults.defaultMaxRuntime, const Duration(minutes: 30));
      expect(AgentActionPolicyDefaults.maxMaxRuntime, const Duration(seconds: 120));
    });

    test('rejects a runtime ceiling above 24 hours', () {
      dotenv.loadFromString(envString: 'AGENT_ACTION_MAX_RUNTIME_SECONDS=90000');

      expect(AgentActionPolicyDefaults.maxMaxRuntimeSeconds, 86400);
    });

    test('accepts zero as the configured maximum queued actions', () {
      dotenv.loadFromString(envString: 'AGENT_ACTION_MAX_QUEUED=0');

      expect(AgentActionPolicyDefaults.maxQueuedActions, 0);
    });
  });
}
