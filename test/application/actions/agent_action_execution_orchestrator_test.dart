import 'package:plug_agente/application/actions/agent_action_execution_gate_chain.dart';
import 'package:plug_agente/application/actions/agent_action_execution_orchestrator.dart';
import 'package:plug_agente/application/actions/agent_action_prepared_execution_cache.dart';
import 'package:plug_agente/domain/actions/action_io_session_reference.dart';
import 'package:plug_agente/infrastructure/actions/agent_action_prepare_execution_resolver.dart';

import '../../helpers/agent_action_use_case_test_support.dart';

void main() {
  late FakeAgentActionRepository repository;

  setUp(() {
    setUpAgentActionUseCaseTests();
    repository = agentActionUseCaseTestRepository;
  });

  group('AgentActionExecutionOrchestrator', () {
    group('guarded admission', () {
      late ControlledAgentActionLocalRunner runner;
      late AgentActionExecutionOrchestrator orchestrator;
      late AgentActionDefinition approved;

      AgentActionDefinition withDigest(String name, {AgentActionState state = AgentActionState.active}) {
        final definition = AgentActionDefinition(
          id: 'action',
          name: name,
          state: state,
          config: const CommandLineActionConfig(command: 'dir'),
        );
        return definition.copyWith(
          definitionSnapshotHash: const AgentActionDefinitionSnapshotter().snapshotHash(definition),
        );
      }

      AgentActionGatedExecutionContext context(AgentActionDefinition definition) =>
          AgentActionGatedExecutionContext(definition: definition, runner: runner);

      AgentActionExecutionRequest request(AgentActionDefinition definition) => AgentActionExecutionRequest(
        actionId: definition.id,
        source: AgentActionRequestSource.remoteHub,
        idempotencyKey: 'same-key',
        expectedDefinitionHash: definition.definitionSnapshotHash!.substring(7),
      );

      (Type, Object?, Object?) expectMismatch(Object? error) {
        expect(error, isA<ActionFailure>());
        final failure = error! as ActionFailure;
        expect(failure, isA<ActionValidationFailure>());
        final reason = failure.context['reason'];
        final retryable = failure.context['retryable'];
        expect(reason, 'ACTION_DEFINITION_MISMATCH');
        expect(retryable, isFalse);
        return (failure.runtimeType, reason, retryable);
      }

      setUp(() {
        approved = withDigest('Approved');
        repository.definitions[approved.id] = approved;
        runner = ControlledAgentActionLocalRunner();
        orchestrator = AgentActionExecutionOrchestrator(repository, const Uuid());
      });

      test('a removed definition prevents queued work from reaching the runner', () async {
        repository.definitions.remove(approved.id);
        final result = await orchestrator.run(gatedContext: context(approved), request: request(approved));
        final error = result.exceptionOrNull()! as ActionNotFoundFailure;
        expect(error.context['action_id'], approved.id);
        expect(runner.startedCount, 0);
        expect(repository.savedExecutions.first.status, AgentActionExecutionStatus.queued);
        expect(repository.savedExecutions.last.failureCode, error.code);
      });

      void completeRunner() {
        runner.completions.single.complete(
          Success(
            AgentActionProcessResult(
              status: AgentActionExecutionStatus.succeeded,
              exitCode: 0,
              pid: 1234,
              processStartedAt: DateTime.utc(2026),
              finishedAt: DateTime.utc(2026, 1, 1, 0, 1),
              stdout: AgentActionCapturedOutput.disabled,
              stderr: AgentActionCapturedOutput.disabled,
              redactionApplied: true,
            ),
          ),
        );
      }

      Future<void> expectBlockedBeforeStart(AgentActionDefinition queued, {AgentActionDefinition? approval}) async {
        final execution = orchestrator.run(gatedContext: context(queued), request: request(approval ?? approved));
        await Future.any<void>([waitForRunnerStarts(runner, 1), execution.then<void>((_) {})]);
        // Drain an unexpected launch so the assertion can report the admission error.
        if (runner.startedCount > 0) completeRunner();
        final result = await execution;
        expect(runner.startedCount, 0);
        expectMismatch(result.exceptionOrNull());
        expect(repository.savedExecutions.last.failureCode, 'ACTION_VALIDATION_ERROR');
      }

      for (final change in ['disabled', 'elevated', 'replaced digest', 'stale queue snapshot']) {
        test('blocks guarded execution before starting the runner after a change to $change', () async {
          repository.definitions[approved.id] = switch (change) {
            'disabled' => approved.copyWith(state: AgentActionState.disabled),
            'elevated' => approved.copyWith(
              policies: approved.policies.copyWith(elevated: const AgentActionElevatedPolicy(runElevated: true)),
            ),
            'replaced digest' => approved.copyWith(definitionSnapshotHash: 'sha256:${'b' * 64}'),
            _ => approved,
          };
          final queued = change == 'stale queue snapshot' ? approved.copyWith(name: 'Stale') : approved;
          await expectBlockedBeforeStart(queued);
        });
      }

      test('refuses stale approval when the configuration changes before leaving the queue', () async {
        repository.definitions[approved.id] = approved.copyWith(name: 'Edited after approval');
        await expectBlockedBeforeStart(approved);
        expect(repository.savedExecutions.first.status, AgentActionExecutionStatus.queued);
      });

      test('guarded execution stops after one failure even when remote retry is enabled', () async {
        final configured = approved.copyWith(
          policies: const AgentActionDefinitionPolicies(
            retry: AgentActionRetryPolicy(maxAttempts: 2, allowRemote: true),
          ),
        );
        final definition = configured.copyWith(
          definitionSnapshotHash: const AgentActionDefinitionSnapshotter().snapshotHash(configured),
        );
        repository.definitions[definition.id] = definition;
        final process = RetryThenSucceedAgentActionLocalRunner();
        final result = await orchestrator.run(
          gatedContext: AgentActionGatedExecutionContext(definition: definition, runner: process),
          request: request(definition),
        );
        expect(process.callCount, 1);
        expect(result.getOrThrow().status, AgentActionExecutionStatus.failed);
        expect(repository.savedExecutions.last.exitCode, 1);
      });

      AgentActionExecution localReceipt() => AgentActionExecution(
        id: 'local',
        actionId: approved.id,
        actionType: approved.type,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime.utc(2026),
        source: AgentActionRequestSource.localUi,
        idempotencyKey: request(approved).idempotencyKey,
        definitionSnapshotHash: approved.definitionSnapshotHash,
      );

      test(
        'a failed lookup releases the key without allowing a recovered local receipt to authorize remote replay',
        () async {
          final store = _RecoveringHistory();
          final execution = AgentActionExecutionOrchestrator(store, const Uuid());
          final results = await Future.wait([
            execution.run(gatedContext: context(approved), request: request(approved)),
            execution.run(gatedContext: context(approved), request: request(approved)),
          ]);
          final lookupErrors = <Exception?>[];
          for (final result in results) {
            final error = result.exceptionOrNull();
            expect(error, same(store.failure));
            lookupErrors.add(error);
          }
          expect(store.lookups, 1);
          expect(runner.startedCount, 0);
          expect(store.savedExecutions, isEmpty);
          final writesAfterFailure = store.savedExecutions.toList();
          // A later lookup finds the original local receipt under the same key.
          store.executions['local'] = localReceipt();
          store.available = true;
          final local = AgentActionExecutionRequest(
            actionId: approved.id,
            source: AgentActionRequestSource.localUi,
            idempotencyKey: request(approved).idempotencyKey,
          );
          final (first, duplicate, remote) = await (
            execution.run(gatedContext: context(approved), request: local),
            execution.run(gatedContext: context(approved), request: local),
            execution.run(gatedContext: context(approved), request: request(approved)),
          ).wait;
          final firstId = first.getOrThrow().id;
          final duplicateId = duplicate.getOrThrow().id;
          expect(firstId, 'local');
          expect(duplicateId, 'local');
          final inFlightRefusal = expectMismatch(remote.exceptionOrNull());
          expect(store.lookups, 2);
          final persisted = await execution.validateRemoteAdmission(
            gatedContext: context(approved),
            request: request(approved),
          );
          final storedRefusal = expectMismatch(persisted.exceptionOrNull());
          expect(runner.startedCount, 0);
          expect(store.savedExecutions, writesAfterFailure);
          expect(store.lookups, 3);
          final history = (await store.listExecutions(idempotencyKey: local.idempotencyKey)).getOrThrow();
          expect(history.map((row) => row.id).toSet(), {firstId, duplicateId});
          expect(history.map((row) => row.status), [AgentActionExecutionStatus.succeeded]);
          expect(store.savedExecutions, isEmpty);
          expect(inFlightRefusal, storedRefusal);
          expect(lookupErrors.last, same(lookupErrors.first));

          // Both replay paths can agree on the wrong policy. Check a fresh admission
          // against a changed definition, independently of the receipt store.
          final gate = AgentActionExecutionGateChain(
            repository: repository,
            runnerRegistry: AgentActionLocalRunnerRegistry([runner]),
          );
          final changed = await gate.evaluate(request: request(withDigest('Changed')));
          final refusal = changed.exceptionOrNull();
          expect(refusal, isA<ActionValidationFailure>());
          final policy = refusal! as ActionValidationFailure;
          expect(inFlightRefusal.$2, policy.context['reason']);
          expect(inFlightRefusal.$3, policy.isRecoverable);
        },
      );

      test('a matching key and snapshot from a local run cannot satisfy remote admission', () async {
        repository.executions['local'] = localReceipt();
        final result = await orchestrator.run(gatedContext: context(approved), request: request(approved));
        expectMismatch(result.exceptionOrNull());
        expect(runner.startedCount, 0);
        expect(repository.savedExecutions, isEmpty);
      });

      Future<void> expectRunnerStarted(Future<Result<AgentActionExecution>> execution) async {
        await Future.any<void>([waitForRunnerStarts(runner, 1), execution.then<void>((_) {})]);
        expect(runner.startedCount, 1, reason: 'The approved action must reach the runner before finishing.');
      }

      test('[fault injection] rejects an inconsistent action ID while waiting for an in-flight receipt', () async {
        final first = orchestrator.run(gatedContext: context(approved), request: request(approved));
        await expectRunnerStarted(first);
        final matching = orchestrator.run(gatedContext: context(approved), request: request(approved));
        // Simulate a stale caller context. Keep the request, key and digest identical.
        final stale = orchestrator.run(
          gatedContext: context(approved.copyWith(id: 'other')),
          request: request(approved),
        );
        completeRunner();
        final (executed, replay, mismatch) = await (first, matching, stale).wait;
        final original = executed.getOrThrow();
        expect(replay.isSuccess(), isTrue);
        expect(replay.getOrThrow().id, original.id);
        expectMismatch(mismatch.exceptionOrNull());
        expect(runner.startedCount, 1);
        expect(repository.executions.keys, [original.id]);
      });

      test('[fault injection] rejects a history response for another action with the same key and digest', () async {
        AgentActionExecution receipt(String actionId) => AgentActionExecution(
          id: 'receipt',
          actionId: actionId,
          actionType: approved.type,
          status: AgentActionExecutionStatus.succeeded,
          requestedAt: DateTime.utc(2026),
          source: AgentActionRequestSource.remoteHub,
          idempotencyKey: request(approved).idempotencyKey,
          definitionSnapshotHash: approved.definitionSnapshotHash,
        );
        for (final id in [approved.id, 'other']) {
          final store = _FixedHistory(receipt(id));
          final execution = AgentActionExecutionOrchestrator(store, const Uuid());
          final result = await execution.run(gatedContext: context(approved), request: request(approved));
          expect(store.requestedAction, approved.id);
          if (id == approved.id) {
            expect(result.isSuccess(), isTrue);
            expect(result.getOrThrow().id, store.receipt.id);
          } else {
            expectMismatch(result.exceptionOrNull());
          }
          expect(store.savedExecutions, isEmpty);
          expect(runner.startedCount, 0);
        }
      });

      test('[fault injection] a disabled definition cannot launch even with a matching queued digest', () async {
        // Simulate a broken admission gate passing a disabled definition to the queue.
        final disabled = withDigest(approved.name, state: AgentActionState.disabled);
        repository.definitions[approved.id] = disabled;
        await expectBlockedBeforeStart(disabled, approval: disabled);

        repository.definitions[approved.id] = approved;
        final valid = orchestrator.run(
          gatedContext: context(approved),
          request: request(approved).copyWith(idempotencyKey: 'active'),
        );
        await expectRunnerStarted(valid);
        completeRunner();
        expect((await valid).isSuccess(), isTrue);
      });

      test('a reserved guarded key signals replay before the first receipt is visible', () async {
        final first = orchestrator.run(gatedContext: context(approved), request: request(approved));
        // Validate in the same turn, while the initial history lookup is still pending.
        final validation = orchestrator.validateRemoteAdmission(
          gatedContext: context(approved),
          request: request(approved),
        );
        await expectRunnerStarted(first);
        completeRunner();
        final (saved, check) = await (first, validation).wait;
        expect(saved.isSuccess(), isTrue);
        expect(check.isSuccess(), isTrue);
        final summary = check.getOrThrow();
        expect(summary.wouldReplayExistingExecution, isTrue);
        expect(summary.existingExecutionId, isNull);
        expect(runner.startedCount, 1);
      });

      test('a pending local execution cannot satisfy a concurrent guarded remote request', () async {
        final local = orchestrator.run(
          gatedContext: context(approved),
          request: const AgentActionExecutionRequest(
            actionId: 'action',
            source: AgentActionRequestSource.localUi,
            idempotencyKey: 'same-key',
          ),
        );
        final remote = orchestrator.run(
          gatedContext: context(approved),
          request: request(approved).copyWith(returnWhenQueued: true),
        );
        await expectRunnerStarted(local);
        completeRunner();
        expect((await local).getOrThrow().source, AgentActionRequestSource.localUi);
        expectMismatch((await remote).exceptionOrNull());
        expect(runner.startedCount, 1);
      });

      test('never returns another revision from persisted or in-flight replay', () async {
        final first = orchestrator.run(gatedContext: context(approved), request: request(approved));
        await expectRunnerStarted(first);
        final sameRevision = orchestrator.run(gatedContext: context(approved), request: request(approved));
        final revised = withDigest('New approval');
        repository.definitions[approved.id] = revised;
        final persisted = await orchestrator.validateRemoteAdmission(
          gatedContext: context(revised),
          request: request(revised),
        );
        final replay = orchestrator.run(gatedContext: context(revised), request: request(revised));
        completeRunner();
        final (original, matching, stale) = await (first, sameRevision, replay).wait;
        expectMismatch(persisted.exceptionOrNull());
        final completed = original.getOrThrow();
        expect(completed.definitionSnapshotHash, approved.definitionSnapshotHash);
        expect(matching.isSuccess(), isTrue);
        expect(matching.getOrThrow().id, completed.id);
        expectMismatch(stale.exceptionOrNull());
        expect(runner.startedCount, 1);
        expect(repository.executions, hasLength(1));
      });
    });

    test('faithful session cannot fall through legacy replay or text runner', () async {
      final runner = ControlledAgentActionLocalRunner();
      final orchestrator = AgentActionExecutionOrchestrator(repository, const Uuid());
      final result = await orchestrator.run(
        gatedContext: AgentActionGatedExecutionContext(
          definition: const AgentActionDefinition(
            id: 'action',
            name: 'Action',
            state: AgentActionState.active,
            config: ExecutableActionConfig(executablePath: AgentActionPathReference(originalPath: r'C:\fixture.exe')),
          ),
          runner: runner,
        ),
        request: const AgentActionExecutionRequest(
          actionId: 'action',
          source: AgentActionRequestSource.remoteHub,
          idempotencyKey: 'key',
          ioSession: ActionIoSessionReference(
            executionId: 'execution',
            installationId: 'installation',
            agentId: 'agent',
            clientId: 'client',
            actionId: 'action',
          ),
        ),
      );
      expect((result.exceptionOrNull()! as ActionFailure).code, 'ACTION_IO_EXECUTOR_UNAVAILABLE');
      expect(runner.startedCount, 0);
      expect(repository.savedExecutions, isEmpty);
    });
    test('should reuse persisted execution by idempotency key without starting runner', () async {
      repository.definitions['action-1'] = const AgentActionDefinition(
        id: 'action-1',
        name: 'Run command',
        state: AgentActionState.active,
        config: CommandLineActionConfig(command: 'dir'),
      );
      repository.executions['execution-1'] = AgentActionExecution(
        id: 'execution-1',
        actionId: 'action-1',
        actionType: AgentActionType.commandLine,
        status: AgentActionExecutionStatus.succeeded,
        requestedAt: DateTime(2026, 5, 15, 9),
        source: AgentActionRequestSource.localUi,
        idempotencyKey: 'persisted-key',
        finishedAt: DateTime(2026, 5, 15, 9, 1),
      );
      final runner = ControlledAgentActionLocalRunner();
      final orchestrator = AgentActionExecutionOrchestrator(
        repository,
        const Uuid(),
      );

      final result = await orchestrator.run(
        gatedContext: AgentActionGatedExecutionContext(
          definition: repository.definitions['action-1']!,
          runner: runner,
        ),
        request: const AgentActionExecutionRequest(
          actionId: 'action-1',
          source: AgentActionRequestSource.localUi,
          idempotencyKey: 'persisted-key',
        ),
      );

      expect(result.isSuccess(), isTrue);
      expect(result.getOrThrow().id, 'execution-1');
      expect(runner.startedCount, 0);
      expect(repository.savedExecutions, isEmpty);
    });

    test('should report wouldReplay on validateRemoteAdmission for in-flight idempotency key', () async {
      repository.definitions['action-1'] = AgentActionDefinition(
        id: 'action-1',
        name: 'Run command',
        state: AgentActionState.active,
        config: const CommandLineActionConfig(command: 'dir'),
        definitionSnapshotHash: 'snap-in-flight',
        policies: AgentActionDefinitionPolicies(
          remote: AgentActionRemotePolicy(
            isEnabled: true,
            approvedAt: DateTime(2026, 5, 15, 8),
          ),
        ),
      );
      final runner = ControlledAgentActionLocalRunner();
      final orchestrator = AgentActionExecutionOrchestrator(
        repository,
        const Uuid(),
        now: () => DateTime(2026, 5, 15, 9),
      );
      const request = AgentActionExecutionRequest(
        actionId: 'action-1',
        source: AgentActionRequestSource.remoteHub,
        idempotencyKey: 'idem-in-flight',
        returnWhenQueued: true,
      );
      final gatedContext = AgentActionGatedExecutionContext(
        definition: repository.definitions['action-1']!,
        runner: runner,
      );

      await orchestrator.run(
        gatedContext: gatedContext,
        request: request,
      );
      await waitForRunnerStarts(runner, 1);

      final validateResult = await orchestrator.validateRemoteAdmission(
        gatedContext: gatedContext,
        request: request,
      );

      expect(validateResult.isSuccess(), isTrue);
      final summary = validateResult.getOrThrow();
      expect(summary.wouldReplayExistingExecution, isTrue);
      expect(summary.existingExecutionId, isNull);
      expect(summary.definitionSnapshotHash, 'snap-in-flight');

      runner.completions.first.complete(
        Success(
          AgentActionProcessResult(
            status: AgentActionExecutionStatus.succeeded,
            pid: 1234,
            exitCode: 0,
            processStartedAt: DateTime(2026, 5, 15, 10),
            finishedAt: DateTime(2026, 5, 15, 10, 1),
            stdout: AgentActionCapturedOutput.disabled,
            stderr: AgentActionCapturedOutput.disabled,
            redactionApplied: true,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
    });

    test('should cache prepareExecution between validateRemoteAdmission and run for Hub requests', () async {
      final adapter = _CountingCommandLineActionAdapter();
      final runner = _PrepareAwareTestRunner(adapter: adapter);
      final cache = AgentActionPreparedExecutionCache();
      final gateChain = AgentActionExecutionGateChain(
        repository: repository,
        runnerRegistry: AgentActionLocalRunnerRegistry([runner]),
      );
      final orchestrator = AgentActionExecutionOrchestrator(
        repository,
        const Uuid(),
        preparedExecutionCache: cache,
        now: () => DateTime(2026, 5, 15, 9),
      );
      repository.definitions['action-1'] = AgentActionDefinition(
        id: 'action-1',
        name: 'Run command',
        state: AgentActionState.active,
        config: const CommandLineActionConfig(command: 'dir'),
        definitionSnapshotHash: 'snap-prepare-cache',
        policies: AgentActionDefinitionPolicies(
          remote: AgentActionRemotePolicy(
            isEnabled: true,
            approvedAt: DateTime(2026, 5, 15, 8),
          ),
        ),
      );
      const request = AgentActionExecutionRequest(
        actionId: 'action-1',
        source: AgentActionRequestSource.remoteHub,
        idempotencyKey: 'idem-prepare-cache',
      );
      final gatedContext = AgentActionGatedExecutionContext(
        definition: repository.definitions['action-1']!,
        runner: runner,
      );
      final adapterRegistry = AgentActionAdapterRegistry([adapter]);

      final validateResult = await orchestrator.validateRemoteAdmission(
        gatedContext: gatedContext,
        request: request,
        adapterPrepareCheck:
            ({
              required definition,
              required request,
            }) {
              return gateChain.evaluateAdapterPrepare(
                definition: definition,
                request: request,
                adapterRegistry: adapterRegistry,
              );
            },
      );

      expect(validateResult.isSuccess(), isTrue);
      expect(adapter.prepareCallCount, 1);

      final runResult = await orchestrator.run(
        gatedContext: gatedContext,
        request: request,
      );

      expect(runResult.isSuccess(), isTrue);
      expect(adapter.prepareCallCount, 1);
      expect(runner.resolvedPreparedCount, 1);
    });

    test('should miss prepare cache when definition snapshot hash changes before run', () async {
      final adapter = _CountingCommandLineActionAdapter();
      final runner = _PrepareAwareTestRunner(adapter: adapter);
      final cache = AgentActionPreparedExecutionCache();
      final gateChain = AgentActionExecutionGateChain(
        repository: repository,
        runnerRegistry: AgentActionLocalRunnerRegistry([runner]),
      );
      final orchestrator = AgentActionExecutionOrchestrator(
        repository,
        const Uuid(),
        preparedExecutionCache: cache,
        now: () => DateTime(2026, 5, 15, 9),
      );
      var definition = AgentActionDefinition(
        id: 'action-1',
        name: 'Run command',
        state: AgentActionState.active,
        config: const CommandLineActionConfig(command: 'dir'),
        definitionSnapshotHash: 'snap-before',
        policies: AgentActionDefinitionPolicies(
          remote: AgentActionRemotePolicy(
            isEnabled: true,
            approvedAt: DateTime(2026, 5, 15, 8),
          ),
        ),
      );
      repository.definitions['action-1'] = definition;
      const request = AgentActionExecutionRequest(
        actionId: 'action-1',
        source: AgentActionRequestSource.remoteHub,
        idempotencyKey: 'idem-stale-snapshot',
      );
      final adapterRegistry = AgentActionAdapterRegistry([adapter]);
      Future<Result<AgentActionPreparedExecution>> prepareCheck({
        required AgentActionDefinition definition,
        required AgentActionExecutionRequest request,
      }) {
        return gateChain.evaluateAdapterPrepare(
          definition: definition,
          request: request,
          adapterRegistry: adapterRegistry,
        );
      }

      await orchestrator.validateRemoteAdmission(
        gatedContext: AgentActionGatedExecutionContext(definition: definition, runner: runner),
        request: request,
        adapterPrepareCheck: prepareCheck,
      );
      expect(adapter.prepareCallCount, 1);

      definition = definition.copyWith(definitionSnapshotHash: 'snap-after');
      repository.definitions['action-1'] = definition;

      final runResult = await orchestrator.run(
        gatedContext: AgentActionGatedExecutionContext(definition: definition, runner: runner),
        request: request,
      );

      expect(runResult.isSuccess(), isTrue);
      expect(adapter.prepareCallCount, 2);
    });

    test('should expire prepare cache after ttl before run', () async {
      final adapter = _CountingCommandLineActionAdapter();
      final runner = _PrepareAwareTestRunner(adapter: adapter);
      var now = DateTime(2026, 5, 15, 9);
      final cache = AgentActionPreparedExecutionCache(
        ttl: const Duration(seconds: 30),
        now: () => now,
      );
      final gateChain = AgentActionExecutionGateChain(
        repository: repository,
        runnerRegistry: AgentActionLocalRunnerRegistry([runner]),
      );
      final orchestrator = AgentActionExecutionOrchestrator(
        repository,
        const Uuid(),
        preparedExecutionCache: cache,
        now: () => now,
      );
      repository.definitions['action-1'] = AgentActionDefinition(
        id: 'action-1',
        name: 'Run command',
        state: AgentActionState.active,
        config: const CommandLineActionConfig(command: 'dir'),
        definitionSnapshotHash: 'snap-ttl',
        policies: AgentActionDefinitionPolicies(
          remote: AgentActionRemotePolicy(
            isEnabled: true,
            approvedAt: DateTime(2026, 5, 15, 8),
          ),
        ),
      );
      const request = AgentActionExecutionRequest(
        actionId: 'action-1',
        source: AgentActionRequestSource.remoteHub,
        idempotencyKey: 'idem-ttl',
      );
      final gatedContext = AgentActionGatedExecutionContext(
        definition: repository.definitions['action-1']!,
        runner: runner,
      );
      final adapterRegistry = AgentActionAdapterRegistry([adapter]);

      await orchestrator.validateRemoteAdmission(
        gatedContext: gatedContext,
        request: request,
        adapterPrepareCheck:
            ({
              required definition,
              required request,
            }) {
              return gateChain.evaluateAdapterPrepare(
                definition: definition,
                request: request,
                adapterRegistry: adapterRegistry,
              );
            },
      );
      expect(adapter.prepareCallCount, 1);

      now = now.add(const Duration(minutes: 3));

      final runResult = await orchestrator.run(
        gatedContext: gatedContext,
        request: request,
      );

      expect(runResult.isSuccess(), isTrue);
      expect(adapter.prepareCallCount, 2);
    });

    test(
      'should block dequeued execution when runtime guard transitions to draining after enqueue',
      () async {
        repository.definitions['action-1'] = const AgentActionDefinition(
          id: 'action-1',
          name: 'Run command',
          state: AgentActionState.active,
          config: CommandLineActionConfig(command: 'dir'),
        );
        final runner = ControlledAgentActionLocalRunner();
        final runtimeStateGuard = AgentActionRuntimeStateGuard();
        final orchestrator = AgentActionExecutionOrchestrator(
          repository,
          const Uuid(),
          runtimeStateGuard: runtimeStateGuard,
          now: () => DateTime(2026, 5, 15, 9),
        );
        final gatedContext = AgentActionGatedExecutionContext(
          definition: repository.definitions['action-1']!,
          runner: runner,
        );
        const blockingRequest = AgentActionExecutionRequest(
          actionId: 'action-1',
          source: AgentActionRequestSource.remoteHub,
          idempotencyKey: 'blocking-key',
        );
        const queuedRequest = AgentActionExecutionRequest(
          actionId: 'action-1',
          source: AgentActionRequestSource.remoteHub,
          idempotencyKey: 'queued-key',
          returnWhenQueued: true,
        );

        final blockingRun = orchestrator.run(
          gatedContext: gatedContext,
          request: blockingRequest,
        );
        await waitForRunnerStarts(runner, 1);

        final queuedRun = await orchestrator.run(
          gatedContext: gatedContext,
          request: queuedRequest,
        );
        expect(queuedRun.isSuccess(), isTrue);
        expect(queuedRun.getOrThrow().status, AgentActionExecutionStatus.queued);

        runtimeStateGuard.markDraining(reason: 'shutdown');

        runner.completions.first.complete(
          Success(
            AgentActionProcessResult(
              status: AgentActionExecutionStatus.succeeded,
              pid: 1234,
              exitCode: 0,
              processStartedAt: DateTime(2026, 5, 15, 10),
              finishedAt: DateTime(2026, 5, 15, 10, 1),
              stdout: AgentActionCapturedOutput.disabled,
              stderr: AgentActionCapturedOutput.disabled,
              redactionApplied: true,
            ),
          ),
        );

        final blockingResult = await blockingRun;
        expect(blockingResult.isSuccess(), isTrue);

        final queuedResult = await orchestrator.run(
          gatedContext: gatedContext,
          request: const AgentActionExecutionRequest(
            actionId: 'action-1',
            source: AgentActionRequestSource.remoteHub,
            idempotencyKey: 'queued-key',
          ),
        );
        expect(queuedResult.isError(), isTrue);
        final failure = queuedResult.exceptionOrNull()! as ActionAuthorizationFailure;
        expect(failure.code, AgentActionFailureCode.subsystemDraining);
        expect(failure.context['reason'], AgentActionRuntimeStateConstants.agentActionsDrainingReason);
        expect(runner.startedCount, 1);

        final rejectedExecution = repository.savedExecutions.lastWhere(
          (execution) => execution.idempotencyKey == 'queued-key',
        );
        expect(rejectedExecution.status, AgentActionExecutionStatus.failed);
        expect(rejectedExecution.failureCode, AgentActionFailureCode.subsystemDraining);
      },
    );

    test('maps queueDisposed enqueue failure to cancelled execution status', () async {
      repository.definitions['action-1'] = const AgentActionDefinition(
        id: 'action-1',
        name: 'Run command',
        state: AgentActionState.active,
        config: CommandLineActionConfig(command: 'dir'),
      );
      final disposedQueue = ActionExecutionQueue();
      await disposedQueue.disposeGracefully();
      final runner = ControlledAgentActionLocalRunner();
      final orchestrator = AgentActionExecutionOrchestrator(
        repository,
        const Uuid(),
        executionQueue: disposedQueue,
        now: () => DateTime(2026, 5, 15, 9),
      );

      final result = await orchestrator.run(
        gatedContext: AgentActionGatedExecutionContext(
          definition: repository.definitions['action-1']!,
          runner: runner,
        ),
        request: const AgentActionExecutionRequest(
          actionId: 'action-1',
          source: AgentActionRequestSource.localUi,
        ),
      );

      expect(result.isError(), isTrue);
      expect(
        (result.exceptionOrNull()! as ActionFailure).code,
        AgentActionFailureCode.queueDisposed,
      );
      expect(repository.savedExecutions, isNotEmpty);
      expect(repository.savedExecutions.last.status, AgentActionExecutionStatus.cancelled);
      expect(
        repository.savedExecutions.last.failureCode,
        AgentActionFailureCode.queueDisposed,
      );
      expect(runner.startedCount, 0);
    });
  });
}

class _FixedHistory extends FakeAgentActionRepository {
  _FixedHistory(this.receipt);
  final AgentActionExecution receipt;
  String? requestedAction;

  @override
  Future<Result<List<AgentActionExecution>>> listExecutions({
    String? actionId,
    String? idempotencyKey,
    Set<AgentActionExecutionStatus>? statuses,
    DateTime? requestedAfter,
    int? limit,
  }) async {
    requestedAction = actionId;
    return Success([receipt]);
  }
}

class _RecoveringHistory extends FakeAgentActionRepository {
  final failure = ActionRuntimeFailure('History unavailable');
  int lookups = 0;
  bool available = false;

  @override
  Future<Result<List<AgentActionExecution>>> listExecutions({
    String? actionId,
    String? idempotencyKey,
    Set<AgentActionExecutionStatus>? statuses,
    DateTime? requestedAfter,
    int? limit,
  }) async {
    lookups++;
    if (!available) return Failure(failure);
    return super.listExecutions(
      actionId: actionId,
      idempotencyKey: idempotencyKey,
      statuses: statuses,
      requestedAfter: requestedAfter,
      limit: limit,
    );
  }
}

class _CountingCommandLineActionAdapter implements AgentActionAdapter {
  int prepareCallCount = 0;

  @override
  AgentActionType get type => AgentActionType.commandLine;

  @override
  Future<Result<AgentActionPreflight>> validateDefinition(
    AgentActionDefinition definition,
  ) async {
    return Success(
      AgentActionPreflight(
        actionType: type,
        canRun: definition.canRun,
      ),
    );
  }

  @override
  Future<Result<AgentActionPreparedExecution>> prepareExecution({
    required AgentActionDefinition definition,
    required AgentActionExecutionRequest request,
  }) async {
    prepareCallCount++;
    return Success(
      AgentActionPreparedExecution(
        actionType: type,
        redactedCommandPreview: 'cmd.exe /C ***',
        contextHash: 'ctx-hash-$prepareCallCount',
      ),
    );
  }

  @override
  Future<Result<AgentActionDefinition>> normalizeDefinition(
    AgentActionDefinition definition,
  ) async {
    return Success(definition);
  }
}

class _PrepareAwareTestRunner implements AgentActionLocalRunner {
  _PrepareAwareTestRunner({required this.adapter});

  final _CountingCommandLineActionAdapter adapter;
  int resolvedPreparedCount = 0;

  @override
  AgentActionType get type => AgentActionType.commandLine;

  @override
  Future<Result<AgentActionProcessResult>> run({
    required String executionId,
    required AgentActionDefinition definition,
    required AgentActionExecutionRequest request,
  }) async {
    final preparedResult = await resolvePreparedExecution(
      adapter: adapter,
      definition: definition,
      request: request,
    );
    if (preparedResult.isError()) {
      return Failure(preparedResult.exceptionOrNull()!);
    }
    resolvedPreparedCount++;

    return Success(
      AgentActionProcessResult(
        status: AgentActionExecutionStatus.succeeded,
        pid: 1234,
        exitCode: 0,
        processStartedAt: DateTime(2026, 5, 15, 10),
        finishedAt: DateTime(2026, 5, 15, 10, 1),
        stdout: AgentActionCapturedOutput.disabled,
        stderr: AgentActionCapturedOutput.disabled,
        redactionApplied: true,
        contextHash: preparedResult.getOrThrow().contextHash,
      ),
    );
  }

  @override
  Future<Result<AgentActionCancellationResult>> cancel({
    required String executionId,
    int? expectedPid,
    String? expectedProcessExecutable,
    DateTime? expectedProcessStartedAt,
  }) async {
    return Success(
      AgentActionCancellationResult(
        executionId: executionId,
        status: AgentActionExecutionStatus.killed,
        killed: true,
        pid: expectedPid,
        message: 'Processo principal finalizado.',
      ),
    );
  }
}
