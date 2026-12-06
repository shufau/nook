import 'dart:io';
import 'package:material_ui/material_ui.dart';
import '../services/backup_service.dart';
import '../services/nook_database.dart';
import '../services/exchange_rate_service.dart';
import '../services/settings_service.dart';
import '../services/vector_cache.dart';
import '../widgets/tag_management_sheet.dart';
import '../widgets/trash_bin_sheet.dart';

class SettingsScreen extends StatefulWidget {
  final VoidCallback onDatabaseChanged;

  const SettingsScreen({
    super.key,
    required this.onDatabaseChanged,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _storageSizeText = '計算中...';
  int _trashCount = 0;
  bool _isBackingUp = false;
  bool _isRefreshingRate = false;

  @override
  void initState() {
    super.initState();
    _calculateStorageSize();
    _loadTrashCount();
  }

  Future<void> _loadTrashCount() async {
    final cnt = await NookDatabase.instance.getTrashCount();
    if (mounted) {
      setState(() => _trashCount = cnt);
    }
  }

  Future<void> _openTrashBin() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TrashBinSheet(
        onTrashChanged: () async {
          await _loadTrashCount();
          await _calculateStorageSize();
          widget.onDatabaseChanged();
          if (mounted) setState(() {});
        },
      ),
    );
    await _loadTrashCount();
    await _calculateStorageSize();
  }

  Future<void> _calculateStorageSize() async {
    try {
      final imgDir = await NookDatabase.instance.getImagesDir();
      int totalBytes = 0;
      if (await imgDir.exists()) {
        await for (final entity in imgDir.list(followLinks: false)) {
          if (entity is File) {
            totalBytes += await entity.length();
          }
        }
      }
      if (!mounted) return;
      setState(() {
        if (totalBytes < 1024) {
          _storageSizeText = '$totalBytes B';
        } else if (totalBytes < 1024 * 1024) {
          _storageSizeText = '${(totalBytes / 1024).toStringAsFixed(1)} KB';
        } else {
          _storageSizeText =
              '${(totalBytes / (1024 * 1024)).toStringAsFixed(2)} MB';
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _storageSizeText = '無法取得');
      }
    }
  }

  Future<void> _refreshRates() async {
    setState(() => _isRefreshingRate = true);
    try {
      await ExchangeRateService.instance.ensureRatesLoaded();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已確認並更新最新匯率')),
      );
    } finally {
      if (mounted) setState(() => _isRefreshingRate = false);
    }
  }

  Future<void> _openTagManager() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TagManagementSheet(
        onTagsUpdated: () {
          widget.onDatabaseChanged();
          if (mounted) setState(() {});
        },
      ),
    );
  }

  Future<void> _handleExportBackup() async {
    setState(() => _isBackingUp = true);
    try {
      final path = await BackupService.exportBackupZip();
      if (!mounted) return;
      if (path != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('備份 ZIP 已產生，可儲存至雲端或電腦保存')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('匯出失敗：$e')),
      );
    } finally {
      if (mounted) setState(() => _isBackingUp = false);
    }
  }

  Future<void> _handleImportBackup() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('匯入備份還原'),
        content: const Text(
          '匯入 ZIP 備份檔將會覆蓋目前的資料庫與圖片並重建向量快取，確定要繼續嗎？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('選擇備份檔'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _isBackingUp = true);
    try {
      final count = await BackupService.importBackupZip();
      if (!mounted) return;
      if (count != null) {
        widget.onDatabaseChanged();
        await _calculateStorageSize();
        await _loadTrashCount();
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('還原成功！已載入 $count 筆資料與向量快取')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('匯入失敗：$e')),
      );
    } finally {
      if (mounted) setState(() => _isBackingUp = false);
    }
  }

  Future<void> _confirmResetSettings() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('恢復預設設定'),
        content: const Text(
          '確定要將主題、預設貨幣與重複提醒靈敏度恢復為初始預設值嗎？（不會影響已儲存的收藏資料）',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('確認恢復'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await SettingsService.instance.resetToDefaults();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已恢復為預設設定')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsService.instance;
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF161B24) : Colors.white;
    final subTextColor =
        isDark ? Colors.white60 : const Color(0xFF4B5563);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.08);

    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final pct = (settings.duplicateAlertThreshold * 100).round();
        final rateSvc = ExchangeRateService.instance;

        return Scaffold(
          appBar: AppBar(
            title: const Text(
              '設定',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 32),
            children: [
              // ==================== 一、外觀顯示 ====================
              _sectionHeader('外觀顯示', subTextColor),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.palette_outlined,
                          size: 20,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          '主題模式',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '選擇應用程式的顯示外觀，或自動跟隨系統深淺色設定',
                      style: TextStyle(fontSize: 12.5, color: subTextColor),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ThemeMode>(
                        segments: const [
                          ButtonSegment<ThemeMode>(
                            value: ThemeMode.dark,
                            icon: Icon(Icons.dark_mode_outlined, size: 17),
                            label: Text('深色'),
                          ),
                          ButtonSegment<ThemeMode>(
                            value: ThemeMode.light,
                            icon: Icon(Icons.light_mode_outlined, size: 17),
                            label: Text('淺色'),
                          ),
                          ButtonSegment<ThemeMode>(
                            value: ThemeMode.system,
                            icon: Icon(Icons.brightness_auto_outlined, size: 17),
                            label: Text('依照系統'),
                          ),
                        ],
                        selected: {settings.themeMode},
                        onSelectionChanged: (selection) {
                          if (selection.isNotEmpty) {
                            settings.setThemeMode(selection.first);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              // ==================== 二、一般偏好 ====================
              _sectionHeader('一般偏好', subTextColor),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.tune_rounded,
                          size: 20,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            '重複提醒靈敏度（門檻）',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.primary.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$pct%',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: colorScheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '當辨識相似度達到 $pct% 以上時，顯示重複收藏警示（數值越低越容易觸發提醒）',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: subTextColor,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Text(
                          '0%',
                          style: TextStyle(fontSize: 11.5, color: subTextColor),
                        ),
                        Expanded(
                          child: Slider(
                            value: settings.duplicateAlertThreshold,
                            min: 0.0,
                            max: 1.0,
                            divisions: 100,
                            label: '$pct%',
                            onChanged: (val) =>
                                settings.setDuplicateAlertThreshold(val),
                          ),
                        ),
                        Text(
                          '100%',
                          style: TextStyle(fontSize: 11.5, color: subTextColor),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _presetChip(
                          label: '60% 寬鬆',
                          selected: pct == 60,
                          onTap: () =>
                              settings.setDuplicateAlertThreshold(0.60),
                        ),
                        _presetChip(
                          label: '75% 平衡',
                          selected: pct == 75,
                          onTap: () =>
                              settings.setDuplicateAlertThreshold(0.75),
                        ),
                        _presetChip(
                          label: '80% 預設',
                          selected: pct == 80,
                          onTap: () =>
                              settings.setDuplicateAlertThreshold(0.80),
                        ),
                        _presetChip(
                          label: '90% 嚴格',
                          selected: pct == 90,
                          onTap: () =>
                              settings.setDuplicateAlertThreshold(0.90),
                        ),
                      ],
                    ),

                    Divider(height: 28, color: borderColor),

                    Row(
                      children: [
                        Icon(
                          Icons.currency_exchange_rounded,
                          size: 20,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '新增收藏預設貨幣',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '建立新收藏時的預設幣別選項',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: subTextColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        DropdownButton<String>(
                          value: settings.defaultCurrency,
                          underline: const SizedBox.shrink(),
                          borderRadius: BorderRadius.circular(14),
                          items: ExchangeRateService.currencies
                              .map(
                                (c) => DropdownMenuItem<String>(
                                  value: c.code,
                                  child: Text(
                                    c.label,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (val) {
                            if (val != null) {
                              settings.setDefaultCurrency(val);
                            }
                          },
                        ),
                      ],
                    ),

                    Divider(height: 28, color: borderColor),

                    Row(
                      children: [
                        Icon(
                          Icons.sync_rounded,
                          size: 20,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '外幣換算參考匯率',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${rateSvc.formatPriceWithTwd(100, 'JPY')}  •  ${rateSvc.formatPriceWithTwd(1, 'USD')}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: subTextColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: _isRefreshingRate ? null : _refreshRates,
                          child: _isRefreshingRate
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text('更新匯率'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              // ==================== 三、資料與管理 ====================
              _sectionHeader('資料與管理', subTextColor),
              Container(
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(
                        Icons.delete_sweep_outlined,
                        color: colorScheme.primary,
                      ),
                      title: const Text(
                        '垃圾桶',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '目前有 $_trashCount 筆項目 • 滿 30 天自動永久刪除',
                        style: TextStyle(fontSize: 12.5, color: subTextColor),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: _openTrashBin,
                    ),
                    Divider(height: 1, indent: 56, color: borderColor),
                    ListTile(
                      leading: Icon(
                        Icons.sell_outlined,
                        color: colorScheme.primary,
                      ),
                      title: const Text(
                        '標籤管理與批量分類',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '新增、重新命名、合併或刪除標籤',
                        style: TextStyle(fontSize: 12.5, color: subTextColor),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: _openTagManager,
                    ),
                    Divider(height: 1, indent: 56, color: borderColor),
                    ListTile(
                      leading: Icon(
                        Icons.upload_file_rounded,
                        color: colorScheme.primary,
                      ),
                      title: const Text(
                        '匯出 ZIP 完整備份',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '打包資料庫與所有收藏照片以便保存',
                        style: TextStyle(fontSize: 12.5, color: subTextColor),
                      ),
                      trailing: _isBackingUp
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.chevron_right_rounded),
                      onTap: _isBackingUp ? null : _handleExportBackup,
                    ),
                    Divider(height: 1, indent: 56, color: borderColor),
                    ListTile(
                      leading: Icon(
                        Icons.download_for_offline_outlined,
                        color: colorScheme.primary,
                      ),
                      title: const Text(
                        '匯入 ZIP 備份還原',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '從備份檔還原收藏紀錄並重建向量快取',
                        style: TextStyle(fontSize: 12.5, color: subTextColor),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: _isBackingUp ? null : _handleImportBackup,
                    ),
                    Divider(height: 1, indent: 56, color: borderColor),
                    ListTile(
                      leading: Icon(
                        Icons.storage_rounded,
                        color: colorScheme.primary,
                      ),
                      title: const Text(
                        '本機收藏與圖片空間',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '已建立 ${NookVectorCache.instance.count} 筆向量索引 • 圖片佔用 $_storageSizeText',
                        style: TextStyle(fontSize: 12.5, color: subTextColor),
                      ),
                      trailing: IconButton(
                        tooltip: '重新計算容量',
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                        onPressed: _calculateStorageSize,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              // ==================== 四、其他 ====================
              _sectionHeader('其他', subTextColor),
              Container(
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(
                        Icons.restore_rounded,
                        color: colorScheme.primary,
                      ),
                      title: const Text(
                        '恢復預設設定',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '重設主題模式、預設貨幣與重複提醒靈敏度',
                        style: TextStyle(fontSize: 12.5, color: subTextColor),
                      ),
                      onTap: _confirmResetSettings,
                    ),
                    Divider(height: 1, indent: 56, color: borderColor),
                    ListTile(
                      leading: Icon(
                        Icons.info_outline_rounded,
                        color: colorScheme.primary,
                      ),
                      title: const Text(
                        'NOOK 離線收藏辨識器',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '版本 1.1.0 • 完全離線本機向量比對與資料管理',
                        style: TextStyle(fontSize: 12.5, color: subTextColor),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _sectionHeader(String title, Color color) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Widget _presetChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: selected,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onTap(),
    );
  }
}