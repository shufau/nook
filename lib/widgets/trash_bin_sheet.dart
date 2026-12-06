import 'dart:io';
import 'package:material_ui/material_ui.dart';
import '../models/collection_item.dart';
import '../services/nook_database.dart';

class TrashBinSheet extends StatefulWidget {
  final VoidCallback onTrashChanged;

  const TrashBinSheet({
    super.key,
    required this.onTrashChanged,
  });

  @override
  State<TrashBinSheet> createState() => _TrashBinSheetState();
}

class _TrashBinSheetState extends State<TrashBinSheet> {
  List<CollectionItem> _trashItems = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadTrash();
  }

  Future<void> _loadTrash() async {
    await NookDatabase.instance.purgeExpiredTrash();
    final items = await NookDatabase.instance.getTrashItems();
    if (mounted) {
      setState(() {
        _trashItems = items;
        _loading = false;
      });
    }
  }

  Future<void> _restoreItem(CollectionItem item) async {
    await NookDatabase.instance.restoreFromTrash(item);
    await _loadTrash();
    widget.onTrashChanged();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已還原「${item.name}」至收藏庫')),
      );
    }
  }

  Future<void> _confirmPermanentDelete(CollectionItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('立即永久刪除'),
        content: Text(
          '確定要立即永久刪除「${item.name}」嗎？此操作無法復原，本機照片也會一併清除。',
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
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('立即刪除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await NookDatabase.instance.permanentlyDeleteItem(item);
    await _loadTrash();
    widget.onTrashChanged();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已永久刪除「${item.name}」')),
      );
    }
  }

  Future<void> _confirmEmptyTrash() async {
    if (_trashItems.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空垃圾桶'),
        content: Text(
          '確定要立即永久刪除垃圾桶內的全部 ${_trashItems.length} 筆收藏嗎？此操作無法復原。',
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
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('全部永久刪除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await NookDatabase.instance.emptyTrash();
    await _loadTrash();
    widget.onTrashChanged();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已清空垃圾桶')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final sheetBg = isDark ? const Color(0xFF151922) : Colors.white;
    final cardBg = isDark ? const Color(0xFF1C222E) : const Color(0xFFF8FAFC);
    final titleColor = isDark ? Colors.white : const Color(0xFF111827);
    final mutedText = isDark ? Colors.white54 : const Color(0xFF6B7280);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.08);

    return FractionallySizedBox(
      heightFactor: 0.82,
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black26,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Row(
                children: [
                  Icon(
                    Icons.delete_sweep_outlined,
                    color: colorScheme.primary,
                    size: 24,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '垃圾桶 (${_trashItems.length})',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: titleColor,
                      ),
                    ),
                  ),
                  if (_trashItems.isNotEmpty)
                    TextButton.icon(
                      onPressed: _confirmEmptyTrash,
                      icon: const Icon(
                        Icons.delete_forever_outlined,
                        size: 18,
                        color: Color(0xFFDC2626),
                      ),
                      label: const Text(
                        '清空垃圾桶',
                        style: TextStyle(
                          color: Color(0xFFDC2626),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '移入垃圾桶的項目將於 30 天後自動永久刪除',
                  style: TextStyle(fontSize: 12.5, color: mutedText),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _trashItems.isEmpty
                        ? Center(
                            child: Text(
                              '垃圾桶目前是空的',
                              style: TextStyle(color: mutedText, fontSize: 14),
                            ),
                          )
                        : ListView.separated(
                            itemCount: _trashItems.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, idx) {
                              final item = _trashItems[idx];
                              final file = File(item.imagePath);
                              final daysLeft = item.remainingTrashDays;

                              return Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: cardBg,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: borderColor),
                                ),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: item.imagePath.isNotEmpty &&
                                              file.existsSync()
                                          ? Image.file(
                                              file,
                                              width: 58,
                                              height: 58,
                                              fit: BoxFit.cover,
                                            )
                                          : Container(
                                              width: 58,
                                              height: 58,
                                              color: isDark
                                                  ? Colors.white10
                                                  : Colors.black12,
                                              child: Icon(
                                                Icons.toys_rounded,
                                                color: mutedText,
                                              ),
                                            ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w700,
                                              color: titleColor,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            daysLeft > 0
                                                ? '剩餘 $daysLeft 天後自動刪除'
                                                : '即將自動永久刪除',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: Color(0xFFF59E0B),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: '還原收藏',
                                      icon: Icon(
                                        Icons.restore_from_trash_rounded,
                                        color: colorScheme.primary,
                                      ),
                                      onPressed: () => _restoreItem(item),
                                    ),
                                    IconButton(
                                      tooltip: '立即永久刪除',
                                      icon: const Icon(
                                        Icons.delete_forever_outlined,
                                        color: Color(0xFFDC2626),
                                      ),
                                      onPressed: () =>
                                          _confirmPermanentDelete(item),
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
      ),
    );
  }
}