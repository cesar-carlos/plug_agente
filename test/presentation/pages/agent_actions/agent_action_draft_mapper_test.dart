import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/application/actions/action_io_approval_guard.dart';
import 'package:plug_agente/application/actions/agent_action_definition_snapshotter.dart';
import 'package:plug_agente/application/actions/agent_action_remote_approval_reconciler.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/presentation/pages/agent_actions/agent_action_draft.dart';
import 'package:plug_agente/presentation/pages/agent_actions/agent_action_draft_kind.dart';
import 'package:plug_agente/presentation/pages/agent_actions/agent_action_draft_mapper.dart';

void main() {
  test('clearing a PowerShell script draft keeps its unlimited default', () {
    final draft = AgentActionDraft()
      ..draftKind = AgentActionDraftKind.powerShell
      ..powerShellMode = PowerShellDraftMode.script;
    addTearDown(draft.dispose);
    const AgentActionDraftMapper().clear(
      draft,
      hooks: AgentActionDraftMapperHooks(
        clearDeveloperConnections: () {},
        markDirty: (_) {},
        setDraftKind: (kind) => draft.draftKind = kind,
      ),
    );
    expect(draft.timeoutPolicy().killMainProcessOnTimeout, isFalse);
    expect(draft.hasCustomTimeoutPolicy, isFalse);
  });
  for (final terminate in [true, false]) {
    test('editing Script preserves saved timeout termination=$terminate', () {
      final draft = AgentActionDraft();
      addTearDown(draft.dispose);
      const AgentActionDraftMapper().applyDefinition(
        draft,
        AgentActionDefinition(
          id: 'saved-script',
          name: 'Script',
          config: const ScriptActionConfig(
            scriptPath: AgentActionPathReference(originalPath: r'C:\Jobs\daily.py'),
          ),
          policies: AgentActionDefinitionPolicies(
            timeout: AgentActionTimeoutPolicy(killMainProcessOnTimeout: terminate),
          ),
        ),
        capabilities: const AgentActionDraftCapabilities(remoteAdHocEnabled: false, elevatedEnabled: false),
        hooks: AgentActionDraftMapperHooks(
          clearDeveloperConnections: () {},
          markDirty: (_) {},
          setDraftKind: (kind) => draft.draftKind = kind,
        ),
      );
      expect(draft.timeoutPolicy().killMainProcessOnTimeout, terminate);
      expect(draft.hasCustomTimeoutPolicy, isTrue);
    });
  }
  for (final kind in AgentActionDraftKind.values) {
    test('new $kind draft uses its timeout termination default', () {
      final draft = AgentActionDraft();
      addTearDown(draft.dispose);
      const AgentActionDraftMapper().clear(
        draft,
        draftKind: kind,
        hooks: AgentActionDraftMapperHooks(
          clearDeveloperConnections: () {},
          markDirty: (_) {},
          setDraftKind: (value) {
            draft.draftKind = value;
            draft.draftType = agentActionTypeForDraftKind(value, draft.powerShellMode);
          },
        ),
      );
      expect(
        draft.killMainProcessOnTimeout,
        ![
          AgentActionDraftKind.developer,
          AgentActionDraftKind.script,
          AgentActionDraftKind.executable,
          AgentActionDraftKind.powerShell,
        ].contains(kind),
      );
      if (kind == AgentActionDraftKind.developer || kind == AgentActionDraftKind.script) {
        expect(draft.timeoutPolicy().killMainProcessOnTimeout, isFalse);
      }
    });
  }

  test('explicit confirmation renews approval of an already approved action', () async {
    final draft = AgentActionDraft();
    addTearDown(draft.dispose);
    final previous = AgentActionDefinition(
      id: 'approved',
      name: 'Approved process',
      state: AgentActionState.active,
      config: const ExecutableActionConfig(
        executablePath: AgentActionPathReference(originalPath: r'C:\fixture.exe'),
      ),
      policies: AgentActionDefinitionPolicies(
        remote: AgentActionRemotePolicy(
          isEnabled: true,
          approvedAt: DateTime.utc(2026),
          approvedBy: 'local',
        ),
      ),
    );
    const AgentActionDraftMapper().applyDefinition(
      draft,
      previous,
      capabilities: const AgentActionDraftCapabilities(remoteAdHocEnabled: false, elevatedEnabled: false),
      hooks: AgentActionDraftMapperHooks(clearDeveloperConnections: () {}, markDirty: (_) {}, setDraftKind: (_) {}),
    );
    expect(
      draft
          .remotePolicy(remoteAdHocFeatureEnabled: false, localApprover: 'local', previousDefinition: previous)
          .approvedAt,
      previous.policies.remote.approvedAt,
    );
    draft.remoteFaithfulIo = true;
    draft.remoteApprovalGranted = false;
    draft.remoteApprovalGranted = true;
    final renewed = draft.remotePolicy(
      remoteAdHocFeatureEnabled: false,
      localApprover: 'local',
      previousDefinition: previous,
    );
    expect(renewed.approvedAt!.isAfter(previous.policies.remote.approvedAt!), isTrue);
    expect(renewed.allowFaithfulIo, isTrue);
    draft.stdinDescription.text = 'Raw bytes';
    final described = draft.remotePolicy(
      remoteAdHocFeatureEnabled: false,
      localApprover: 'local',
      previousDefinition: previous,
    );
    expect(described.stdinDescription, 'Raw bytes');
    const snapshotter = AgentActionDefinitionSnapshotter();
    final changed = previous.copyWith(policies: previous.policies.copyWith(remote: renewed));
    expect(
      snapshotter.riskFingerprint(changed),
      snapshotter.riskFingerprint(previous.copyWith(policies: previous.policies.copyWith(remote: described))),
    );
    final reconciled = await const AgentActionRemoteApprovalReconciler(snapshotter).reconcileAsync(
      incoming: renewed,
      previous: previous.policies.remote.copyWith(riskFingerprint: snapshotter.riskFingerprint(previous)),
      definition: changed,
    );
    expect(reconciled.requiresReapproval, isFalse);
    final saved = changed.copyWith(policies: changed.policies.copyWith(remote: reconciled));
    expect(
      (await const ActionIoApprovalGuard().validate(
        definition: saved,
        snapshotter: snapshotter,
        secretFingerprints: () async => {},
      )).isSuccess(),
      isTrue,
    );
    draft.invalidateEditorRemoteApproval();
    expect(draft.remoteApprovalGranted, isFalse);
    expect(
      draft
          .remotePolicy(remoteAdHocFeatureEnabled: false, localApprover: 'local', previousDefinition: previous)
          .approvedAt,
      isNull,
    );
  });

  group('AgentActionDraftMapper.clear', () {
    test('resets every controller and flag to the defaults a fresh editor expects', () {
      final draft = AgentActionDraft()
        ..identity.name.text = 'leftover'
        ..commandLine.command.text = 'old command'
        ..executable.targetPath.text = r'C:\old.exe'
        ..email.from.text = 'old@example.com'
        ..developer.executorPath.text = r'C:\Data7\bin\Executor.exe'
        ..maxAttempts = 5
        ..hasCustomTimeoutPolicy = true
        ..notifyOnSuccess = true
        ..remoteFaithfulIo = true
        ..remoteEnabled = true
        ..runElevated = true
        ..editingActionId = 'previous-action'
        ..isDraftModifiedSinceLoad = true;

      var clearedConnections = 0;
      var dirtyValue = true;
      var lastSetKind = AgentActionDraftKind.executable;

      const mapper = AgentActionDraftMapper();
      mapper.clear(
        draft,
        hooks: AgentActionDraftMapperHooks(
          clearDeveloperConnections: () => clearedConnections++,
          markDirty: (value) => dirtyValue = value,
          setDraftKind: (kind) => lastSetKind = kind,
        ),
      );

      expect(draft.editingActionId, isNull);
      expect(draft.identity.name.text, isEmpty);
      expect(draft.commandLine.command.text, isEmpty);
      expect(draft.executable.targetPath.text, isEmpty);
      expect(draft.email.from.text, isEmpty);
      expect(draft.developer.executorPath.text, isEmpty);
      expect(draft.comObject.arguments.text, '{}', reason: 'COM arguments fall back to the empty JSON object');
      expect(draft.executionPolicy.acceptedExitCodes.text, '0');
      expect(draft.executionPolicy.maxConcurrent.text, '1');
      expect(draft.executionPolicy.maxQueued.text, '100');
      expect(draft.executionPolicy.maxRuntimeMinutes.text, '30');
      expect(draft.maxAttempts, 1);
      expect(draft.hasCustomTimeoutPolicy, isFalse);
      expect(draft.notifyOnSuccess, isFalse);
      expect(draft.notifyOnFailure, isFalse);
      expect(draft.notifyOnTimeout, isFalse);
      expect(draft.remoteEnabled, isFalse);
      expect(draft.remoteAdHoc, isFalse);
      expect(draft.remoteFaithfulIo, isFalse);
      expect(draft.remoteApprovalGranted, isFalse);
      expect(draft.runElevated, isFalse);
      expect(draft.state, AgentActionState.needsValidation);
      expect(draft.isDraftModifiedSinceLoad, isFalse);
      expect(draft.validationMessage, isNull);

      expect(clearedConnections, 1, reason: 'clear must flush the developer connections cache once');
      expect(dirtyValue, isFalse, reason: 'clear must reset the dirty notifier');
      expect(
        lastSetKind,
        AgentActionDraftKind.commandLine,
        reason: 'preserves the current draft kind when none is given',
      );
    });

    test('uses the supplied draft kind when present', () {
      final draft = AgentActionDraft();
      AgentActionDraftKind? lastKind;

      const AgentActionDraftMapper().clear(
        draft,
        draftKind: AgentActionDraftKind.email,
        hooks: AgentActionDraftMapperHooks(
          clearDeveloperConnections: () {},
          markDirty: (_) {},
          setDraftKind: (kind) => lastKind = kind,
        ),
      );

      expect(lastKind, AgentActionDraftKind.email);
    });
  });

  group('AgentActionDraftMapper.applyDefinition', () {
    test('restores faithful I/O approval selection from a saved executable', () {
      final draft = AgentActionDraft();
      addTearDown(draft.dispose);
      const definition = AgentActionDefinition(
        id: 'faithful',
        name: 'Binary process',
        config: ExecutableActionConfig(
          executablePath: AgentActionPathReference(originalPath: r'C:\fixture.exe'),
        ),
        policies: AgentActionDefinitionPolicies(
          remote: AgentActionRemotePolicy(isEnabled: true, allowFaithfulIo: true),
        ),
      );
      const AgentActionDraftMapper().applyDefinition(
        draft,
        definition,
        capabilities: const AgentActionDraftCapabilities(remoteAdHocEnabled: false, elevatedEnabled: false),
        hooks: AgentActionDraftMapperHooks(
          clearDeveloperConnections: () {},
          markDirty: (_) {},
          setDraftKind: (_) {},
        ),
      );
      expect(draft.remoteFaithfulIo, isTrue);
      expect(
        draft.remotePolicy(remoteAdHocFeatureEnabled: false, localApprover: 'local').allowFaithfulIo,
        isTrue,
      );
    });

    test('preserves sub-minute runtime and stop time when editing a saved action', () {
      final draft = AgentActionDraft();
      addTearDown(draft.dispose);
      const definition = AgentActionDefinition(
        id: 'short',
        name: 'Short action',
        config: CommandLineActionConfig(command: 'echo hi'),
        policies: AgentActionDefinitionPolicies(
          timeout: AgentActionTimeoutPolicy(maxRuntime: Duration(milliseconds: 5250), stopTimeOfDayMinutes: 1080),
        ),
      );
      const AgentActionDraftMapper().applyDefinition(
        draft,
        definition,
        capabilities: const AgentActionDraftCapabilities(remoteAdHocEnabled: false, elevatedEnabled: false),
        hooks: AgentActionDraftMapperHooks(clearDeveloperConnections: () {}, markDirty: (_) {}, setDraftKind: (_) {}),
      );
      expect(draft.runtimeInSeconds, isTrue);
      expect(draft.executionPolicy.maxRuntimeMinutes.text, '5.25');
      expect(draft.timeoutPolicy().maxRuntime, const Duration(milliseconds: 5250));
      expect(draft.executionPolicy.stopTimeOfDay.text, '18:00');
      draft.setRuntimeUnit(false);
      expect(draft.timeoutPolicy().maxRuntime, const Duration(milliseconds: 5250));
      draft.setRuntimeUnit(true);
      expect(draft.executionPolicy.maxRuntimeMinutes.text, '5.25');
      expect(draft.timeoutPolicy().stopTimeOfDayMinutes, 1080);
    });

    test('null definition delegates to clear', () {
      final draft = AgentActionDraft()
        ..identity.name.text = 'old'
        ..editingActionId = 'old-id';

      var cleared = 0;
      const AgentActionDraftMapper().applyDefinition(
        draft,
        null,
        capabilities: const AgentActionDraftCapabilities(remoteAdHocEnabled: false, elevatedEnabled: false),
        hooks: AgentActionDraftMapperHooks(
          clearDeveloperConnections: () => cleared++,
          markDirty: (_) {},
          setDraftKind: (_) {},
        ),
      );

      expect(draft.editingActionId, isNull);
      expect(draft.identity.name.text, isEmpty);
      expect(cleared, 1);
    });

    test('command-line definition maps identity, policies, command and clears other kinds', () {
      final draft = AgentActionDraft()
        ..email.from.text = 'old@example.com'
        ..jar.path.text = r'C:\old.jar';

      const definition = AgentActionDefinition(
        id: 'cmd-1',
        name: 'Run dir',
        description: 'Lists files',
        config: CommandLineActionConfig(command: 'dir'),
        state: AgentActionState.active,
      );

      var lastKind = AgentActionDraftKind.email;
      const AgentActionDraftMapper().applyDefinition(
        draft,
        definition,
        capabilities: const AgentActionDraftCapabilities(remoteAdHocEnabled: true, elevatedEnabled: true),
        hooks: AgentActionDraftMapperHooks(
          clearDeveloperConnections: () {},
          markDirty: (_) {},
          setDraftKind: (kind) => lastKind = kind,
        ),
      );

      expect(draft.editingActionId, 'cmd-1');
      expect(draft.identity.name.text, 'Run dir');
      expect(draft.identity.description.text, 'Lists files');
      expect(draft.commandLine.command.text, 'dir');
      expect(draft.state, AgentActionState.active);
      expect(lastKind, AgentActionDraftKind.commandLine);
      expect(draft.email.from.text, isEmpty, reason: 'other kinds are cleared');
      expect(draft.jar.path.text, isEmpty);
      expect(draft.applyingLoadedDefinition, isFalse, reason: 'flag is cleared in finally even on success');
    });

    test('email definition maps every email controller', () {
      final draft = AgentActionDraft();

      const definition = AgentActionDefinition(
        id: 'email-1',
        name: 'Notify',
        config: EmailActionConfig(
          smtpProfileId: 'profile-a',
          from: 'agent@example.com',
          to: ['ops@example.com', 'dba@example.com'],
          cc: ['cc@example.com'],
          subjectTemplate: 'Alert',
          bodyTemplate: 'Hello',
        ),
      );

      const AgentActionDraftMapper().applyDefinition(
        draft,
        definition,
        capabilities: const AgentActionDraftCapabilities(remoteAdHocEnabled: false, elevatedEnabled: false),
        hooks: AgentActionDraftMapperHooks(
          clearDeveloperConnections: () {},
          markDirty: (_) {},
          setDraftKind: (_) {},
        ),
      );

      expect(draft.email.smtpProfileId.text, 'profile-a');
      expect(draft.email.from.text, 'agent@example.com');
      expect(draft.email.to.text, 'ops@example.com\ndba@example.com');
      expect(draft.email.cc.text, 'cc@example.com');
      expect(draft.email.bcc.text, isEmpty);
      expect(draft.email.subject.text, 'Alert');
      expect(draft.email.body.text, 'Hello');
      expect(draft.email.attachments.text, isEmpty);
    });

    test('developer definition schedules connection reload with saved connection id', () {
      final draft = AgentActionDraft();
      final definition = AgentActionDefinition(
        id: 'dev-1',
        name: 'Transmitir Data7',
        config: DeveloperActionConfig.data7Executor(
          executorPath: const AgentActionPathReference(originalPath: r'C:\Data7\bin\Executor.exe'),
          projectPath: const AgentActionPathReference(originalPath: r'C:\Data7\Transmissao\Transmissor.7Proj'),
          data7ConfigPath: const AgentActionPathReference(originalPath: r'C:\Data7\bin\Data7.Config'),
          connectionId: '34512A51-672C-4ECE-9991-F43E175E7A8B',
          connectionLabel: 'Estacao',
        ),
      );

      String? scheduledConnectionId;
      AgentActionPathPolicy? scheduledPathPolicy;

      const AgentActionDraftMapper().applyDefinition(
        draft,
        definition,
        capabilities: const AgentActionDraftCapabilities(remoteAdHocEnabled: false, elevatedEnabled: false),
        hooks: AgentActionDraftMapperHooks(
          clearDeveloperConnections: () {},
          markDirty: (_) {},
          setDraftKind: (_) {},
          scheduleDeveloperConnectionReload: ({required pathPolicy, required selectedConnectionId}) {
            scheduledPathPolicy = pathPolicy;
            scheduledConnectionId = selectedConnectionId;
          },
        ),
      );

      expect(draft.developer.data7ConfigPath.text, r'C:\Data7\bin\Data7.Config');
      expect(draft.killMainProcessOnTimeout, isTrue, reason: 'preserves the saved Developer timeout policy');
      expect(draft.hasCustomTimeoutPolicy, isTrue);
      expect(draft.developer.connectionId.text, '34512A51-672C-4ECE-9991-F43E175E7A8B');
      expect(scheduledConnectionId, '34512A51-672C-4ECE-9991-F43E175E7A8B');
      expect(scheduledPathPolicy, definition.policies.path);
    });

    test('capabilities flags gate remote ad-hoc and elevated', () {
      final draft = AgentActionDraft();
      const definition = AgentActionDefinition(
        id: 'cmd-2',
        name: 'Run',
        config: CommandLineActionConfig(command: 'dir'),
        policies: AgentActionDefinitionPolicies(
          remote: AgentActionRemotePolicy(isEnabled: true, allowAdHoc: true),
          elevated: AgentActionElevatedPolicy(runElevated: true),
        ),
      );

      const AgentActionDraftMapper().applyDefinition(
        draft,
        definition,
        capabilities: const AgentActionDraftCapabilities(remoteAdHocEnabled: false, elevatedEnabled: false),
        hooks: AgentActionDraftMapperHooks(
          clearDeveloperConnections: () {},
          markDirty: (_) {},
          setDraftKind: (_) {},
        ),
      );

      expect(draft.remoteEnabled, isTrue, reason: 'remoteEnabled is independent of the ad-hoc capability');
      expect(draft.remoteAdHoc, isFalse, reason: 'ad-hoc is muted when the runtime disabled it');
      expect(draft.runElevated, isFalse, reason: 'elevated is muted when the runtime disabled it');
    });
  });
}
