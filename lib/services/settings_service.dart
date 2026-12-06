import 'dart:convert';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'nook_database.dart';

class SettingsService extends ChangeNotifier {
  SettingsService._();
  static final SettingsService instance = SettingsService._();

  static const Set<String> supportedCurrencies = {'TWD', 'JPY', 'KRW', 'USD'};
  static const int maxSearchHistoryCount = 15;

  ThemeMode _themeMode = ThemeMode.dark;
  String _defaultCurrency = 'TWD';
  double _duplicateAlertThreshold = 0.80; // 0.0 ~ 1.0 (0% ~ 100%)
  final List<String> _searchHistory = [];

  ThemeMode get themeMode => _themeMode;
  String get defaultCurrency => _defaultCurrency;
  double get duplicateAlertThreshold => _duplicateAlertThreshold;
  List<String> get searchHistory => List.unmodifiable(_searchHistory);

  Future<File> _getSettingsFile() async {
    final dir = await NookDatabase.instance.getStorageDir();
    return File(p.join(dir.path, 'app_settings.json'));
  }

  Future<void> load() async {
    try {
      final file = await _getSettingsFile();
      if (!await file.exists()) return;

      final raw = await file.readAsString();
      final map = jsonDecode(raw) as Map<String, dynamic>;

      final modeStr = map['themeMode'] as String?;
      switch (modeStr) {
        case 'light':
          _themeMode = ThemeMode.light;
        case 'system':
          _themeMode = ThemeMode.system;
        case 'dark':
        default:
          _themeMode = ThemeMode.dark;
      }

      final currency = map['defaultCurrency'] as String?;
      if (currency != null && supportedCurrencies.contains(currency)) {
        _defaultCurrency = currency;
      }

      final threshold = (map['duplicateAlertThreshold'] as num?)?.toDouble();
      if (threshold != null) {
        _duplicateAlertThreshold = threshold.clamp(0.0, 1.0);
      }

      final rawHistory = map['searchHistory'];
      if (rawHistory is List) {
        _searchHistory
          ..clear()
          ..addAll(
            rawHistory
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .take(maxSearchHistoryCount),
          );
      }
    } catch (_) {
      // 讀取失敗時維持預設值
    }
  }

  Future<void> _save() async {
    try {
      final file = await _getSettingsFile();
      final modeStr = switch (_themeMode) {
        ThemeMode.light => 'light',
        ThemeMode.system => 'system',
        ThemeMode.dark => 'dark',
      };
      final data = {
        'themeMode': modeStr,
        'defaultCurrency': _defaultCurrency,
        'duplicateAlertThreshold': _duplicateAlertThreshold,
        'searchHistory': _searchHistory,
      };
      await file.writeAsString(jsonEncode(data));
    } catch (_) {}
  }

  Future<void> addSearchHistory(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return;
    _searchHistory.removeWhere((e) => e.toLowerCase() == clean.toLowerCase());
    _searchHistory.insert(0, clean);
    if (_searchHistory.length > maxSearchHistoryCount) {
      _searchHistory.removeRange(maxSearchHistoryCount, _searchHistory.length);
    }
    notifyListeners();
    await _save();
  }

  Future<void> removeSearchHistory(String query) async {
    final removed = _searchHistory.remove(query);
    if (!removed) return;
    notifyListeners();
    await _save();
  }

  Future<void> clearSearchHistory() async {
    if (_searchHistory.isEmpty) return;
    _searchHistory.clear();
    notifyListeners();
    await _save();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    await _save();
  }

  Future<void> setDefaultCurrency(String currency) async {
    if (!supportedCurrencies.contains(currency) ||
        _defaultCurrency == currency) {
      return;
    }
    _defaultCurrency = currency;
    notifyListeners();
    await _save();
  }

  Future<void> setDuplicateAlertThreshold(double value) async {
    final clamped = value.clamp(0.0, 1.0);
    if ((_duplicateAlertThreshold - clamped).abs() < 0.001) return;
    _duplicateAlertThreshold = clamped;
    notifyListeners();
    await _save();
  }

  Future<void> resetToDefaults() async {
    _themeMode = ThemeMode.dark;
    _defaultCurrency = 'TWD';
    _duplicateAlertThreshold = 0.80;
    notifyListeners();
    await _save();
  }
}