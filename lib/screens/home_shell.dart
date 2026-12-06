import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'collection_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final GlobalKey<ScanScreenState> _scanKey = GlobalKey<ScanScreenState>();
  int _currentIndex = 0;
  DateTime? _lastBackPressed;

  void _refreshAll() {
    if (mounted) setState(() {});
  }

  Future<void> _handleSystemBack() async {
    if (_currentIndex != 0) {
      setState(() => _currentIndex = 0);
      return;
    }

    final scanState = _scanKey.currentState;
    if (scanState != null && scanState.isFrozenPhoto) {
      await scanState.resumeLiveCamera();
      return;
    }

    final now = DateTime.now();
    if (_lastBackPressed == null ||
        now.difference(_lastBackPressed!) > const Duration(seconds: 2)) {
      _lastBackPressed = now;
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('再按一次返回鍵離開'),
              duration: Duration(seconds: 2),
            ),
          );
      }
      return;
    }

    await SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleSystemBack();
      },
      child: Scaffold(
        body: IndexedStack(
          index: _currentIndex,
          children: [
            ScanScreen(
              key: _scanKey,
              onDatabaseChanged: _refreshAll,
              isActiveTab: _currentIndex == 0,
            ),
            CollectionScreen(onDatabaseChanged: _refreshAll),
            SettingsScreen(onDatabaseChanged: _refreshAll),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _currentIndex,
          backgroundColor: isDark ? const Color(0xFF131720) : Colors.white,
          onDestinationSelected: (idx) => setState(() => _currentIndex = idx),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.qr_code_scanner_outlined),
              selectedIcon: Icon(Icons.qr_code_scanner_rounded),
              label: '掃描辨識',
            ),
            NavigationDestination(
              icon: Icon(Icons.grid_view_outlined),
              selectedIcon: Icon(Icons.grid_view_rounded),
              label: '收藏庫',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings_rounded),
              label: '設定',
            ),
          ],
        ),
      ),
    );
  }
}