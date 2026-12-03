import 'package:plug_agente/application/actions/elevated_action_execution_abort_registry.dart';
import 'package:test/test.dart';

void main() {
  group('ElevatedActionExecutionAbortRegistry', () {
    test('should complete when abort is requested for a registered execution', () async {
      final registry = ElevatedActionExecutionAbortRegistry();
      registry.register('exec-1');

      final aborted = registry.whenAborted('exec-1');
      expect(registry.requestAbort('exec-1'), isTrue);
      await expectLater(aborted, completes);
    });

    test('should return false when abort is requested for unknown execution', () {
      final registry = ElevatedActionExecutionAbortRegistry();
      expect(registry.requestAbort('missing'), isFalse);
    });

    test('should report a registered execution as pending until unregister', () {
      final registry = ElevatedActionExecutionAbortRegistry();
      expect(registry.isPending('exec-1'), isFalse);
      registry.register('exec-1');
      expect(registry.isPending('exec-1'), isTrue);
      expect(registry.hasPendingExecutions, isTrue);
      registry.unregister('exec-1');
      expect(registry.isPending('exec-1'), isFalse);
      expect(registry.hasPendingExecutions, isFalse);
    });
  });
}
