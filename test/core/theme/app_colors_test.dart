import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plug_agente/core/theme/app_colors.dart';
import 'package:plug_agente/core/theme/app_theme.dart';

void main() {
  testWidgets('derived colors follow the active Fluent theme and reuse its tokens', (tester) async {
    late AppThemeColors colors;
    final child = Builder(
      builder: (context) {
        colors = context.appColors;
        expect(context.appColors, same(colors));
        return const SizedBox.shrink();
      },
    );
    await tester.pumpWidget(FluentTheme(data: AppTheme.light(), child: child));
    final light = colors;
    expect(light.brightness, Brightness.light);
    expect(light.surfaceCard, AppTheme.light().cardColor);
    await tester.pumpWidget(FluentTheme(data: AppTheme.dark(), child: child));
    expect(colors.brightness, Brightness.dark);
    expect(colors.surfaceCard, AppTheme.dark().cardColor);
    expect(colors.textPrimary, isNot(light.textPrimary));
    expect(colors.selectedForeground, AppTheme.dark().selectionColor);
  });
}
