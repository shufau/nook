import 'dart:io';
import 'package:material_ui/material_ui.dart';
import '../models/collection_item.dart';
import '../services/nook_database.dart';
import '../services/vector_cache.dart';

class TagManagementSheet extends StatefulWidget {
  final VoidCallback onTagsUpdated;

  const TagManagementSheet({
    super.key,
    required this.onTagsUpdated,
  });

  @override
  State<TagManagementSheet> createState() => _TagManagementSheetState();
}

class _TagManagementSheetState extends State<TagManagementSheet> {
  List<String> _tags = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadTags();
  }

  Future<void> _loadTags() async {
    final loaded = await NookDatabase.instance.getAllTags();
    if (!mounted) return;
    setState(() {
      _tags = loaded;
      _isLoading = false;
    });
  }

  int _countItemsWithTag(String tag) {
    int count = 0;
    for (final item in NookVectorCache.instance.allItems) {
      if (item.tags.contains(tag)) count++;
    }
    return count;
  }

  Future<void> _onReorderTags(int oldIndex, int newIndex) async {
    setState(() {
      if (newIndex > oldIndex) {
        newIndex -= 1;
      }
      final moved = _tags.removeAt(oldIndex);
      _tags.insert(newIndex, moved);
    });

    await NookDatabase.instance.updateTagOrders(_tags);
    widget.onTagsUpdated();
  }

  Future<void> _showCreateTagDialog() async {
    final ctrl = TextEditingController();
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF1A202C) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text(
            '新增標籤',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '標籤名稱',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) async {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              if (_tags.contains(name)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('標籤「$name」已存在')),
                );
                return;
              }
              await NookDatabase.instance.createTag(name);
              if (ctx.mounted) Navigator.of(ctx).pop(true);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final name = ctrl.text.trim();
                if (name.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('請輸入標籤名稱')),
                  );
                  return;
                }
                if (_tags.contains(name)) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('標籤「$name」已存在，請輸入其他名稱')),
                  );
                  return;
                }
                await NookDatabase.instance.createTag(name);
                if (ctx.mounted) Navigator.of(ctx).pop(true);
              },
              child: const Text('新增'),
            ),
          ],
        );
      },
    );
    ctrl.dispose();

    if (created == true) {
      await _loadTags();
      widget.onTagsUpdated();
    }
  }

  Future<void> _showRenameTagDialog(String oldName) async {
    final ctrl = TextEditingController(text: oldName);
    ctrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: oldName.length,
    );

    final updated = await showDialog<bool>(
      context: context,
      builder: (renameCtx) {
        final isDark = Theme.of(renameCtx).brightness == Brightness.dark;
        final dialogBg = isDark ? const Color(0xFF1A202C) : Colors.white;
        final subDialogBg = isDark ? const Color(0xFF1E2533) : Colors.white;
        final bodyColor =
            isDark ? Colors.white70 : const Color(0xFF374151);

        Future<void> submitRename() async {
          final newName = ctrl.text.trim();
          if (newName.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('請輸入新的標籤名稱')),
            );
            return;
          }
          if (newName == oldName) {
            Navigator.of(renameCtx).pop(false);
            return;
          }

          if (_tags.contains(newName)) {
            final shouldMerge = await showDialog<bool>(
              context: renameCtx,
              builder: (mergeCtx) => AlertDialog(
                backgroundColor: subDialogBg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                title: const Row(
                  children: [
                    Icon(Icons.merge_type_rounded, size: 22),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '標籤名稱已存在',
                        style: TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                content: Text(
                  '目前已有名為「$newName」的標籤。\n您要將「$oldName」的所有收藏合併進「$newName」，還是另外取名？',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: bodyColor,
                    height: 1.5,
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(mergeCtx).pop(false),
                    child: const Text('另外取名'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(mergeCtx).pop(true),
                    child: const Text('合併標籤'),
                  ),
                ],
              ),
            );

            if (shouldMerge == true) {
              await NookDatabase.instance.renameOrMergeTag(
                oldName: oldName,
                newName: newName,
              );
              if (renameCtx.mounted) {
                Navigator.of(renameCtx).pop(true);
              }
            } else {
              ctrl.selection = TextSelection(
                baseOffset: 0,
                extentOffset: ctrl.text.length,
              );
            }
            return;
          }

          await NookDatabase.instance.renameOrMergeTag(
            oldName: oldName,
            newName: newName,
          );
          if (renameCtx.mounted) {
            Navigator.of(renameCtx).pop(true);
          }
        }

        return AlertDialog(
          backgroundColor: dialogBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text(
            '修改標籤名稱',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '新標籤名稱',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => submitRename(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(renameCtx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: submitRename,
              child: const Text('儲存'),
            ),
          ],
        );
      },
    );
    ctrl.dispose();

    if (updated == true) {
      await _loadTags();
      widget.onTagsUpdated();
    }
  }

  Future<void> _showDeleteTagDialog(String tagName) async {
    final affectedCount = _countItemsWithTag(tagName);
    final otherTags = _tags.where((t) => t != tagName).toList();
    bool useInherit = false;
    String? selectedInheritTag = otherTags.isNotEmpty ? otherTags.first : null;

    final deleted = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final dialogBg = isDark ? const Color(0xFF1A202C) : Colors.white;
        final bodyColor =
            isDark ? Colors.white70 : const Color(0xFF374151);
        final subColor =
            isDark ? Colors.white54 : const Color(0xFF6B7280);

        return StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            backgroundColor: dialogBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Text(
              '刪除「$tagName」',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    affectedCount > 0
                        ? '目前有 $affectedCount 件收藏包含此標籤，請選擇刪除後的處理方式：'
                        : '目前沒有收藏使用此標籤，確定要刪除嗎？',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: bodyColor,
                      height: 1.45,
                    ),
                  ),
                  if (affectedCount > 0) ...[
                    const SizedBox(height: 12),
                    RadioListTile<bool>(
                      value: false,
                      groupValue: useInherit,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text(
                        '不繼承，直接移除標籤',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '僅從這些收藏中移除「此標籤」',
                        style: TextStyle(fontSize: 12, color: subColor),
                      ),
                      onChanged: (val) {
                        if (val != null) setDialogState(() => useInherit = val);
                      },
                    ),
                    RadioListTile<bool>(
                      value: true,
                      groupValue: useInherit,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text(
                        '由其他標籤繼承',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        otherTags.isEmpty
                            ? '目前沒有其他標籤可選擇'
                            : '原本擁有「$tagName」的收藏將自動補上指定標籤',
                        style: TextStyle(fontSize: 12, color: subColor),
                      ),
                      onChanged: otherTags.isEmpty
                          ? null
                          : (val) {
                              if (val != null) {
                                setDialogState(() => useInherit = val);
                              }
                            },
                    ),
                    if (useInherit && otherTags.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        value: selectedInheritTag,
                        isExpanded: true,
                        dropdownColor:
                            isDark ? const Color(0xFF232B3A) : Colors.white,
                        decoration: const InputDecoration(
                          labelText: '選擇繼承標籤',
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                        ),
                        items: otherTags
                            .map(
                              (t) => DropdownMenuItem<String>(
                                value: t,
                                child: Text(
                                  t,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setDialogState(() => selectedInheritTag = val);
                          }
                        },
                      ),
                    ],
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFDC2626),
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  await NookDatabase.instance.deleteTag(
                    tagName: tagName,
                    inheritToTag: useInherit ? selectedInheritTag : null,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop(true);
                },
                child: const Text('確認刪除'),
              ),
            ],
          ),
        );
      },
    );

    if (deleted == true) {
      await _loadTags();
      widget.onTagsUpdated();
    }
  }

  Future<void> _openBatchMembersSheet(String tagName) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BatchTagItemsSheet(tagName: tagName),
    );
    if (changed == true) {
      await _loadTags();
      widget.onTagsUpdated();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final maxHeight = MediaQuery.of(context).size.height * 0.82;

    final sheetBg = isDark ? const Color(0xFF151922) : Colors.white;
    final itemBg =
        isDark ? const Color(0xFF10141C) : const Color(0xFFF3F4F6);
    final titleColor = isDark ? Colors.white : const Color(0xFF111827);
    final mutedText = isDark ? Colors.white54 : const Color(0xFF6B7280);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.08);

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black26,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '標籤管理 (${_tags.length})',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: titleColor,
                      ),
                    ),
                    if (_tags.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '拖曳左側把手可調整全域排序',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: mutedText,
                          ),
                        ),
                      ),
                  ],
                ),
                const Spacer(),
                FilledButton.tonalIcon(
                  onPressed: _showCreateTagDialog,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text(
                    '新增標籤',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 36),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_tags.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: Center(
                  child: Text(
                    '目前尚無任何標籤\n點擊右上角「＋ 新增標籤」建立吧！',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: mutedText, height: 1.5),
                  ),
                ),
              )
            else
              Flexible(
                child: ReorderableListView.builder(
                  shrinkWrap: true,
                  buildDefaultDragHandles: false,
                  itemCount: _tags.length,
                  onReorder: _onReorderTags,
                  proxyDecorator: (child, index, animation) {
                    return Material(
                      color: Colors.transparent,
                      elevation: 6,
                      borderRadius: BorderRadius.circular(14),
                      child: child,
                    );
                  },
                  itemBuilder: (context, idx) {
                    final tag = _tags[idx];
                    final count = _countItemsWithTag(tag);

                    return Container(
                      key: ValueKey(tag),
                      margin: EdgeInsets.only(
                        bottom: idx == _tags.length - 1 ? 0 : 8,
                      ),
                      padding: const EdgeInsets.fromLTRB(6, 10, 8, 10),
                      decoration: BoxDecoration(
                        color: itemBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: borderColor),
                      ),
                      child: Row(
                        children: [
                          ReorderableDragStartListener(
                            index: idx,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 6,
                              ),
                              child: Icon(
                                Icons.drag_indicator_rounded,
                                size: 20,
                                color: mutedText,
                              ),
                            ),
                          ),
                          Icon(
                            Icons.sell_outlined,
                            size: 18,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tag,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: titleColor,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '$count 件收藏',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: mutedText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: '批量增減收藏',
                            icon: Icon(
                              Icons.checklist_rtl_rounded,
                              size: 20,
                              color: colorScheme.primary,
                            ),
                            onPressed: () => _openBatchMembersSheet(tag),
                          ),
                          IconButton(
                            tooltip: '修改名稱',
                            icon: Icon(
                              Icons.edit_outlined,
                              size: 19,
                              color: isDark
                                  ? Colors.white70
                                  : const Color(0xFF4B5563),
                            ),
                            onPressed: () => _showRenameTagDialog(tag),
                          ),
                          IconButton(
                            tooltip: '刪除標籤',
                            icon: const Icon(
                              Icons.delete_outline,
                              size: 19,
                              color: Color(0xFFF87171),
                            ),
                            onPressed: () => _showDeleteTagDialog(tag),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class BatchTagItemsSheet extends StatefulWidget {
  final String tagName;

  const BatchTagItemsSheet({
    super.key,
    required this.tagName,
  });

  @override
  State<BatchTagItemsSheet> createState() => _BatchTagItemsSheetState();
}

class _BatchTagItemsSheetState extends State<BatchTagItemsSheet> {
  late final List<CollectionItem> _allItems;
  late final Set<int> _initialIds;
  late final Set<int> _checkedIds;
  String _query = '';
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _allItems = NookVectorCache.instance.allItems
        .where((item) => item.id != null)
        .toList();
    _initialIds = {
      for (final item in _allItems)
        if (item.tags.contains(widget.tagName)) item.id!,
    };
    _checkedIds = Set<int>.from(_initialIds);
  }

  Future<void> _saveBatch() async {
    setState(() => _isSaving = true);
    try {
      await NookDatabase.instance.setTagForItems(
        tagName: widget.tagName,
        targetItemIds: _checkedIds,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('儲存失敗：$e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final maxHeight = MediaQuery.of(context).size.height * 0.86;

    final sheetBg = isDark ? const Color(0xFF151922) : Colors.white;
    final itemBg =
        isDark ? const Color(0xFF10141C) : const Color(0xFFF3F4F6);
    final checkedItemBg =
        isDark ? const Color(0xFF1A2230) : const Color(0xFFEFF6FF);
    final titleColor = isDark ? Colors.white : const Color(0xFF111827);
    final mutedText = isDark ? Colors.white54 : const Color(0xFF6B7280);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.08);

    final filtered = _allItems.where((item) {
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      return item.name.toLowerCase().contains(q) ||
          item.note.toLowerCase().contains(q) ||
          item.tags.any((t) => t.toLowerCase().contains(q));
    }).toList();

    final addedCount = _checkedIds.difference(_initialIds).length;
    final removedCount = _initialIds.difference(_checkedIds).length;
    final hasChanges = addedCount > 0 || removedCount > 0;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black26,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '批量管理「${widget.tagName}」',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 18.5,
                      fontWeight: FontWeight.w800,
                      color: titleColor,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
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
                    '已選 ${_checkedIds.length} / ${_allItems.length}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
            if (hasChanges) ...[
              const SizedBox(height: 4),
              Text(
                '即將套用：新增 $addedCount 件、移除 $removedCount 件',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.primary,
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              onChanged: (v) => setState(() => _query = v.trim()),
              decoration: InputDecoration(
                hintText: '搜尋收藏名稱、標籤或備註...',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                filled: true,
                fillColor: itemBg,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  onPressed: filtered.isEmpty
                      ? null
                      : () {
                          setState(() {
                            for (final item in filtered) {
                              if (item.id != null) _checkedIds.add(item.id!);
                            }
                          });
                        },
                  icon: const Icon(Icons.select_all_rounded, size: 17),
                  label: const Text('全選目前列表', style: TextStyle(fontSize: 12.5)),
                ),
                const SizedBox(width: 4),
                TextButton.icon(
                  onPressed: filtered.isEmpty
                      ? null
                      : () {
                          setState(() {
                            for (final item in filtered) {
                              if (item.id != null) _checkedIds.remove(item.id!);
                            }
                          });
                        },
                  icon: const Icon(Icons.deselect_rounded, size: 17),
                  label: const Text('取消目前列表', style: TextStyle(fontSize: 12.5)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (_allItems.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: Center(
                  child: Text(
                    '目前收藏庫還沒有任何收藏可設定',
                    style: TextStyle(color: mutedText),
                  ),
                ),
              )
            else if (filtered.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: Center(
                  child: Text(
                    '沒有符合搜尋條件的收藏',
                    style: TextStyle(color: mutedText),
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final item = filtered[idx];
                    final id = item.id!;
                    final isChecked = _checkedIds.contains(id);
                    final wasChecked = _initialIds.contains(id);
                    final file = File(item.imagePath);

                    return Material(
                      color: isChecked ? checkedItemBg : itemBg,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: _isSaving
                            ? null
                            : () {
                                setState(() {
                                  if (isChecked) {
                                    _checkedIds.remove(id);
                                  } else {
                                    _checkedIds.add(id);
                                  }
                                });
                              },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isChecked
                                  ? colorScheme.primary.withValues(alpha: 0.45)
                                  : borderColor,
                            ),
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: item.imagePath.isNotEmpty &&
                                        file.existsSync()
                                    ? Image.file(
                                        file,
                                        width: 46,
                                        height: 46,
                                        fit: BoxFit.cover,
                                      )
                                    : Container(
                                        width: 46,
                                        height: 46,
                                        color: isDark
                                            ? Colors.white10
                                            : Colors.black12,
                                        child: Icon(
                                          Icons.toys_rounded,
                                          size: 22,
                                          color: mutedText,
                                        ),
                                      ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: titleColor,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      item.tags.isEmpty
                                          ? '無標籤'
                                          : item.tags.join(' / '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: mutedText,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isChecked != wasChecked)
                                Container(
                                  margin: const EdgeInsets.only(right: 4),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isChecked
                                        ? colorScheme.primary
                                            .withValues(alpha: 0.2)
                                        : const Color(0xFFDC2626)
                                            .withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    isChecked ? '+ 新增' : '- 移除',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: isChecked
                                          ? colorScheme.primary
                                          : const Color(0xFFF87171),
                                    ),
                                  ),
                                ),
                              Checkbox(
                                value: isChecked,
                                onChanged: _isSaving
                                    ? null
                                    : (val) {
                                        setState(() {
                                          if (val == true) {
                                            _checkedIds.add(id);
                                          } else {
                                            _checkedIds.remove(id);
                                          }
                                        });
                                      },
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                onPressed: _isSaving ? null : _saveBatch,
                icon: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check_rounded),
                label: Text(
                  _isSaving ? '正在套用變更...' : '儲存變更',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}