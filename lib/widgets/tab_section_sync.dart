import 'package:flutter/material.dart';

/// Keeps the [DefaultTabController] above it and [section] in step,
/// whichever of them changes: tab i is [values]' i-th. It follows the tab
/// controller, not the tab bar's taps, so a swipe of the pages counts too.
/// The section is held outside the tabs (Routines' and Trends' controllers,
/// on the shell), so a tab bar built anew (Trends from 840 dp and back)
/// starts on it, and another tab can open one.
class TabSectionSync<T extends Enum> extends StatefulWidget {
  const TabSectionSync({super.key, required this.section, required this.values, required this.child});

  final ValueNotifier<T> section;
  final List<T> values;
  final Widget child;

  @override
  State<TabSectionSync<T>> createState() => _TabSectionSyncState<T>();
}

class _TabSectionSyncState<T extends Enum> extends State<TabSectionSync<T>> {
  TabController? _tabs;

  @override
  void initState() {
    super.initState();
    widget.section.addListener(_fromSection);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabs = DefaultTabController.of(context);
    if (tabs != _tabs) {
      _tabs?.removeListener(_fromTabs);
      _tabs = tabs..addListener(_fromTabs);
    }
  }

  @override
  void didUpdateWidget(TabSectionSync<T> old) {
    super.didUpdateWidget(old);
    if (old.section != widget.section) {
      old.section.removeListener(_fromSection);
      widget.section.addListener(_fromSection);
    }
  }

  @override
  void dispose() {
    widget.section.removeListener(_fromSection);
    _tabs?.removeListener(_fromTabs);
    super.dispose();
  }

  void _fromTabs() {
    final section = widget.values[_tabs!.index];
    if (widget.section.value != section) widget.section.value = section;
  }

  // Set from outside (the drawer, another tab's link): jump rather than
  // slide.
  void _fromSection() {
    final i = widget.values.indexOf(widget.section.value);
    if (_tabs != null && _tabs!.index != i) _tabs!.index = i;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
