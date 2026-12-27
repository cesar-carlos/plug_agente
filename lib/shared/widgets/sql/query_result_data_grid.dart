import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart';
// PlutoGrid 8.1 uses SDK Material widgets and requires ancestors of those exact types.
// ignore: deprecated_member_use, migrate_design_widgets
import 'package:flutter/material.dart' as material;
import 'package:flutter_localizations/flutter_localizations.dart' as sdk;
import 'package:material_ui/material_ui.dart' as mui;
import 'package:plug_agente/core/theme/theme.dart';
import 'package:plug_agente/l10n/app_localizations.dart';
import 'package:plug_agente/shared/widgets/common/feedback/centered_message.dart';
import 'package:plug_agente/shared/widgets/sql/query_result_column_type.dart';
import 'package:plug_agente/shared/widgets/sql/sql_visual_identity.dart';
import 'package:pluto_grid/pluto_grid.dart';
import 'package:syncfusion_flutter_datagrid/datagrid.dart' as sf;
import 'package:syncfusion_localizations/syncfusion_localizations.dart';

part 'syncfusion_query_result_grid.dart';

/// Above this row count, sorting/filtering are disabled to avoid main-thread spikes.
const int kQueryResultHeavyRowThreshold = 10000;
const double _columnControlsWidth = 40;
const _useSyncfusion = bool.fromEnvironment('PLAYGROUND_USE_SYNCFUSION');

double _scaledGridExtent(BuildContext context, double base) {
  final scaler = MediaQuery.textScalerOf(context);
  final factor = (scaler.scale(base) / base).clamp(1.0, 1.45);
  return base * factor;
}

class QueryResultDataGrid extends StatefulWidget {
  const QueryResultDataGrid({
    required this.data,
    super.key,
    this.columnMetadata,
    this.dataRevision = 0,
  });

  final List<Map<String, dynamic>> data;
  final List<Map<String, dynamic>>? columnMetadata;
  final int dataRevision;

  @override
  State<QueryResultDataGrid> createState() => _QueryResultGridState.forBuild();
}

abstract class _QueryResultGridState extends State<QueryResultDataGrid> {
  _QueryResultGridState();

  factory _QueryResultGridState.forBuild() => _useSyncfusion ? _SyncfusionGridState() : _PlutoGridState();

  List<String> _keys = [];
  int _generation = 0;
  bool _isHeavyDataset = false;

  bool get _ready;
  void _reset(List<String> keys, Map<String, Map<String, dynamic>> metadata);
  void _refresh(int received);

  @override
  void initState() {
    super.initState();
    _updateResults();
  }

  @override
  void didUpdateWidget(QueryResultDataGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data, widget.data) ||
        oldWidget.dataRevision != widget.dataRevision ||
        !identical(oldWidget.columnMetadata, widget.columnMetadata)) {
      _updateResults(
        metadataChanged: !identical(oldWidget.columnMetadata, widget.columnMetadata),
        received: widget.dataRevision - oldWidget.dataRevision,
      );
    }
  }

  void _updateResults({bool metadataChanged = false, int received = 0}) {
    final keys = widget.data.isEmpty ? <String>[] : widget.data.first.keys.toList();
    final heavy = widget.data.length > kQueryResultHeavyRowThreshold;
    if (_ready && !metadataChanged && heavy == _isHeavyDataset && listEquals(keys, _keys)) {
      _refresh(received);
      return;
    }
    _keys = keys;
    _isHeavyDataset = heavy;
    _generation++;
    _reset(keys, _buildColumnMetadataIndex(widget.columnMetadata));
  }

  @override
  Widget build(BuildContext context) {
    if (_keys.isEmpty) {
      final l10n = AppLocalizations.of(context)!;
      return CenteredMessage(
        title: l10n.queryNoResults,
        message: l10n.queryNoResultsMessage,
        icon: FluentIcons.table,
      );
    }
    return _buildGrid(context);
  }

  Widget _buildGrid(BuildContext context);

  ({int retained, int dropped})? _windowChange(
    int received,
    int previousLength,
    Object? Function(int row, int column) valueAt,
  ) {
    final retained = widget.data.length - received;
    final dropped = previousLength - retained;
    if (received <= 0 || retained <= 0 || dropped < 0) return null;

    // The provider mutates its list in place. A revision alone cannot prove
    // that the overlapping values are unchanged.
    for (var i = 0; i < retained; i++) {
      final row = widget.data[i];
      for (var j = 0; j < _keys.length; j++) {
        if (!identical(valueAt(dropped + i, j), row[_keys[j]])) return null;
      }
    }
    return (retained: retained, dropped: dropped);
  }
}

class _PlutoGridState extends _QueryResultGridState {
  List<PlutoColumn> _columns = [];
  List<PlutoRow> _rows = [];
  PlutoGridStateManager? _stateManager;

  @override
  bool get _ready => _stateManager != null;

  @override
  void _reset(List<String> keys, Map<String, Map<String, dynamic>> metadata) {
    _stateManager = null;
    _columns = _createColumns(keys, metadata);
    _rows = _createRows(widget.data, keys);
  }

  @override
  void _refresh(int received) {
    final manager = _stateManager;
    if (manager == null) return;
    if (_advanceWindow(manager, received)) return;

    manager.removeAllRows(notify: false);
    manager.appendRows(_createRows(widget.data, _keys));
    if (manager.hasFilter) manager.setFilterWithFilterRows(manager.filterRows);
    for (final column in _columns) {
      if (column.sort.isAscending) manager.sortAscending(column);
      if (column.sort.isDescending) manager.sortDescending(column);
    }
  }

  bool _advanceWindow(PlutoGridStateManager manager, int received) {
    if (manager.hasFilter || manager.hasSortedColumn) return false;
    final previous = manager.refRows;
    final change = _windowChange(received, previous.length, (i, j) => previous[i].cells[_keys[j]]?.value);
    if (change == null) return false;
    if (change.dropped > 0) manager.removeRows(previous.take(change.dropped).toList(), notify: false);
    manager.appendRows(_createRows(widget.data.skip(change.retained), _keys));
    return true;
  }

  List<PlutoRow> _createRows(Iterable<Map<String, dynamic>> data, List<String> keys) {
    return data.map((row) {
      return PlutoRow(cells: {for (final key in keys) key: PlutoCell(value: row[key])});
    }).toList();
  }

  List<PlutoColumn> _createColumns(List<String> keys, Map<String, Map<String, dynamic>> metadataByName) {
    return keys.map((key) {
      final metadata = metadataByName[key.toLowerCase()];
      return PlutoColumn(
        title: metadata?['name'] as String? ?? key,
        field: key,
        type: const QueryResultColumnType(),
        readOnly: true,
        enableEditingMode: false,
        enableColumnDrag: false,
        enableSorting: !_isHeavyDataset,
        enableFilterMenuItem: !_isHeavyDataset,
        enableHideColumnMenuItem: false,
        enableSetColumnsMenuItem: false,
        width: _calculateColumnWidth(key, metadata),
        titleTextAlign: PlutoColumnTextAlign.center,
        formatter: (value) => value?.toString() ?? '',
      );
    }).toList();
  }

  @override
  Widget _buildGrid(BuildContext context) {
    final colors = context.appColors;
    final rowHeight = _scaledGridExtent(context, SqlVisualIdentity.queryResultDataGridRowHeight);
    final headerHeight = _scaledGridExtent(context, SqlVisualIdentity.queryResultDataGridHeaderRowHeight);
    final style =
        (colors.brightness == Brightness.dark ? const PlutoGridStyleConfig.dark() : const PlutoGridStyleConfig())
            .copyWith(
              gridBackgroundColor: colors.surfaceCard,
              rowColor: colors.surfaceCard,
              activatedColor: Color.alphaBlend(colors.selectedFill, colors.surfaceCard),
              activatedBorderColor: colors.brand,
              borderColor: colors.border,
              gridBorderColor: colors.border,
              iconColor: colors.textSecondary,
              disabledIconColor: colors.disabled,
              rowHeight: rowHeight,
              columnHeight: headerHeight,
              columnFilterHeight: headerHeight,
              defaultCellPadding: SqlVisualIdentity.queryResultDataGridCellPadding,
              defaultColumnTitlePadding: SqlVisualIdentity.queryResultDataGridHeaderPadding.copyWith(
                right: SqlVisualIdentity.queryResultDataGridHeaderPadding.right + _columnControlsWidth,
              ),
              cellTextStyle: context.bodyText,
              columnTextStyle: context.bodyStrong,
            );
    // Fluent 4.18 registers material_ui delegates. PlutoGrid's SDK TextField
    // requires the SDK delegate with the current app locale.
    return Localizations.override(
      context: context,
      // ignore: deprecated_member_use
      delegates: const [sdk.GlobalMaterialLocalizations.delegate],
      child: material.Theme(
        data: material.ThemeData(
          useMaterial3: false,
          brightness: colors.brightness,
          colorSchemeSeed: colors.brand,
          fontFamily: context.bodyText.fontFamily,
        ),
        child: material.Material(
          color: colors.surfaceCard,
          child: PlutoGrid(
            key: ValueKey(_generation),
            columns: _columns,
            rows: _rows,
            mode: PlutoGridMode.readOnly,
            onLoaded: (event) {
              _stateManager = event.stateManager;
              event.stateManager.setSelectingMode(PlutoGridSelectingMode.none);
              event.stateManager.setShowColumnFilter(!_isHeavyDataset);
            },
            configuration: PlutoGridConfiguration(
              localeText: Localizations.localeOf(context).languageCode == 'pt'
                  ? const PlutoGridLocaleText.brazilianPortuguese()
                  : const PlutoGridLocaleText(),
              style: style,
            ),
          ),
        ),
      ),
    );
  }
}

double _calculateColumnWidth(
  String columnName,
  Map<String, dynamic>? metadata,
) {
  const minWidth = 80.0;
  const maxWidth = 300.0;
  const padding = 32.0 + _columnControlsWidth;
  const charWidth = 8.0;

  final columnDisplayName = metadata?['name'] as String? ?? columnName;
  final nameWidth = columnDisplayName.length * charWidth + padding;

  double? sizeWidth;
  if (metadata != null) {
    final length = _extractLength(metadata['length']);
    if (length != null && length > 0) {
      final effectiveLength = length > 50 ? 50 : length;
      sizeWidth = effectiveLength * charWidth + padding;
    }
  }

  var finalWidth = nameWidth;
  if (sizeWidth != null && sizeWidth > finalWidth) {
    finalWidth = sizeWidth;
  }

  if (finalWidth < minWidth) {
    finalWidth = minWidth;
  }
  if (finalWidth > maxWidth) {
    finalWidth = maxWidth;
  }

  return finalWidth;
}

int? _extractLength(dynamic lengthValue) {
  if (lengthValue == null) return null;

  if (lengthValue is int) {
    return lengthValue;
  }

  if (lengthValue is String) {
    return int.tryParse(lengthValue);
  }

  return int.tryParse(lengthValue.toString());
}

Map<String, Map<String, dynamic>> _buildColumnMetadataIndex(
  List<Map<String, dynamic>>? columnMetadata,
) {
  if (columnMetadata == null || columnMetadata.isEmpty) {
    return {};
  }
  final out = <String, Map<String, dynamic>>{};
  for (final col in columnMetadata) {
    final name = col['name'] as String?;
    if (name == null || name.isEmpty) {
      continue;
    }
    out[name.toLowerCase()] = col;
  }
  return out;
}
