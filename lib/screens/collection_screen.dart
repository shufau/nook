import 'dart:io';
import 'package:material_ui/material_ui.dart';
import '../models/collection_item.dart';
import '../services/backup_service.dart';
import '../services/nook_database.dart';
import '../services/exchange_rate_service.dart';
import '../services/settings_service.dart';
import '../services/vector_cache.dart';
import '../widgets/add_edit_item_sheet.dart';
import '../widgets/match_result_card.dart';
import '../widgets/tag_management_sheet.dart';
import '../widgets/trash_bin_sheet.dart';

enum ItemSortOption {
  newestAdded('最新建立'),
  oldestAdded('最早建立'),
  purchaseDateDesc('購入日期：新 → 舊'),
  purchaseDateAsc('購入日期：舊 → 新'),
  priceDesc('價格：高 → 低（新台幣）'),
  priceAsc('價格：低 → 高（新台幣）'),
  nameAsc('名稱排序：A → Z');

  final String label;
  const ItemSortOption(this.label);
}

class CollectionScreen extends StatefulWidget {
  final VoidCallback onDatabaseChanged;

  const CollectionScreen({
    super.key,
    required this.onDatabaseChanged,
  });

  @override
  State<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends State<CollectionScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  String _searchQuery = '';
  bool _showSearchSuggestions = false;
  bool _hasSubmittedSearch = false;

  final Set<String> _selectedTags = {};
  List<String> _dbTags = [];
  int _trashCount = 0;
  bool _matchAllTags = true;
  bool _isTagFilterExpanded = false;
  ItemSortOption _sortOption = ItemSortOption.newestAdded;
  bool _isBackingUp = false;

  @override
  void initState() {
    super.initState();
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _reloadMetadata();
    ExchangeRateService.instance.ensureRatesLoaded().then((updated) {
      if (updated && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchFocusChanged() {
    if (mounted) {
      setState(() {
        _showSearchSuggestions = _searchFocusNode.hasFocus;
      });
    }
  }

  Future<void> _reloadMetadata() async {
    final tags = await NookDatabase.instance.getAllTags();
    final trashCnt = await NookDatabase.instance.getTrashCount();
    if (mounted) {
      setState(() {
        _dbTags = tags;
        _trashCount = trashCnt;
      });
    }
  }

  Future<void> _openTrashBin() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TrashBinSheet(
        onTrashChanged: () async {
          await _reloadMetadata();
          widget.onDatabaseChanged();
          if (mounted) setState(() {});
        },
      ),
    );
    await _reloadMetadata();
  }

  Future<void> _openTagManager() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TagManagementSheet(
        onTagsUpdated: () async {
          await _reloadMetadata();
          widget.onDatabaseChanged();
          if (mounted) setState(() {});
        },
      ),
    );
    await _reloadMetadata();
  }

  Future<void> _openBatchItemsForTag(String tagName) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BatchTagItemsSheet(tagName: tagName),
    );
    if (changed == true) {
      await _reloadMetadata();
      widget.onDatabaseChanged();
      if (mounted) setState(() {});
    }
  }

  Future<void> _openAddDialog() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AddEditItemSheet(),
    );
    if (saved == true) {
      await _reloadMetadata();
      widget.onDatabaseChanged();
      if (mounted) setState(() {});
    }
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
        await _reloadMetadata();
        widget.onDatabaseChanged();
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

  void _openDetail(CollectionItem item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => ItemDetailSheet(
        item: item,
        onEdit: () async {
          Navigator.of(sheetCtx).pop();
          final updated = await showModalBottomSheet<bool>(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) => AddEditItemSheet(existingItem: item),
          );
          if (updated == true) {
            await _reloadMetadata();
            widget.onDatabaseChanged();
            if (mounted) setState(() {});
          }
        },
        onDelete: () async {
          final confirmed = await showDialog<bool>(
            context: sheetCtx,
            builder: (dialogCtx) => AlertDialog(
              title: const Text('移至垃圾桶'),
              content: Text(
                '確定要將「${item.name}」移至垃圾桶嗎？\n項目將在垃圾桶保留 30 天，期間隨時可還原，逾時將自動永久刪除。',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => Navigator.of(dialogCtx).pop(true),
                  child: const Text('確認移入'),
                ),
              ],
            ),
          );
          if (confirmed != true) return;

          if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
          await NookDatabase.instance.moveToTrash(item);
          await _reloadMetadata();
          widget.onDatabaseChanged();
          if (mounted) {
            setState(() {});
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('已將「${item.name}」移至垃圾桶（30 天後自動刪除）'),
                action: SnackBarAction(
                  label: '查看垃圾桶',
                  onPressed: _openTrashBin,
                ),
              ),
            );
          }
        },
      ),
    );
  }

  /// 套用 `#標籤` 點選效果（與直接點選標籤列完全相同）
  Future<void> _selectTagFromSearch(String tag, {String? historyEntry}) async {
    final record = historyEntry ?? '#$tag';
    await SettingsService.instance.addSearchHistory(record);
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _searchQuery = '';
      _selectedTags.add(tag);
      _showSearchSuggestions = false;
      _hasSubmittedSearch = true;
    });
  }

  /// 提交一般文字或 `#標籤` 搜尋
  Future<void> _submitSearch(String rawInput, List<String> availableTags) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      _searchFocusNode.unfocus();
      setState(() {
        _searchQuery = '';
        _showSearchSuggestions = false;
        _hasSubmittedSearch = false;
      });
      return;
    }

    await SettingsService.instance.addSearchHistory(trimmed);

    // 若輸入為 #標籤 格式且精確符合現有標籤，直接套用標籤篩選
    if (trimmed.startsWith('#')) {
      final tagCandidate = trimmed.substring(1).trim();
      final matchedTag = availableTags.cast<String?>().firstWhere(
            (t) => t!.toLowerCase() == tagCandidate.toLowerCase(),
            orElse: () => null,
          );
      if (matchedTag != null) {
        _searchController.clear();
        _searchFocusNode.unfocus();
        setState(() {
          _searchQuery = '';
          _selectedTags.add(matchedTag);
          _showSearchSuggestions = false;
          _hasSubmittedSearch = true;
        });
        return;
      }
    }

    _searchFocusNode.unfocus();
    setState(() {
      _searchQuery = trimmed;
      _showSearchSuggestions = false;
      _hasSubmittedSearch = true;
    });
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _hasSubmittedSearch = false;
    });
  }

  List<CollectionItem> _filterItems(
    List<CollectionItem> allItems,
    String rawQuery,
  ) {
    final trimmed = rawQuery.trim();
    final isTagOnlyQuery = trimmed.startsWith('#');
    final cleanQuery = isTagOnlyQuery
        ? trimmed.substring(1).trim().toLowerCase()
        : trimmed.toLowerCase();

    return allItems.where((item) {
      if (_selectedTags.isNotEmpty) {
        final itemTagSet = item.tags.map((t) => t.trim()).toSet();
        final tagMatched = _matchAllTags
            ? _selectedTags.every(itemTagSet.contains)
            : _selectedTags.any(itemTagSet.contains);
        if (!tagMatched) return false;
      }

      if (cleanQuery.isEmpty) {
        return !isTagOnlyQuery;
      }

      if (isTagOnlyQuery) {
        return item.tags.any((t) => t.toLowerCase().contains(cleanQuery));
      }

      return item.name.toLowerCase().contains(cleanQuery) ||
          item.note.toLowerCase().contains(cleanQuery) ||
          item.tags.any((t) => t.toLowerCase().contains(cleanQuery));
    }).toList();
  }

  String _formatDateWithCreatedTime(CollectionItem item) {
    final datePart =
        item.purchaseDate.isNotEmpty ? item.purchaseDate : '未設定日期';
    final created = DateTime.tryParse(item.createdAt)?.toLocal();
    if (created == null) return datePart;

    final hh = created.hour.toString().padLeft(2, '0');
    final mm = created.minute.toString().padLeft(2, '0');
    return '$datePart $hh:$mm';
  }

  List<CollectionItem> _applySort(List<CollectionItem> list) {
    final sorted = List<CollectionItem>.from(list);
    final rateSvc = ExchangeRateService.instance;

    switch (_sortOption) {
      case ItemSortOption.newestAdded:
        sorted.sort((a, b) => (b.id ?? 0).compareTo(a.id ?? 0));
      case ItemSortOption.oldestAdded:
        sorted.sort((a, b) => (a.id ?? 0).compareTo(b.id ?? 0));
      case ItemSortOption.purchaseDateDesc:
        sorted.sort((a, b) => b.purchaseDate.compareTo(a.purchaseDate));
      case ItemSortOption.purchaseDateAsc:
        sorted.sort((a, b) => a.purchaseDate.compareTo(b.purchaseDate));
      case ItemSortOption.priceDesc:
        sorted.sort((a, b) {
          final pa = rateSvc.toTwd(a.price, a.currency);
          final pb = rateSvc.toTwd(b.price, b.currency);
          if (pa == null && pb == null) return (b.id ?? 0).compareTo(a.id ?? 0);
          if (pa == null) return 1;
          if (pb == null) return -1;
          return pb.compareTo(pa);
        });
      case ItemSortOption.priceAsc:
        sorted.sort((a, b) {
          final pa = rateSvc.toTwd(a.price, a.currency);
          final pb = rateSvc.toTwd(b.price, b.currency);
          if (pa == null && pb == null) return (b.id ?? 0).compareTo(a.id ?? 0);
          if (pa == null) return 1;
          if (pb == null) return -1;
          return pa.compareTo(pb);
        });
      case ItemSortOption.nameAsc:
        sorted.sort((a, b) => a.name.compareTo(b.name));
    }
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    final allItems = NookVectorCache.instance.allItems;
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final cardBg = isDark ? const Color(0xFF161B24) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.08);
    final secondaryText =
        isDark ? Colors.white60 : const Color(0xFF4B5563);
    final mutedText =
        isDark ? Colors.white54 : const Color(0xFF6B7280);

    final availableTagSet = <String>{..._dbTags};
    for (final item in allItems) {
      for (final tag in item.tags) {
        if (tag.trim().isNotEmpty) {
          availableTagSet.add(tag.trim());
        }
      }
    }
    _selectedTags.removeWhere((t) => !availableTagSet.contains(t));
    final availableTags = availableTagSet.toList();

    final filtered = _applySort(_filterItems(allItems, _searchQuery));

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '收藏庫 (${allItems.length})',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            icon: Badge(
              isLabelVisible: _trashCount > 0,
              label: Text('$_trashCount'),
              child: const Icon(Icons.delete_outline_rounded),
            ),
            tooltip: '垃圾桶',
            onPressed: _openTrashBin,
          ),
          IconButton(
            icon: const Icon(Icons.sell_outlined),
            tooltip: '標籤管理',
            onPressed: _openTagManager,
          ),
          if (_isBackingUp)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            PopupMenuButton<String>(
              icon: const Icon(Icons.backup_outlined),
              tooltip: '資料備份與還原',
              onSelected: (val) {
                if (val == 'export') _handleExportBackup();
                if (val == 'import') _handleImportBackup();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'export',
                  child: Row(
                    children: [
                      Icon(Icons.upload_file_rounded, size: 19),
                      SizedBox(width: 8),
                      Text('匯出 ZIP 備份'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'import',
                  child: Row(
                    children: [
                      Icon(Icons.download_for_offline_outlined, size: 19),
                      SizedBox(width: 8),
                      Text('匯入 ZIP 還原'),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () {
          if (_searchFocusNode.hasFocus) {
            _searchFocusNode.unfocus();
          }
        },
        child: Column(
          children: [
            // ==================== 搜尋列與排序按鈕 ====================
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      focusNode: _searchFocusNode,
                      textInputAction: TextInputAction.search,
                      onChanged: (val) => setState(() {
                        _searchQuery = val.trim();
                        _showSearchSuggestions = true;
                        if (_searchQuery.isEmpty) {
                          _hasSubmittedSearch = false;
                        }
                      }),
                      onSubmitted: (val) => _submitSearch(val, availableTags),
                      decoration: InputDecoration(
                        hintText: '搜尋名稱、備註或輸入 #標籤...',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                tooltip: '清除搜尋',
                                icon: const Icon(Icons.close_rounded, size: 19),
                                onPressed: _clearSearch,
                              )
                            : null,
                        filled: true,
                        fillColor: cardBg,
                        contentPadding: const EdgeInsets.symmetric(vertical: 0),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PopupMenuButton<ItemSortOption>(
                    tooltip: '排序方式',
                    initialValue: _sortOption,
                    onSelected: (opt) => setState(() => _sortOption = opt),
                    itemBuilder: (_) => ItemSortOption.values
                        .map(
                          (opt) => CheckedPopupMenuItem<ItemSortOption>(
                            value: opt,
                            checked: opt == _sortOption,
                            child: Text(opt.label),
                          ),
                        )
                        .toList(),
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: borderColor),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.sort_rounded,
                            size: 19,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: 4),
                          const Text(
                            '排序',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // ==================== 即時搜尋建議與搜尋紀錄面板 ====================
            if (_showSearchSuggestions)
              _buildSearchSuggestionsPanel(
                allItems: allItems,
                availableTags: availableTags,
                cardBg: cardBg,
                borderColor: borderColor,
                secondaryText: secondaryText,
                mutedText: mutedText,
              ),

            // ==================== 按下搜尋後的查詢筆數提示 ====================
            if (_hasSubmittedSearch && !_showSearchSuggestions)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colorScheme.primary.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.manage_search_rounded,
                        size: 18,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _searchQuery.isNotEmpty
                              ? '「$_searchQuery」共查詢到 ${filtered.length} 筆資料'
                              : '目前篩選條件共查詢到 ${filtered.length} 筆資料',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: colorScheme.primary,
                          ),
                        ),
                      ),
                      if (_searchQuery.isNotEmpty)
                        GestureDetector(
                          onTap: _clearSearch,
                          child: Text(
                            '清除關鍵字',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: secondaryText,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),

            // ==================== 標籤篩選列（展開/收合按鈕固定在右側頂部） ====================
            if (!_isTagFilterExpanded)
              SizedBox(
                height: 38,
                child: Row(
                  children: [
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.only(left: 16, right: 8),
                        scrollDirection: Axis.horizontal,
                        itemCount: availableTags.length + 1,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (context, idx) {
                          if (idx == 0) {
                            return FilterChip(
                              label: const Text('全部'),
                              selected: _selectedTags.isEmpty,
                              onSelected: (_) =>
                                  setState(() => _selectedTags.clear()),
                            );
                          }
                          final tag = availableTags[idx - 1];
                          final selected = _selectedTags.contains(tag);
                          return FilterChip(
                            label: Text(tag),
                            selected: selected,
                            onSelected: (val) {
                              setState(() {
                                if (val) {
                                  _selectedTags.add(tag);
                                } else {
                                  _selectedTags.remove(tag);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                    if (availableTags.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 4, right: 16),
                        child: _buildTagToggleButton(
                          expanded: false,
                          cardBg: cardBg,
                          borderColor: borderColor,
                          secondaryText: secondaryText,
                        ),
                      ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 168),
                        child: SingleChildScrollView(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              FilterChip(
                                label: const Text('全部'),
                                selected: _selectedTags.isEmpty,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) =>
                                    setState(() => _selectedTags.clear()),
                              ),
                              ...availableTags.map((tag) {
                                final selected = _selectedTags.contains(tag);
                                return FilterChip(
                                  label: Text(tag),
                                  selected: selected,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (val) {
                                    setState(() {
                                      if (val) {
                                        _selectedTags.add(tag);
                                      } else {
                                        _selectedTags.remove(tag);
                                      }
                                    });
                                  },
                                );
                              }),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: _buildTagToggleButton(
                        expanded: true,
                        cardBg: cardBg,
                        borderColor: borderColor,
                        secondaryText: secondaryText,
                      ),
                    ),
                  ],
                ),
              ),

            if (_selectedTags.length == 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '標籤「${_selectedTags.first}」',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: secondaryText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => _openBatchItemsForTag(_selectedTags.first),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: colorScheme.primary.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.checklist_rtl_rounded,
                              size: 14,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '批量增減收藏',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    GestureDetector(
                      onTap: () => setState(() => _selectedTags.clear()),
                      child: Text(
                        '清除',
                        style: TextStyle(
                          fontSize: 12,
                          color: mutedText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            if (_selectedTags.length >= 2)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(
                  children: [
                    Text(
                      '已選 ${_selectedTags.length} 個標籤',
                      style: TextStyle(
                        fontSize: 12,
                        color: secondaryText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () =>
                          setState(() => _matchAllTags = !_matchAllTags),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: colorScheme.primary.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.swap_horiz_rounded,
                              size: 14,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _matchAllTags ? '符合全部' : '符合任一',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    GestureDetector(
                      onTap: () => setState(() => _selectedTags.clear()),
                      child: Text(
                        '清除',
                        style: TextStyle(
                          fontSize: 12,
                          color: mutedText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            const SizedBox(height: 10),

            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        allItems.isEmpty
                            ? '尚未建立任何收藏\n點擊右下角「＋ 新增」開始記錄吧！'
                            : '沒有符合搜尋條件的收藏',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: mutedText, height: 1.55),
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: 0.66,
                      ),
                      itemCount: filtered.length,
                      itemBuilder: (context, idx) {
                        final item = filtered[idx];
                        return _buildCollectionCard(item);
                      },
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openAddDialog,
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          '新增',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _buildTagToggleButton({
    required bool expanded,
    required Color cardBg,
    required Color borderColor,
    required Color secondaryText,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _isTagFilterExpanded = !expanded),
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              expanded ? '收合' : '展開',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: secondaryText,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              size: 16,
              color: secondaryText,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchSuggestionsPanel({
    required List<CollectionItem> allItems,
    required List<String> availableTags,
    required Color cardBg,
    required Color borderColor,
    required Color secondaryText,
    required Color mutedText,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final raw = _searchQuery.trim();
    final isHashMode = raw.startsWith('#');
    final keyword =
        isHashMode ? raw.substring(1).trim().toLowerCase() : raw.toLowerCase();

    return ListenableBuilder(
      listenable: SettingsService.instance,
      builder: (context, _) {
        final history = SettingsService.instance.searchHistory;
        final matchedHistory = keyword.isEmpty && !isHashMode
            ? history
            : history
                .where((h) => h.toLowerCase().contains(raw.toLowerCase()))
                .toList();

        // 符合的 #標籤 建議
        final matchedTags = availableTags.where((t) {
          if (keyword.isEmpty) return isHashMode;
          return t.toLowerCase().contains(keyword);
        }).toList();

        // 符合的收藏項目名稱建議（非純 # 模式下顯示）
        final matchedItems = (!isHashMode && keyword.isNotEmpty)
            ? allItems
                .where((item) =>
                    item.name.toLowerCase().contains(keyword) ||
                    item.note.toLowerCase().contains(keyword))
                .take(5)
                .toList()
            : <CollectionItem>[];

        final hasNoResult = raw.isNotEmpty &&
            matchedTags.isEmpty &&
            matchedItems.isEmpty &&
            matchedHistory.isEmpty;

        return Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          constraints: const BoxConstraints(maxHeight: 250),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.14),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // 1. 搜尋紀錄區塊
                if (matchedHistory.isNotEmpty) ...[
                  Row(
                    children: [
                      Icon(Icons.history_rounded, size: 15, color: mutedText),
                      const SizedBox(width: 5),
                      Text(
                        '搜尋紀錄',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: secondaryText,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () =>
                            SettingsService.instance.clearSearchHistory(),
                        child: const Text(
                          '全部刪除',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFDC2626),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: matchedHistory.map((record) {
                      return InputChip(
                        label: Text(
                          record,
                          style: const TextStyle(fontSize: 12),
                        ),
                        visualDensity: VisualDensity.compact,
                        deleteIcon: const Icon(Icons.close_rounded, size: 14),
                        deleteButtonTooltipMessage: '刪除此紀錄',
                        onPressed: () {
                          _searchController.text = record;
                          _submitSearch(record, availableTags);
                        },
                        onDeleted: () =>
                            SettingsService.instance.removeSearchHistory(record),
                      );
                    }).toList(),
                  ),
                  if (matchedTags.isNotEmpty || matchedItems.isNotEmpty)
                    Divider(height: 16, color: borderColor),
                ],

                // 2. #標籤 快速篩選建議
                if (matchedTags.isNotEmpty) ...[
                  Row(
                    children: [
                      Icon(
                        Icons.tag_rounded,
                        size: 15,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '指定標籤篩選（點擊套用）',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: secondaryText,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: matchedTags.map((tag) {
                      return ActionChip(
                        avatar: Icon(
                          Icons.sell_outlined,
                          size: 14,
                          color: colorScheme.primary,
                        ),
                        label: Text(
                          '#$tag',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: colorScheme.primary,
                          ),
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _selectTagFromSearch(tag),
                      );
                    }).toList(),
                  ),
                  if (matchedItems.isNotEmpty)
                    Divider(height: 16, color: borderColor),
                ],

                // 3. 即時相符收藏建議
                if (matchedItems.isNotEmpty) ...[
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_outlined,
                        size: 15,
                        color: mutedText,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '建議的搜尋結果',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: secondaryText,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ...matchedItems.map((item) {
                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        _searchController.text = item.name;
                        _submitSearch(item.name, availableTags);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.search_rounded,
                              size: 16,
                              color: mutedText,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (item.tags.isNotEmpty)
                              Text(
                                '#${item.tags.first}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: colorScheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],

                // 4. 沒有相符結果的即時提示
                if (hasNoResult)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 17,
                          color: mutedText,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            isHashMode
                                ? '找不到與「$raw」相符的標籤'
                                : '沒有與「$raw」相符的搜尋建議與紀錄',
                            style: TextStyle(fontSize: 12.5, color: mutedText),
                          ),
                        ),
                      ],
                    ),
                  ),

                // 5. 尚未輸入且無紀錄時的提示
                if (raw.isEmpty &&
                    matchedHistory.isEmpty &&
                    matchedTags.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      '輸入關鍵字搜尋收藏，或輸入 # 查看所有可指定標籤',
                      style: TextStyle(fontSize: 12, color: mutedText),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCollectionCard(CollectionItem item) {
    final file = File(item.imagePath);
    final rateSvc = ExchangeRateService.instance;
    final primaryColor = Theme.of(context).colorScheme.primary;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final cardBg = isDark ? const Color(0xFF161B24) : Colors.white;
    final imgBg = isDark ? const Color(0xFF0E1117) : const Color(0xFFE5E9F2);
    final titleColor = isDark ? Colors.white : const Color(0xFF111827);
    final subtleText = isDark ? Colors.white38 : const Color(0xFF9CA3AF);
    final mutedText = isDark ? Colors.white54 : const Color(0xFF6B7280);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.08);
    final chipNeutralBg = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);

    final visibleTags = item.tags.take(2).toList();
    final extraTagCount = item.tags.length - visibleTags.length;

    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: () => _openDetail(item),
        borderRadius: BorderRadius.circular(20),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(20)),
                  child: Container(
                    width: double.infinity,
                    color: imgBg,
                    child: item.imagePath.isNotEmpty && file.existsSync()
                        ? Image.file(file, fit: BoxFit.cover)
                        : Icon(
                            Icons.toys_rounded,
                            size: 42,
                            color: subtleText,
                          ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                        color: titleColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatDateWithCreatedTime(item),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: subtleText,
                      ),
                    ),
                    const SizedBox(height: 5),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: const NeverScrollableScrollPhysics(),
                      child: Row(
                        children: [
                          if (visibleTags.isEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: chipNeutralBg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '無標籤',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: mutedText,
                                ),
                              ),
                            ),
                          ...visibleTags.map(
                            (tag) => Container(
                              margin: const EdgeInsets.only(right: 4),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: primaryColor.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                tag,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: primaryColor,
                                ),
                              ),
                            ),
                          ),
                          if (extraTagCount > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: chipNeutralBg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '+$extraTagCount',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF374151),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      item.price != null
                          ? rateSvc.formatPriceWithTwd(item.price, item.currency)
                          : '未設定價格',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: item.price != null ? primaryColor : subtleText,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}