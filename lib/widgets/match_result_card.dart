import 'dart:io';
import 'package:material_ui/material_ui.dart';
import '../models/collection_item.dart';
import '../services/exchange_rate_service.dart';
import '../services/settings_service.dart';

class MatchResultCard extends StatelessWidget {
  final MatchResult match;
  final int rank;
  final VoidCallback onTap;

  const MatchResultCard({
    super.key,
    required this.match,
    required this.rank,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isTop = rank == 1;
    final pct = (match.similarity * 100).toStringAsFixed(0);
    final isHighConfidence =
        match.similarity >= SettingsService.instance.duplicateAlertThreshold;
    final isHighlighted = isTop || isHighConfidence;

    final neutralText =
        isDark ? Colors.white70 : const Color(0xFF4B5563);
    final badgeColor = isHighlighted ? colorScheme.primary : neutralText;

    final cardBg = isDark
        ? (isHighlighted ? const Color(0xFF1C2330) : const Color(0xFF171C26))
        : (isHighlighted ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC));
    final titleColor = isDark ? Colors.white : const Color(0xFF111827);
    final subColor = isDark ? Colors.white60 : const Color(0xFF4B5563);
    final noteColor = isDark ? Colors.white38 : const Color(0xFF9CA3AF);
    final rankChipBg = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);

    final subtitleParts = <String>[
      match.item.tags.join(' / '),
      if (match.item.purchaseDate.isNotEmpty) match.item.purchaseDate,
      if (match.item.price != null)
        ExchangeRateService.instance
            .formatPriceWithTwd(match.item.price, match.item.currency),
    ];

    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isHighlighted
                  ? badgeColor.withValues(alpha: 0.65)
                  : (isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.08)),
              width: isHighlighted ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: _buildThumbnail(match.item.imagePath, 66, isDark),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: rankChipBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '#$rank',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: neutralText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            match.item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: titleColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      subtitleParts.join('  •  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: subColor,
                      ),
                    ),
                    if (match.item.note.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        match.item.note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: noteColor,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    Text(
                      '$pct%',
                      style: TextStyle(
                        color: badgeColor,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '相似',
                      style: TextStyle(
                        color: badgeColor.withValues(alpha: 0.9),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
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

  static Widget _buildThumbnail(String path, double size, bool isDark) {
    final file = File(path);
    if (path.isNotEmpty && file.existsSync()) {
      return Image.file(
        file,
        width: size,
        height: size,
        fit: BoxFit.cover,
      );
    }
    return Container(
      width: size,
      height: size,
      color: isDark
          ? Colors.white.withValues(alpha: 0.07)
          : Colors.black.withValues(alpha: 0.06),
      child: Icon(
        Icons.toys_rounded,
        color: isDark ? Colors.white38 : const Color(0xFF9CA3AF),
      ),
    );
  }
}

class ItemDetailSheet extends StatelessWidget {
  final CollectionItem item;
  final double? similarity;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const ItemDetailSheet({
    super.key,
    required this.item,
    this.similarity,
    required this.onEdit,
    required this.onDelete,
  });

  String _formatCreatedAt(String raw) {
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return raw.isEmpty ? '未記錄' : raw;

    final yyyy = dt.year.toString().padLeft(4, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$yyyy-$mm-$dd $hh:$min:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final file = File(item.imagePath);
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final priceText =
        ExchangeRateService.instance.formatPriceWithTwd(item.price, item.currency);
    final createdAtText = _formatCreatedAt(item.createdAt);

    final sheetBg = isDark ? const Color(0xFF151922) : Colors.white;
    final imgBg = isDark ? const Color(0xFF0E1117) : const Color(0xFFE5E9F2);
    final titleColor = isDark ? Colors.white : const Color(0xFF111827);
    final labelColor = isDark ? Colors.white54 : const Color(0xFF6B7280);

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : Colors.black26,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  width: double.infinity,
                  height: 240,
                  color: imgBg,
                  child: item.imagePath.isNotEmpty && file.existsSync()
                      ? Image.file(file, fit: BoxFit.contain)
                      : Icon(
                          Icons.toys_rounded,
                          size: 64,
                          color: isDark
                              ? Colors.white30
                              : const Color(0xFF9CA3AF),
                        ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.name,
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color: titleColor,
                      ),
                    ),
                  ),
                  if (similarity != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.primary.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '相似度 ${(similarity! * 100).toStringAsFixed(1)}%',
                        style: TextStyle(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.sell_outlined,
                      size: 18,
                      color: labelColor,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '標籤：',
                      style: TextStyle(color: labelColor, fontSize: 14),
                    ),
                  ),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: item.tags.map((tag) {
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.primary.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: colorScheme.primary.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Text(
                            tag,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.primary,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _infoRow(
                context,
                Icons.calendar_today_outlined,
                '購入日期',
                item.purchaseDate,
              ),
              const SizedBox(height: 8),
              _infoRow(
                context,
                Icons.schedule_outlined,
                '新增時間',
                createdAtText,
              ),
              const SizedBox(height: 8),
              _infoRow(
                context,
                Icons.payments_outlined,
                '購入價格',
                priceText,
              ),
              const SizedBox(height: 8),
              _infoRow(
                context,
                Icons.notes_rounded,
                '備註紀錄',
                item.note.isEmpty ? '（無備註）' : item.note,
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onEdit,
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('編輯資料'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onDelete,
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('移至垃圾桶'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFDC2626),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoRow(
    BuildContext context,
    IconData icon,
    String label,
    String value,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final labelColor = isDark ? Colors.white54 : const Color(0xFF6B7280);
    final valueColor = isDark ? Colors.white : const Color(0xFF111827);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: labelColor),
        const SizedBox(width: 8),
        Text(
          '$label：',
          style: TextStyle(color: labelColor, fontSize: 14),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              color: valueColor,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}