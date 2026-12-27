import 'package:fluent_ui/fluent_ui.dart';

/// Item for [AppFluentTabView] (icon, label, body).
class AppFluentTabItem {
  const AppFluentTabItem({
    required this.icon,
    required this.text,
    required this.body,
    this.tooltip,
  });

  final IconData icon;
  final String text;
  final Widget body;

  /// Hover label when [text] is abbreviated or may ellipsize.
  final String? tooltip;
}

/// Fluent `TabView` wrapper for consistent tabbed surfaces (settings, dashboard).
///
/// When there is only one item, the tab strip is omitted and the body is shown
/// directly to avoid a redundant single tab.
///
/// Section tabs are not documents: close buttons stay hidden (`onClosed` is
/// null) and browser-style shortcuts stay off so host pages keep Ctrl+T / Ctrl+W.
/// Labels size to content, ellipsize, and the strip scrolls when they no longer
/// fit, including four tabs at the main window minimum width.
class AppFluentTabView extends StatefulWidget {
  const AppFluentTabView({
    required this.currentIndex,
    required this.onChanged,
    required this.items,
    super.key,
  });

  final int currentIndex;
  final ValueChanged<int> onChanged;
  final List<AppFluentTabItem> items;

  @override
  State<AppFluentTabView> createState() => _AppFluentTabViewState();
}

class _AppFluentTabViewState extends State<AppFluentTabView> {
  late final TabViewController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TabViewController(initialTabs: _tabs(), initialIndex: _index);
  }

  int get _index => widget.items.isEmpty ? 0 : widget.currentIndex.clamp(0, widget.items.length - 1);

  @override
  void didUpdateWidget(AppFluentTabView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items != widget.items) _controller.replaceTabs(_tabs());
    if (widget.items.isNotEmpty) _controller.select(_index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.length <= 1) {
      if (items.isEmpty) {
        return const SizedBox.shrink();
      }
      return KeyedSubtree(
        key: const ValueKey('app_fluent_tab_view_single'),
        child: items.first.body,
      );
    }
    return TabView(
      controller: _controller,
      onChanged: widget.onChanged,
      shortcutsEnabled: false,
      tabWidthBehavior: TabWidthBehavior.sizeToContent,
      closeButtonVisibility: CloseButtonVisibilityMode.never,
    );
  }

  List<Tab> _tabs() => [
    for (final item in widget.items)
      Tab(
        icon: Icon(item.icon),
        semanticLabel: item.text,
        text: _tabLabel(item),
        body: item.body,
      ),
  ];

  Widget _tabLabel(AppFluentTabItem item) {
    final label = Text(
      item.text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final tooltip = item.tooltip;
    if (tooltip == null || tooltip == item.text) {
      return label;
    }
    return Tooltip(message: tooltip, child: label);
  }
}
