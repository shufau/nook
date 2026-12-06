import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class SupportedCurrency {
  final String code;
  final String label;
  final String symbol;

  const SupportedCurrency({
    required this.code,
    required this.label,
    required this.symbol,
  });
}

class ExchangeRateService {
  ExchangeRateService._();
  static final ExchangeRateService instance = ExchangeRateService._();

  static const List<SupportedCurrency> currencies = [
    SupportedCurrency(code: 'TWD', label: '新台幣 (TWD)', symbol: 'NT\$'),
    SupportedCurrency(code: 'JPY', label: '日幣 (JPY)', symbol: '¥'),
    SupportedCurrency(code: 'KRW', label: '韓元 (KRW)', symbol: '₩'),
    SupportedCurrency(code: 'USD', label: '美金 (USD)', symbol: 'US\$'),
  ];

  /// 1 單位外幣可兌換多少新台幣（預設離線備援匯率）
  final Map<String, double> _twdPerUnit = {
    'TWD': 1.0,
    'JPY': 0.212,
    'KRW': 0.023,
    'USD': 32.0,
  };

  DateTime? _lastUpdated;
  bool _isFetching = false;

  DateTime? get lastUpdated => _lastUpdated;

  static SupportedCurrency getCurrencyInfo(String code) {
    return currencies.firstWhere(
      (c) => c.code == code,
      orElse: () => currencies.first,
    );
  }

  /// 載入本機快取匯率並於背景更新當下最新匯率
  Future<bool> ensureRatesLoaded({bool forceRefresh = false}) async {
    await _loadCachedRates();

    if (!forceRefresh &&
        _lastUpdated != null &&
        DateTime.now().difference(_lastUpdated!).inHours < 6) {
      return false;
    }

    return fetchLatestRates();
  }

  Future<File> _getCacheFile() async {
    final docs = await getApplicationDocumentsDirectory();
    final baseDir = Directory(p.join(docs.path, 'nook_data'));
    if (!await baseDir.exists()) {
      await baseDir.create(recursive: true);
    }
    return File(p.join(baseDir.path, 'exchange_rates.json'));
  }

  Future<void> _loadCachedRates() async {
    try {
      final file = await _getCacheFile();
      if (!await file.exists()) return;

      final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final rates = data['twd_per_unit'] as Map<String, dynamic>?;
      if (rates != null) {
        for (final entry in rates.entries) {
          final val = (entry.value as num).toDouble();
          if (val > 0) _twdPerUnit[entry.key] = val;
        }
      }
      final updatedStr = data['updated_at'] as String?;
      if (updatedStr != null) {
        _lastUpdated = DateTime.tryParse(updatedStr);
      }
    } catch (_) {}
  }

  Future<bool> fetchLatestRates() async {
    if (_isFetching) return false;
    _isFetching = true;

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(
        Uri.parse('https://open.er-api.com/v6/latest/TWD'),
      );
      final res = await req.close();
      if (res.statusCode != 200) return false;

      final body = await res.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      final rates = json['rates'] as Map<String, dynamic>?;
      if (rates == null) return false;

      bool updated = false;
      for (final code in ['JPY', 'KRW', 'USD']) {
        final perTwd = (rates[code] as num?)?.toDouble();
        if (perTwd != null && perTwd > 0) {
          _twdPerUnit[code] = 1.0 / perTwd;
          updated = true;
        }
      }

      if (updated) {
        _twdPerUnit['TWD'] = 1.0;
        _lastUpdated = DateTime.now();
        final cacheFile = await _getCacheFile();
        await cacheFile.writeAsString(
          jsonEncode({
            'updated_at': _lastUpdated!.toIso8601String(),
            'twd_per_unit': _twdPerUnit,
          }),
          flush: true,
        );
      }
      return updated;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
      _isFetching = false;
    }
  }

  /// 將指定金額換算為新台幣（供顯示與價格排序使用）
  double? toTwd(double? price, String currencyCode) {
    if (price == null) return null;
    final rate = _twdPerUnit[currencyCode] ?? 1.0;
    return price * rate;
  }

  /// 格式化原幣別金額（例如：¥2,500 或 US$18.5）
  String formatOriginalPrice(double price, String currencyCode) {
    final info = getCurrencyInfo(currencyCode);
    final formattedNum = _formatNumber(price);
    return '${info.symbol}$formattedNum';
  }

  /// 格式化含新台幣換算的完整字串（例如：¥2,500 (NTD$530)）
  String formatPriceWithTwd(double? price, String currencyCode) {
    if (price == null) return '未設定';
    final original = formatOriginalPrice(price, currencyCode);
    if (currencyCode == 'TWD') return original;

    final twdVal = toTwd(price, currencyCode) ?? price;
    final twdRounded = _formatNumber(twdVal.roundToDouble());
    return '$original (NTD\$$twdRounded)';
  }

  String _formatNumber(double value) {
    final isWhole = (value - value.roundToDouble()).abs() < 0.005;
    final raw = isWhole ? value.round().toString() : value.toStringAsFixed(2);
    final parts = raw.split('.');
    final intPart = parts[0].replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (m) => '${m[1]},',
    );
    return parts.length > 1 ? '$intPart.${parts[1]}' : intPart;
  }
}