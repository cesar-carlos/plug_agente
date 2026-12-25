import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/presentation/widgets/agent_actions/agent_action_secret_dialog.dart';
import 'package:result_dart/result_dart.dart';

void main() {
  testWidgets('validates a required secret before saving and preserves the submitted value', (tester) async {
    final l10n = await AppLocalizations.delegate.load(const Locale('pt'));
    await tester.pumpWidget(
      const FluentApp(
        locale: Locale('pt'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ScaffoldPage(content: SizedBox.shrink()),
      ),
    );
    await tester.pumpAndSettle();
    final saved = <String>[];
    final result = showAgentActionSecretConfigureDialog(
      context: tester.element(find.byType(ScaffoldPage)),
      l10n: l10n,
      secretName: 'example',
      onSave: (value) async {
        saved.add(value);
        return const Success(unit);
      },
    );
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('agent_action_secret_dialog_save_button'));
    final required = find.text(l10n.formPasswordRequired(l10n.agentActionsSecretConfigureValueLabel));
    expect(required, findsNothing);

    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
    expect(required, findsOneWidget);
    await tester.enterText(find.byType(TextBox), '   ');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
    expect(required, findsOneWidget);

    await tester.enterText(find.byType(TextBox), ' example ');
    await tester.pump();
    expect(required, findsNothing);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(await result, isTrue);
    expect(saved, [' example ']);
  });
}
