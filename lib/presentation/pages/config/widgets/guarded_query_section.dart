import 'package:fluent_ui/fluent_ui.dart';
import 'package:plug_agente/application/use_cases/guarded_query_diagnostics.dart';
import 'package:plug_agente/core/di/service_locator.dart';
import 'package:plug_agente/core/theme/theme.dart';
import 'package:plug_agente/domain/entities/config.dart';
import 'package:plug_agente/domain/errors/failures.dart';
import 'package:plug_agente/domain/repositories/guarded_reader_store.dart';
import 'package:plug_agente/domain/value_objects/database_driver.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/shared/widgets/common/actions/app_button.dart';
import 'package:plug_agente/shared/widgets/common/form/app_text_field.dart';
import 'package:plug_agente/shared/widgets/common/layout/app_card.dart';

class GuardedQuerySection extends StatefulWidget {
  const GuardedQuerySection({required this.selected, this.diagnostics, super.key});

  final Config? selected;
  final GuardedQueryDiagnostics? diagnostics;

  @override
  State<GuardedQuerySection> createState() => _GuardedQuerySectionState();
}

class _GuardedQuerySectionState extends State<GuardedQuerySection> {
  final _table = TextEditingController();
  final _token = TextEditingController();
  GuardedQueryDiagnostics get _service => widget.diagnostics ?? getIt<GuardedQueryDiagnostics>();
  GuardedFeature? _saving;
  final _reader = TextEditingController();
  final _password = TextEditingController();
  bool? _changedReader;
  GuardedFeature? _testing;
  bool get _busy => _testing != null || _saving != null;
  GuardedProbe? _result;
  String? _failure;
  bool _saved = false;
  int _revision = 0;

  @override
  void didUpdateWidget(GuardedQuerySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!GuardedQueryDiagnostics.sameTarget(oldWidget.selected, widget.selected)) {
      _revision++;
      _token.clear();
      _table.clear();
      _reader.clear();
      _password.clear();
      _clear();
    }
  }

  @override
  void dispose() {
    _table.dispose();
    _reader.dispose();
    _password.dispose();
    _token.dispose();
    super.dispose();
  }

  void _clear() {
    _result = null;
    _changedReader = null;
    _failure = null;
    _saved = false;
  }

  void _failed(Exception exception) {
    if (exception is Failure) {
      exception.log();
      _failure = exception.code;
    } else {
      _failure = 'GUARD_RESULT';
    }
  }

  Future<void> _save(GuardedFeature feature, bool value) async {
    if (_busy) return;
    final revision = _revision;
    setState(() {
      _clear();
      _token.clear();
      _reader.clear();
      _password.clear();
      _saving = feature;
    });
    final result = await _service.save(feature, widget.selected, value);
    if (!mounted) return;
    setState(() {
      _saving = null;
      if (_revision == revision) result.fold((_) => _saved = true, _failed);
    });
  }

  Future<void> _account({required bool remove}) async {
    final selected = widget.selected;
    if (_busy || selected == null) return;
    final revision = _revision;
    final user = _reader.text.trim();
    final secret = _password.text;
    setState(() {
      _clear();
      _saving = GuardedFeature.readOnly;
      _token.clear();
      _password.clear();
      _reader.clear();
    });
    final result = await _service.changeReader(
      selected,
      username: remove ? null : user,
      password: remove ? null : secret,
    );
    if (!mounted) return;
    setState(() {
      _saving = null;
      if (revision == _revision) result.fold((_) => _changedReader = !remove, _failed);
    });
  }

  Future<void> _test(GuardedFeature feature) async {
    final config = widget.selected;
    if (_busy || config == null) return;
    final revision = _revision;
    if (feature == GuardedFeature.readOnly && (_reader.text.isNotEmpty || _password.text.isNotEmpty)) {
      setState(() {
        _clear();
        _token.clear();
        _failure = 'GUARD_READER';
      });
      return;
    }
    final token = _token.text.trim();
    setState(() {
      _clear();
      _testing = feature;
      _token.clear();
    });
    final result = await _service.run(feature, config, table: _table.text.trim(), token: token);
    if (!mounted) return;
    setState(() {
      _testing = null;
      if (_revision == revision) {
        result.fold((value) => _result = value, _failed);
        if (_failure == 'GUARD_RESULT' &&
            feature == GuardedFeature.readOnly &&
            GuardedReaderStore.requiredFor(config)) {
          _failure = 'GUARD_RESTRICTED';
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final selected = widget.selected;
    final service = _service;
    final driver = DatabaseDriver.fromString(selected?.driverName ?? '');
    final active = GuardedFeature.values.where((item) => service.enabled(item, selected)).toList();
    final separate =
        selected != null && GuardedReaderStore.requiredFor(selected) && active.contains(GuardedFeature.readOnly);
    final title = [
      selected?.driverName,
      selected?.databaseName,
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
    return SingleChildScrollView(
      padding: const EdgeInsets.only(right: AppLayout.scrollbarPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title.isEmpty ? l10n.dbGuardNoSelection : title, style: context.bodyStrong),
          const SizedBox(height: AppSpacing.sm),
          Text(l10n.dbGuardIntro),
          if (driver == DatabaseDriver.sqlAnywhere) Text(l10n.dbGuardAnywhere),
          for (final feature in GuardedFeature.values) ...[
            const SizedBox(height: AppSpacing.md),
            _FeatureCard(
              feature: feature,
              driver: driver,
              supported: feature.supports(selected),
              enabled: service.enabled(feature, selected),
              onChanged: _busy || (!feature.supports(selected) && !service.enabled(feature, selected))
                  ? null
                  : (value) => _save(feature, value),
            ),
          ],
          if (_saving != null) const ProgressBar(),
          if (_saved) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(l10n.dbGuardChanged, style: context.bodyStrong),
          ],
          if (separate) ...[
            const SizedBox(height: AppSpacing.md),
            Text(l10n.dbGuardAccount, style: context.bodyStrong),
            Text(l10n.dbGuardAccountHelp),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(
              label: l10n.dbGuardUser,
              controller: _reader,
              enabled: !_busy,
              onChanged: (_) => setState(_clear),
            ),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(
              label: l10n.dbGuardPassword,
              controller: _password,
              obscureText: true,
              enabled: !_busy,
              onChanged: (_) => setState(_clear),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                AppButton(label: l10n.dbGuardSaveAccount, onPressed: _busy ? null : () => _account(remove: false)),
                AppButton(
                  label: l10n.dbGuardRemove,
                  isPrimary: false,
                  onPressed: _busy ? null : () => _account(remove: true),
                ),
              ],
            ),
            if (_changedReader case final changed?) Text(changed ? l10n.dbGuardSaved : l10n.dbGuardRemoved),
          ],
          if (active.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text(l10n.dbGuardTestHelp),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(
              label: l10n.dbGuardTable,
              controller: _table,
              enabled: !_busy,
              hint: switch (driver) {
                DatabaseDriver.postgreSQL => 'public.clientes',
                DatabaseDriver.sqlAnywhere => 'DBA.Clientes',
                _ => 'dbo.Clientes',
              },
              onChanged: (_) => setState(_clear),
            ),
            const SizedBox(height: AppSpacing.sm),
            AppTextField(
              label: l10n.dbGuardToken,
              controller: _token,
              enabled: !_busy,
              obscureText: true,
              onChanged: (_) => setState(_clear),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final feature in active)
                  AppButton(
                    label: feature == GuardedFeature.describe ? l10n.dbGuardRunDescribe : l10n.dbGuardRunRead,
                    isLoading: _testing == feature,
                    onPressed: _busy ? null : () => _test(feature),
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          if (_failure case final code?)
            InfoBar(
              title: Text(switch (code) {
                'GUARD_READER' => l10n.dbGuardReaderError,
                'GUARD_RESTRICTED' => l10n.dbGuardRestrictedError,
                'GUARD_SAVE' => l10n.dbGuardSaveError,
                'GUARD_RESTORE' => l10n.dbGuardRestoreError,
                'GUARD_INPUT' => l10n.dbGuardInputError,
                'GUARD_CONFIG' => l10n.dbGuardConfigError,
                'GUARD_SESSION' => l10n.dbGuardSessionError,
                _ => l10n.dbGuardFailed,
              }),
              severity: InfoBarSeverity.error,
              isLong: true,
            ),
          if (_result case final result?)
            InfoBar(
              title: Text(result.columns.isEmpty ? l10n.dbGuardReadOk : l10n.dbGuardColumns(result.columns.length)),
              content: result.columns.isNotEmpty
                  ? SelectableText(result.columns.join('\n'))
                  : result.rows == 0
                  ? Text(l10n.dbGuardEmpty)
                  : null,
              severity: InfoBarSeverity.success,
              isLong: true,
            ),
        ],
      ),
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({
    required this.driver,
    required this.feature,
    required this.supported,
    required this.enabled,
    required this.onChanged,
  });
  final DatabaseDriver driver;
  final GuardedFeature feature;
  final bool supported;
  final bool enabled;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final describe = feature == GuardedFeature.describe;
    final title = describe ? l10n.dbGuardDescribe : l10n.dbGuardRead;
    final engine = driver.displayName;
    final original = driver == (describe ? DatabaseDriver.sqlServer : DatabaseDriver.postgreSQL);
    return AppCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: context.bodyStrong),
                Text(describe ? l10n.dbGuardDescription : l10n.dbGuardReadDescription),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  !supported && describe && driver == DatabaseDriver.postgreSQL
                      ? l10n.dbGuardPg
                      : !supported
                      ? l10n.dbGuardUnsupported(
                          describe ? 'SQL Anywhere, SQL Server' : 'SQL Anywhere, SQL Server, PostgreSQL',
                        )
                      : original
                      ? l10n.dbGuardSupported(engine)
                      : l10n.dbGuardConditional(engine),
                  style: context.captionStrong,
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Semantics(
            label: title,
            child: ToggleSwitch(checked: enabled, onChanged: onChanged),
          ),
        ],
      ),
    );
  }
}
