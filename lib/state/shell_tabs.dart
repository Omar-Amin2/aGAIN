import 'package:flutter/foundation.dart';

import '../screens/main_shell.dart' show AppTab;

/// A way to switch the shell's tab from a screen pushed over it (or from a
/// notification tap), where [MainShell.goTo] has no shell above it. The shell
/// listens, and takes the tab asked for once.
class ShellTabs extends ChangeNotifier {
  AppTab? _pending;

  /// Asks the shell to show [tab].
  void show(AppTab tab) {
    _pending = tab;
    notifyListeners();
  }

  /// The tab asked for and not yet shown, once; null after that.
  AppTab? take() {
    final tab = _pending;
    _pending = null;
    return tab;
  }
}
