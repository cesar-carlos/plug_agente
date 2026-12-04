import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/domain/actions/actions.dart';
import 'package:plug_agente/domain/errors/failures.dart' as domain;
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/shared/widgets/common/feedback/app_content_dialog.dart';
import 'package:plug_agente/shared/widgets/common/navigation/app_paged_view.dart';
import 'package:result_dart/result_dart.dart';

import 'agent_actions_page_test_harness.dart';

void main() {
  late AppLocalizations l10n;
  setUpAll(() async => l10n = await AppLocalizations.delegate.load(const Locale('pt')));

  Future<void> pumpHarness(WidgetTester tester, AgentActionsPageHarness harness) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await harness.pumpPage(tester);
  }

  testWidgets('selection-only changes preserve state and close without discard confirmation', (tester) async {
    final harness = AgentActionsPageHarness();
    harness.repository.definitions['action-1'] = const AgentActionDefinition(
      id: 'action-1',
      name: 'Original',
      state: AgentActionState.active,
      config: CommandLineActionConfig(command: 'echo ok'),
    );
    await pumpHarness(tester, harness);
    await openSelectedActionDialog(tester, expandPolicies: false);
    final name = tester.widget<TextBox>(agentActionFormTextBox(l10n.agentActionsFormName)).controller!;
    name.selection = const TextSelection.collapsed(offset: 1);
    await tester.pump();
    expect(name.text, 'Original');
    expect(
      tester.widget<ComboBox<AgentActionState>>(find.byType(ComboBox<AgentActionState>)).value,
      AgentActionState.active,
    );
    await tester.tap(find.byTooltip(l10n.btnClose).first);
    await tester.pumpAndSettle();
    expect(find.text(l10n.agentActionsEditorDiscardConfirmTitle), findsNothing);
    expect(find.byType(ContentDialog), findsNothing);

    await openSelectedActionDialog(tester, expandPolicies: false);
    await tester.enterText(agentActionFormTextBox(l10n.agentActionsFormName), 'Alterada');
    await tester.pump();
    expect(
      tester.widget<ComboBox<AgentActionState>>(find.byType(ComboBox<AgentActionState>)).value,
      AgentActionState.needsValidation,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(l10n.agentActionsEditorDiscardConfirmTitle), findsOneWidget);
    await tester.tap(find.text(l10n.agentActionsEditorKeepEditing));
    await tester.pumpAndSettle();
    expect(tester.widget<TextBox>(agentActionFormTextBox(l10n.agentActionsFormName)).controller!.text, 'Alterada');
  });

  for (final succeeds in [true, false]) {
    testWidgets('blocks closing during save and handles ${succeeds ? 'success' : 'failure'}', (tester) async {
      final harness = AgentActionsPageHarness();
      final pendingSave = Completer<Result<AgentActionDefinition>>();
      AgentActionDefinition? submitted;
      harness.repository.saveDefinitionOverride = (definition) {
        submitted = definition;
        return pendingSave.future;
      };
      await pumpHarness(tester, harness);
      await openCreateActionDialog(tester, l10n, expandPolicies: false);
      await tester.enterText(agentActionFormTextBox(l10n.agentActionsFormName), 'Salvar teste');
      await showActionEditorPage(tester, 'target');
      await tester.enterText(agentActionFormTextBox(l10n.agentActionsFormCommand), 'echo ok');
      await tester.tap(filledButtonWithText(l10n.agentActionsFormSave));
      for (var frame = 0; frame < 10 && submitted == null; frame++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(submitted, isNotNull);
      final dialog = tester.widget<AppContentDialog>(find.byType(AppContentDialog));
      expect(dialog.canClose, isFalse);
      dialog.onClose!();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(ContentDialog), findsOneWidget);
      expect(find.text(l10n.agentActionsEditorDiscardConfirmTitle), findsNothing);
      pendingSave.complete(
        succeeds ? Success(submitted!) : Failure(domain.ValidationFailure('Falha de gravação de teste')),
      );
      await tester.pumpAndSettle();
      if (succeeds) {
        expect(find.byType(ContentDialog), findsNothing);
      } else {
        expect(find.byType(ContentDialog), findsOneWidget);
        expect(tester.widget<AppContentDialog>(find.byType(AppContentDialog)).canClose, isTrue);
        expect(
          tester.widget<TextBox>(agentActionFormTextBox(l10n.agentActionsFormCommand)).controller!.text,
          'echo ok',
        );
        expect(find.textContaining('Falha de gravação de teste'), findsWidgets);
        expect(tester.widget<FilledButton>(filledButtonWithText(l10n.agentActionsFormSave)).onPressed, isNotNull);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('editor opens on the identification page', (tester) async {
    final harness = AgentActionsPageHarness();
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    await pumpHarness(tester, harness);
    await openCreateActionDialog(tester, l10n, expandPolicies: false);
    expect(isAppPageSelected(tester, 'identity'), isTrue);
    expect(isAppPageSelected(tester, 'advanced'), isFalse);
    expect(find.text(l10n.agentActionsEditorActivationSteps), findsOneWidget);
    expect(find.byType(AppPagedView), findsOneWidget);
    expect(find.text(l10n.agentActionsEditorNotificationsTab), findsOneWidget);
    expect(find.text(l10n.pagedViewPrevious), findsOneWidget);
    expect(find.text(l10n.pagedViewPosition(1, 6)), findsNothing);
    expect(filledButtonWithText(l10n.agentActionsFormSave), findsOneWidget);
    expect(
      tester.getCenter(filledButtonWithText(l10n.agentActionsFormSave)).dy,
      closeTo(tester.getCenter(find.text(l10n.pagedViewNext)).dy, 1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing execution field opens execution and focuses the command', (tester) async {
    final harness = AgentActionsPageHarness();
    await pumpHarness(tester, harness);
    await openCreateActionDialog(tester, l10n, expandPolicies: false);
    await tester.enterText(agentActionFormTextBox(l10n.agentActionsFormName), 'Atualizar estoque');
    await tester.tap(filledButtonWithText(l10n.agentActionsFormSave));
    await tester.pumpAndSettle();

    expect(isAppPageSelected(tester, 'target'), isTrue);
    final command = agentActionFormTextBox(l10n.agentActionsFormCommand);
    expect(tester.widget<TextBox>(command).focusNode!.hasFocus, isTrue);
    expect(find.text(l10n.formFieldRequired(l10n.agentActionsFormCommand)), findsOneWidget);
    expect(harness.repository.definitions, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('required errors stay inline and focus the first missing field', (tester) async {
    final harness = AgentActionsPageHarness();
    await pumpHarness(tester, harness);
    await openCreateActionDialog(tester, l10n, expandPolicies: false);
    await tester.tap(filledButtonWithText(l10n.agentActionsFormSave));
    await tester.pumpAndSettle();
    expect(find.byType(ContentDialog), findsOneWidget);
    expect(find.text(l10n.formFieldRequired(l10n.agentActionsFormName)), findsOneWidget);
    expect(tester.widget<TextBox>(agentActionFormTextBox(l10n.agentActionsFormName)).focusNode!.hasFocus, isTrue);
    await tester.enterText(agentActionFormTextBox(l10n.agentActionsFormName), 'Atualizar estoque');
    await tester.pump();
    expect(find.text(l10n.formFieldRequired(l10n.agentActionsFormName)), findsNothing);
    expect(harness.repository.definitions, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid advanced policy opens its section and focuses the field', (tester) async {
    final harness = AgentActionsPageHarness();
    await pumpHarness(tester, harness);
    await openCreateActionDialog(tester, l10n, expandPolicies: false);
    await tester.enterText(agentActionFormTextBox(l10n.agentActionsFormName), 'Atualizar estoque');
    await showActionEditorPage(tester, 'target');
    await tester.enterText(agentActionFormTextBox(l10n.agentActionsFormCommand), 'echo ok');
    await showActionEditorPage(tester, 'advanced');
    final queue = agentActionFormTextBox(l10n.agentActionsFormMaxConcurrent);
    await tester.ensureVisible(queue);
    await tester.pumpAndSettle();
    await tester.enterText(queue, '0');
    await showActionEditorPage(tester, 'identity');
    await tester.tap(filledButtonWithText(l10n.agentActionsFormSave));
    await tester.pumpAndSettle();
    expect(isAppPageSelected(tester, 'advanced'), isTrue);
    expect(tester.widget<TextBox>(queue).focusNode!.hasFocus, isTrue);
    expect(find.byType(ContentDialog), findsOneWidget);
    expect(harness.repository.definitions, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('notification-only edits require confirmation before closing', (tester) async {
    final harness = AgentActionsPageHarness();
    harness.repository.definitions['action-1'] = const AgentActionDefinition(
      id: 'action-1',
      name: 'Atualizar estoque',
      config: CommandLineActionConfig(command: 'echo ok'),
    );
    await pumpHarness(tester, harness);
    await openSelectedActionDialog(tester, expandPolicies: false);
    await showActionEditorPage(tester, 'notifications');
    final notification = find.text(l10n.agentActionsFormNotifyOnSuccess);
    await tester.ensureVisible(notification);
    await tester.pumpAndSettle();
    await tester.tap(notification);
    await tester.pump();
    final close = find.byTooltip(l10n.btnClose).first;
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(find.text(l10n.agentActionsEditorDiscardConfirmTitle), findsOneWidget);
    await tester.tap(find.text(l10n.agentActionsEditorKeepEditing));
    await tester.pumpAndSettle();
    expect(find.byType(ContentDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('schedule section explains manual-only actions and saving first', (tester) async {
    final harness = AgentActionsPageHarness();
    await pumpHarness(tester, harness);
    await openCreateActionDialog(tester, l10n, expandPolicies: false);
    await showActionEditorPage(tester, 'schedule');
    expect(find.text(l10n.agentActionsEditorScheduleLocalOnly), findsOneWidget);
    await showActionEditorPage(tester, 'identity');
    await selectActionFormType(tester, l10n, l10n.agentActionsTypeExecutable);
    await showActionEditorPage(tester, 'schedule');
    expect(find.text(l10n.agentActionsEditorScheduleSaveFirst), findsOneWidget);
    expect(find.byKey(const ValueKey('agent_action_editor_add_trigger')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('type changes preserve identification and the execution limits', (tester) async {
    final harness = AgentActionsPageHarness();
    await pumpHarness(tester, harness);
    await openCreateActionDialog(tester, l10n, expandPolicies: false);
    await tester.enterText(agentActionFormTextBox(l10n.agentActionsFormName), 'Atualizar estoque');
    await tester.enterText(agentActionFormTextBox(l10n.agentActionsFormDescription), 'Rotina diária');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.ensureVisible(agentActionFormComboBox(l10n.agentActionsFormType));
    await tester.pumpAndSettle();
    await selectActionFormType(tester, l10n, l10n.agentActionsTypeExecutable);
    expect(
      tester.widget<TextBox>(agentActionFormTextBox(l10n.agentActionsFormName)).controller!.text,
      'Atualizar estoque',
    );
    expect(
      tester.widget<TextBox>(agentActionFormTextBox(l10n.agentActionsFormDescription)).controller!.text,
      'Rotina diária',
    );
    expect(tester.takeException(), isNull);
  });

  for (final customize in [false, true]) {
    testWidgets('PowerShell mode follows Script defaults and preserves manual policy (customize=$customize)', (
      tester,
    ) async {
      final harness = AgentActionsPageHarness();
      await pumpHarness(tester, harness);
      await openCreateActionDialog(tester, l10n, expandPolicies: false);
      await selectActionFormType(tester, l10n, l10n.agentActionsTypePowerShell);
      await selectPowerShellMode(tester, l10n, l10n.agentActionsFormPowerShellModeScript);
      await showActionEditorPage(tester, 'limits');
      final termination = find.ancestor(
        of: find.text(l10n.agentActionsFormKillOnTimeout),
        matching: find.byType(Checkbox),
      );
      expect(tester.widget<Checkbox>(termination).checked, isFalse);
      if (customize) {
        await tester.ensureVisible(termination);
        await tester.pumpAndSettle();
        await tester.tap(termination);
        await tester.pumpAndSettle();
      }
      await selectPowerShellMode(tester, l10n, l10n.agentActionsFormPowerShellModeCommand);
      await showActionEditorPage(tester, 'limits');
      expect(tester.widget<Checkbox>(termination).checked, customize);
      await selectPowerShellMode(tester, l10n, l10n.agentActionsFormPowerShellModeScript);
      await showActionEditorPage(tester, 'limits');
      expect(tester.widget<Checkbox>(termination).checked, customize);
      await showActionEditorPage(tester, 'identity');
      await selectActionFormType(tester, l10n, l10n.agentActionsTypeExecutable);
      await showActionEditorPage(tester, 'limits');
      expect(tester.widget<Checkbox>(termination).checked, customize);
    });
  }

  for (final script in [false, true]) {
    testWidgets('new selected process types share unlimited defaults (script=$script)', (
      tester,
    ) async {
      final harness = AgentActionsPageHarness();
      await pumpHarness(tester, harness);
      await openCreateActionDialog(tester, l10n, expandPolicies: false);
      await selectActionFormType(tester, l10n, script ? l10n.agentActionsTypeScript : l10n.agentActionsTypeDeveloper);
      await showActionEditorPage(tester, 'limits');
      final termination = find.ancestor(
        of: find.text(l10n.agentActionsFormKillOnTimeout),
        matching: find.byType(Checkbox),
      );
      expect(tester.widget<Checkbox>(termination).checked, isFalse);
      await showActionEditorPage(tester, 'identity');
      await selectActionFormType(tester, l10n, l10n.agentActionsTypeExecutable);
      await showActionEditorPage(tester, 'limits');
      expect(tester.widget<Checkbox>(termination).checked, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  for (final startsAsDeveloper in [false, true]) {
    testWidgets('type changes preserve explicit timeout policy from Developer=$startsAsDeveloper', (tester) async {
      final harness = AgentActionsPageHarness();
      await pumpHarness(tester, harness);
      await openCreateActionDialog(tester, l10n, expandPolicies: false);
      await selectActionFormType(
        tester,
        l10n,
        startsAsDeveloper ? l10n.agentActionsTypeDeveloper : l10n.agentActionsTypeExecutable,
      );
      await showActionEditorPage(tester, 'limits');
      final termination = find.ancestor(
        of: find.text(l10n.agentActionsFormKillOnTimeout),
        matching: find.byType(Checkbox),
      );
      await tester.ensureVisible(termination);
      await tester.tap(termination);
      await tester.pumpAndSettle();
      if (startsAsDeveloper) {
        await tester.enterText(agentActionFormTextBox(l10n.agentActionsFormStopTime), '20:00');
      }
      await showActionEditorPage(tester, 'identity');
      await selectActionFormType(
        tester,
        l10n,
        startsAsDeveloper ? l10n.agentActionsTypeExecutable : l10n.agentActionsTypeDeveloper,
      );
      await selectActionFormType(
        tester,
        l10n,
        startsAsDeveloper ? l10n.agentActionsTypeDeveloper : l10n.agentActionsTypeExecutable,
      );
      await showActionEditorPage(tester, 'limits');
      expect(tester.widget<Checkbox>(termination).checked, isTrue);
      if (startsAsDeveloper) {
        expect(tester.widget<TextBox>(agentActionFormTextBox(l10n.agentActionsFormStopTime)).controller!.text, '20:00');
      }
    });
  }

  for (final editsStopTime in [false, true]) {
    testWidgets('selecting Developer preserves customized ${editsStopTime ? 'stop time' : 'duration'}', (tester) async {
      final harness = AgentActionsPageHarness();
      await pumpHarness(tester, harness);
      await openCreateActionDialog(tester, l10n, expandPolicies: false);
      await selectActionFormType(tester, l10n, l10n.agentActionsTypeExecutable);
      await showActionEditorPage(tester, 'limits');
      final label = editsStopTime ? l10n.agentActionsFormStopTime : l10n.agentActionsFormMaxRuntimeMinutes;
      if (editsStopTime) {
        final termination = find.ancestor(
          of: find.text(l10n.agentActionsFormKillOnTimeout),
          matching: find.byType(Checkbox),
        );
        await tester.ensureVisible(termination);
        await tester.pumpAndSettle();
        await tester.tap(termination);
        await tester.pumpAndSettle();
      }
      final value = editsStopTime ? '20:00' : '60';
      await tester.enterText(agentActionFormTextBox(label), value);
      await showActionEditorPage(tester, 'identity');
      await selectActionFormType(tester, l10n, l10n.agentActionsTypeDeveloper);
      await showActionEditorPage(tester, 'limits');
      final termination = find.ancestor(
        of: find.text(l10n.agentActionsFormKillOnTimeout),
        matching: find.byType(Checkbox),
      );
      expect(tester.widget<Checkbox>(termination).checked, editsStopTime);
      expect(tester.widget<TextBox>(agentActionFormTextBox(label)).controller!.text, value);
    });
  }

  testWidgets('compact editor with enlarged text keeps every section usable', (tester) async {
    final harness = AgentActionsPageHarness();
    await tester.binding.setSurfaceSize(const Size(640, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await harness.featureFlags.setEnableRemoteAgentActions(true);
    await harness.pumpPage(tester);
    await openCreateActionDialog(tester, l10n, expandPolicies: false);
    await selectActionFormType(tester, l10n, l10n.agentActionsTypeExecutable);
    await showActionEditorPage(tester, 'advanced');
    await showActionEditorPage(tester, 'notifications');
    expect(filledButtonWithText(l10n.agentActionsFormSave), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved executable offers trigger editing and a next-run summary', (tester) async {
    final harness = AgentActionsPageHarness();
    harness.repository.definitions['action-1'] = const AgentActionDefinition(
      id: 'action-1',
      name: 'Atualizar estoque',
      config: ExecutableActionConfig(executablePath: AgentActionPathReference(originalPath: r'C:\tools\update.exe')),
    );
    harness.repository.triggers['trigger-1'] = AgentActionTrigger(
      id: 'trigger-1',
      actionId: 'action-1',
      type: AgentActionTriggerType.daily,
      nextRunAt: DateTime(2027, 1, 1, 9),
      schedule: const AgentActionTriggerSchedule(
        timeOfDayMinutes: 540,
        timezoneId: 'America/Manaus',
        ignoreMissedRuns: false,
      ),
    );
    await pumpHarness(tester, harness);
    await openSelectedActionDialog(tester, expandPolicies: false);
    await showActionEditorPage(tester, 'schedule');
    expect(find.textContaining('Próximo disparo:'), findsOneWidget);
    expect(find.text(l10n.agentActionsEditorScheduleHint), findsOneWidget);
    expect(find.text(l10n.agentActionsTriggerTypeDaily), findsOneWidget);
    expect(find.text(l10n.agentActionsTriggerEnabled), findsOneWidget);
    expect(find.text('trigger-1'), findsOneWidget);
    expect(find.textContaining('America/Manaus'), findsOneWidget);
    expect(find.textContaining(l10n.agentActionsTriggerSummaryCatchUpEnabled), findsOneWidget);
    expect(find.byKey(const ValueKey('agent_action_editor_trigger_copy_id_trigger-1')), findsOneWidget);
    expect(find.text(l10n.agentActionsCopy), findsNothing);
    final add = find.byKey(const ValueKey('agent_action_editor_add_trigger'));
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text(l10n.agentActionsTriggerEditorTitleNew), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
