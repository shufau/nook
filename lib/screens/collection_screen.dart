import 'dart:io';
import 'package:material_ui/material_ui.dart';
import '../models/collection_item.dart';
import '../services/backup_service.dart';
import '../services/nook_database.dart';
import '../services/exchange_rate_service.dart';
import '../services/vector_cache.dart';
import '../widgets/add_edit_item_sheet.dart';
import '../widgets/match_result_card.dart';
import '../widgets/tag_management_sheet.dart';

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
  String _searchQuery = '';
  final Set<String> _selectedTags = {};
  List<String> _dbTags = [];
  bool _matchAllTags = true;
  bool _isTagFilterExpanded = false;
  ItemSortOption _sortOption = ItemSortOption.newestAdded;
  bool _isBackingUp = false;

  @override
  void initState() {
    super.initState();
    _reloadTags();
    ExchangeRateService.instance.ensureRatesLoaded().then((updated) {
      if (updated && mounted) setState(() {});
    });
  }

  Future<void> _reloadTags() async {
    final tags = await NookDatabase.instance.getAllTags();
    if (mounted) {
      setState(() => _dbTags = tags);
    }
  }

  Future<void> _openTagManager() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TagManagementSheet(
        onTagsUpdated: () async {
          await _reloadTags();
          widget.onDatabaseChanged();
          if (mounted) setState(() {});
        },
      ),
    );
    await _reloadTags();
  }

  Future<void> _openBatchItemsForTag(String tagName) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BatchTagItemsSheet(tagName: tagName),
    );
    if (changed == true) {
      await _reloadTags();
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
      await _reloadTags();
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
        await _reloadTags();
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
            await _reloadTags();
            widget.onDatabaseChanged();
            if (mounted) setState(() {});
          }
        },
        onDelete: () async {
          Navigator.of(sheetCtx).pop();
          await NookDatabase.instance.deleteItem(item);
          await _reloadTags();
          widget.onDatabaseChanged();
          if (mounted) setState(() {});
        },
      ),
    );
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

    final filtered = _applySort(
      allItems.where((item) {
        if (_selectedTags.isNotEmpty) {
          final itemTagSet = item.tags.map((t) => t.trim()).toSet();
          final tagMatched = _matchAllTags
              ? _selectedTags.every(itemTagSet.contains)
              : _selectedTags.any(itemTagSet.contains);
          if (!tagMatched) return false;
        }

        if (_searchQuery.isEmpty) return true;
        final q = _searchQuery.toLowerCase();
        return item.name.toLowerCase().contains(q) ||
            item.note.toLowerCase().contains(q) ||
            item.tags.any((t) => t.toLowerCase().contains(q));
      }).toList(),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '收藏庫 (${allItems.length})',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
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
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (val) => setState(() => _searchQuery = val.trim()),
                    decoration: InputDecoration(
                      hintText: '搜尋名稱、標籤或備註...',
                      prefixIcon: const Icon(Icons.search_rounded),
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
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () =>
                            setState(() => _isTagFilterExpanded = true),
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
                                '展開',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: secondaryText,
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                Icons.expand_more_rounded,
                                size: 16,
                                color: secondaryText,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 168),
                child: SingleChildScrollView(
                  child: SizedBox(
                    width: double.infinity,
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
                        ActionChip(
                          avatar: Icon(
                            Icons.expand_less_rounded,
                            size: 16,
                            color: secondaryText,
                          ),
                          label: Text(
                            '收合',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: secondaryText,
                            ),
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: () =>
                              setState(() => _isTagFilterExpanded = false),
                        ),
                      ],
                    ),
                  ),
                ),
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
                    onTap: () => setState(() => _matchAllTags = !_matchAllTags),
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
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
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