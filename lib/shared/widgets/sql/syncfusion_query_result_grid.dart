part of 'query_result_data_grid.dart';

class _SyncfusionGridState extends _QueryResultGridState {
  _QueryResultSource? _source;
  final _widths = <String, double>{};
  final _titles = <String, String>{};

  @override
  bool get _ready => _source != null;

  @override
  void _reset(List<String> keys, Map<String, Map<String, dynamic>> metadata) {
    _source?.dispose();
    _source = _QueryResultSource(keys, widget.data);
    _titles.clear();
    _widths.clear();
    for (final key in keys) {
      final field = metadata[key.toLowerCase()];
      _titles[key] = field?['name'] as String? ?? key;
      _widths[key] = _calculateColumnWidth(key, field);
    }
  }

  @override
  void _refresh(int received) {
    final source = _source;
    if (source == null) return;
    final change = _windowChange(received, source.rows.length, source.valueAt);
    source.replaceWindow(widget.data, change);
  }

  @override
  void dispose() {
    _source?.dispose();
    super.dispose();
  }

  @override
  Widget _buildGrid(BuildContext context) {
    final colors = context.appColors;
    final source = _source;
    if (source == null) throw StateError('Missing SQL result source');
    return Localizations.override(
      context: context,
      delegates: const [SfGlobalLocalizations.delegate, mui.GlobalMaterialLocalizations.delegate],
      child: mui.Theme(
        data: mui.ThemeData(
          brightness: colors.brightness,
          colorSchemeSeed: colors.brand,
          fontFamily: context.bodyText.fontFamily,
        ),
        child: mui.Material(
          color: colors.surfaceCard,
          child: sf.SfDataGrid(
            key: ValueKey(_generation),
            source: source,
            selectionMode: sf.SelectionMode.single,
            navigationMode: sf.GridNavigationMode.cell,
            allowSorting: !_isHeavyDataset,
            allowTriStateSorting: true,
            allowFiltering: !_isHeavyDataset,
            allowColumnsResizing: true,
            onColumnResizeUpdate: (details) {
              setState(() => _widths[details.column.columnName] = details.width);
              return true;
            },
            rowHeight: _scaledGridExtent(context, SqlVisualIdentity.queryResultDataGridRowHeight),
            headerRowHeight: _scaledGridExtent(context, SqlVisualIdentity.queryResultDataGridHeaderRowHeight),
            columns: [
              for (final field in _widths.entries)
                sf.GridColumn(
                  columnName: field.key,
                  width: field.value,
                  minimumWidth: 80,
                  label: Center(
                    child: Text(
                      _titles[field.key] ?? field.key,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.bodyStrong,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QueryResultSource extends sf.DataGridSource {
  _QueryResultSource(this._keys, List<Map<String, dynamic>> data) {
    rows.addAll(data.map(_toRow));
  }

  final List<String> _keys;
  @override
  final List<sf.DataGridRow> rows = [];

  sf.DataGridRow _toRow(Map<String, dynamic> row) => sf.DataGridRow(
    cells: [
      for (final key in _keys) sf.DataGridCell<Object?>(columnName: key, value: row[key]),
    ],
  );

  Object? valueAt(int row, int column) => rows[row].getCells()[column].value;

  void replaceWindow(List<Map<String, dynamic>> data, ({int dropped, int retained})? change) {
    rows
      ..removeRange(0, change?.dropped ?? rows.length)
      ..addAll(data.skip(change?.retained ?? 0).map(_toRow));
    notifyDataSourceListeners();
  }

  @override
  int compare(sf.DataGridRow? a, sf.DataGridRow? b, sf.SortColumnDetails sortColumn) {
    final index = _keys.indexOf(sortColumn.name);
    if (index < 0) return super.compare(a, b, sortColumn);
    final order = const QueryResultColumnType().compare(a?.getCells()[index].value, b?.getCells()[index].value);
    return sortColumn.sortDirection == sf.DataGridSortDirection.descending ? -order : order;
  }

  @override
  sf.DataGridRowAdapter buildRow(sf.DataGridRow row) => sf.DataGridRowAdapter(
    cells: [
      for (final cell in row.getCells())
        Container(
          alignment: AlignmentDirectional.centerStart,
          padding: SqlVisualIdentity.queryResultDataGridCellPadding,
          child: Text(cell.value?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
    ],
  );
}
