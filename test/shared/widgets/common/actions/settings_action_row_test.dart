import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/shared/widgets/common/actions/app_button.dart';
import 'package:plug_agente/shared/widgets/common/actions/settings_action_row.dart';

void main() {
  testWidgets('keeps settings actions in order and reachable when the available width changes', (tester) async {
    var saved = false;
    Future<void> resize(double width) => tester.pumpWidget(
      FluentApp(
        home: Center(
          child: SizedBox(
            width: width,
            child: SettingsActionRow(
              leading: AppButton(label: 'Testar conexão', isPrimary: false, onPressed: () {}),
              trailing: AppButton(label: 'Salvar alterações', onPressed: () => saved = true),
            ),
          ),
        ),
      ),
    );

    final test = find.byType(Button);
    final save = find.byType(FilledButton);
    await resize(640);
    expect(tester.getCenter(test).dy, tester.getCenter(save).dy);
    expect(tester.getRect(test).right, lessThan(tester.getRect(save).left));

    await resize(220);
    expect(tester.getRect(save).top, greaterThan(tester.getRect(test).bottom));
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved, isTrue);
  });
}
