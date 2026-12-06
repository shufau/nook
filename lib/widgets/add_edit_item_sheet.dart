import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../models/collection_item.dart';
import '../services/nook_database.dart';
import '../services/exchange_rate_service.dart';
import '../services/feature_extractor.dart';
import '../services/settings_service.dart';
import '../services/vector_cache.dart';
import 'square_image_cropper.dart';

class AddEditItemSheet extends StatefulWidget {
  final String? initialImagePath;
  final CollectionItem? existingItem;

  const AddEditItemSheet({
    super.key,
    this.initialImagePath,
    this.existingItem,
  });

  @override
  State<AddEditItemSheet> createState() => _AddEditItemSheetState();
}

class _AddEditItemSheetState extends State<AddEditItemSheet> {
  static const double _collapsedTagAreaMaxHeight = 92.0;

  final _picker = ImagePicker();
  final ScrollController _tagScrollCtrl = ScrollController();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _newTagCtrl;
  late final TextEditingController _dateCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _noteCtrl;

  late List<String> _availableTags;
  late List<String> _selectedTags;
  late String _selectedCurrency;
  bool _isCreatingNewTag = false;
  bool _isTagsExpanded = false;

  String? _imagePath;
  bool _isCheckingDuplicate = false;
  bool _isSaving = false;

  String? _cachedEmbeddingPath;
  List<double>? _cachedEmbedding;
  String? _acknowledgedDuplicatePath;

  double get _duplicateCheckThreshold =>
      SettingsService.instance.duplicateAlertThreshold;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingItem;
    final today = DateTime.now().toIso8601String().split('T').first;

    final tagSet = <String>{
      for (final item in NookVectorCache.instance.allItems)
        for (final t in item.tags)
          if (t.trim().isNotEmpty) t.trim(),
    };

    if (existing != null) {
      for (final t in existing.tags) {
        if (t.trim().isNotEmpty) tagSet.add(t.trim());
      }
    }

    _availableTags = tagSet.toList();
    _selectedTags = existing != null
        ? List<String>.from(existing.tags)
        : <String>[];

    NookDatabase.instance.getAllTags().then((dbTags) {
      if (!mounted) return;
      final merged = <String>{...dbTags, ..._selectedTags}.toList();
      setState(() {
        _availableTags = merged;
      });
    });

    const validCodes = {'TWD', 'JPY', 'KRW', 'USD'};
    _selectedCurrency =
        existing != null && validCodes.contains(existing.currency)
            ? existing.currency
            : SettingsService.instance.defaultCurrency;

    final initialPriceStr = existing?.price != null
        ? ((existing!.price! - existing.price!.roundToDouble()).abs() < 0.005
            ? existing.price!.round().toString()
            : existing.price!.toString())
        : '';

    _nameCtrl = TextEditingController(text: existing?.name ?? '');
    _newTagCtrl = TextEditingController();
    _dateCtrl = TextEditingController(text: existing?.purchaseDate ?? today);
    _priceCtrl = TextEditingController(text: initialPriceStr);
    _noteCtrl = TextEditingController(text: existing?.note ?? '');
    _imagePath = existing?.imagePath ?? widget.initialImagePath;

    ExchangeRateService.instance.ensureRatesLoaded().then((updated) {
      if (updated && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tagScrollCtrl.dispose();
    _nameCtrl.dispose();
    _newTagCtrl.dispose();
    _dateCtrl.dispose();
    _priceCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _toggleTag(String tag) {
    setState(() {
      if (_selectedTags.contains(tag)) {
        _selectedTags.remove(tag);
      } else {
        _selectedTags.add(tag);
      }
    });
  }

  void _confirmNewTag() {
    final typed = _newTagCtrl.text.trim();
    if (typed.isEmpty) {
      _showMsg('請輸入新標籤名稱');
      return;
    }
    setState(() {
      if (!_availableTags.contains(typed)) {
        _availableTags.add(typed);
      }
      if (!_selectedTags.contains(typed)) {
        _selectedTags.add(typed);
      }
      _isCreatingNewTag = false;
      _newTagCtrl.clear();
    });
  }

  Future<void> _onImageCropped(String newPath) async {
    setState(() {
      _imagePath = newPath;
      _cachedEmbeddingPath = null;
      _cachedEmbedding = null;
      _acknowledgedDuplicatePath = null;
    });

    if (widget.existingItem != null || NookVectorCache.instance.count == 0) {
      return;
    }

    setState(() => _isCheckingDuplicate = true);
    try {
      final embedding = await FeatureExtractorService.extractFromFile(
        newPath,
        squareFraction: 1.0,
        buildPrototype: true,
      );
      if (!mounted || _imagePath != newPath) return;

      _cachedEmbeddingPath = newPath;
      _cachedEmbedding = embedding;

      final similarItems = NookVectorCache.instance.searchTopMatches(
        embedding,
        topK: 3,
        minThreshold: _duplicateCheckThreshold,
      );

      if (mounted) {
        setState(() => _isCheckingDuplicate = false);
      }

      if (similarItems.isNotEmpty && mounted) {
        final shouldContinue = await _confirmDuplicateDialog(
          similarItems,
          isDuringCrop: true,
        );
        if (!mounted) return;
        if (shouldContinue) {
          setState(() {
            _acknowledgedDuplicatePath = newPath;
          });
        } else {
          Navigator.of(context).pop(false);
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isCheckingDuplicate = false);
      }
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 92,
      );
      if (picked == null || !mounted) return;

      if (source == ImageSource.gallery) {
        final croppedPath =
            await showSquareImageCropperDialog(context, picked.path);
        if (croppedPath != null && mounted) {
          await _onImageCropped(croppedPath);
        }
      } else {
        final finalPath =
            await FeatureExtractorService.cropToSquareIfNeeded(picked.path);
        if (mounted) {
          await _onImageCropped(finalPath);
        }
      }
    } on UnimplementedError {
      _showMsg('目前桌面環境不支援直接開啟相機，請改用「從相簿選圖」');
    } on PlatformException catch (e) {
      _showMsg('無法開啟相機或相簿：${e.message ?? e.code}');
    }
  }

  Future<void> _recropCurrentImage() async {
    final current = _imagePath;
    if (current == null ||
        !File(current).existsSync() ||
        _isSaving ||
        _isCheckingDuplicate) {
      return;
    }

    final croppedPath = await showSquareImageCropperDialog(context, current);
    if (croppedPath != null && mounted) {
      await _onImageCropped(croppedPath);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_dateCtrl.text) ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 2),
    );
    if (picked != null && mounted) {
      setState(() {
        _dateCtrl.text = picked.toIso8601String().split('T').first;
      });
    }
  }

  Future<bool> _confirmDuplicateDialog(
    List<MatchResult> matches, {
    bool isDuringCrop = true,
  }) async {
    final rateSvc = ExchangeRateService.instance;

    final proceed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        final primaryColor = Theme.of(ctx).colorScheme.primary;
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final dialogBg = isDark ? const Color(0xFF1A202C) : Colors.white;
        final itemBg =
            isDark ? const Color(0xFF11151E) : const Color(0xFFF3F4F6);
        final titleColor = isDark ? Colors.white : const Color(0xFF111827);
        final bodyColor =
            isDark ? Colors.white70 : const Color(0xFF374151);
        final subColor =
            isDark ? Colors.white54 : const Color(0xFF6B7280);

        return AlertDialog(
          backgroundColor: dialogBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: primaryColor,
                size: 24,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '疑似已有相似收藏',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: titleColor,
                  ),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isDuringCrop
                      ? '收藏庫中已有高度相似的紀錄，確定要繼續新增這筆資料嗎？'
                      : '收藏庫中已有高度相似的紀錄，確定仍要新增這筆資料嗎？',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: bodyColor,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 12),
                ...matches.map((m) {
                  final file = File(m.item.imagePath);
                  final pct = (m.similarity * 100).toStringAsFixed(0);
                  final priceStr = m.item.price != null
                      ? ' • ${rateSvc.formatPriceWithTwd(m.item.price, m.item.currency)}'
                      : '';

                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: itemBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: primaryColor.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: m.item.imagePath.isNotEmpty &&
                                  file.existsSync()
                              ? Image.file(
                                  file,
                                  width: 52,
                                  height: 52,
                                  fit: BoxFit.cover,
                                )
                              : Container(
                                  width: 52,
                                  height: 52,
                                  color: Colors.black12,
                                  child: Icon(
                                    Icons.toys_rounded,
                                    color: subColor,
                                  ),
                                ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                m.item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                  color: titleColor,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                m.item.tags.join(' / '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: primaryColor,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${m.item.purchaseDate}$priceStr',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: subColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: primaryColor.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$pct%\n相似',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: primaryColor,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消新增'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(isDuringCrop ? '繼續填寫' : '仍要儲存'),
            ),
          ],
        );
      },
    );

    return proceed == true;
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      _showMsg('請輸入收藏名稱');
      return;
    }
    if (_imagePath == null || !File(_imagePath!).existsSync()) {
      _showMsg('請先拍攝或選擇一張收藏照片');
      return;
    }

    if (_isCreatingNewTag && _newTagCtrl.text.trim().isNotEmpty) {
      final typed = _newTagCtrl.text.trim();
      if (!_availableTags.contains(typed)) _availableTags.add(typed);
      if (!_selectedTags.contains(typed)) _selectedTags.add(typed);
    }

    if (_selectedTags.isEmpty) {
      _showMsg('請至少選擇一個標籤');
      return;
    }

    final rawPriceText = _priceCtrl.text.trim();
    double? parsedPrice;
    if (rawPriceText.isNotEmpty) {
      parsedPrice = double.tryParse(rawPriceText);
      if (parsedPrice == null || parsedPrice < 0) {
        _showMsg('請輸入有效的購入價格');
        return;
      }
    }

    setState(() => _isSaving = true);

    try {
      final currentPath = _imagePath!;
      final embedding =
          (_cachedEmbeddingPath == currentPath && _cachedEmbedding != null)
              ? _cachedEmbedding!
              : await FeatureExtractorService.extractFromFile(
                  currentPath,
                  squareFraction: 1.0,
                  buildPrototype: true,
                );

      if (widget.existingItem == null &&
          NookVectorCache.instance.count > 0 &&
          _acknowledgedDuplicatePath != currentPath) {
        final similarItems = NookVectorCache.instance.searchTopMatches(
          embedding,
          topK: 3,
          minThreshold: _duplicateCheckThreshold,
        );
        if (similarItems.isNotEmpty && mounted) {
          final shouldProceed = await _confirmDuplicateDialog(
            similarItems,
            isDuringCrop: false,
          );
          if (!shouldProceed) {
            if (mounted) setState(() => _isSaving = false);
            return;
          }
        }
      }

      final permanentPath =
          await NookDatabase.instance.savePermanentImage(currentPath);

      final dateStr = _dateCtrl.text.trim();
      final note = _noteCtrl.text.trim();
      final finalTags = List<String>.from(_selectedTags)
        ..sort((a, b) {
          final ia = _availableTags.indexOf(a);
          final ib = _availableTags.indexOf(b);
          final ra = ia == -1 ? 999999 : ia;
          final rb = ib == -1 ? 999999 : ib;
          return ra.compareTo(rb);
        });

      if (widget.existingItem == null) {
        final newItem = CollectionItem(
          name: name,
          tags: finalTags,
          purchaseDate: dateStr,
          price: parsedPrice,
          currency: _selectedCurrency,
          note: note,
          imagePath: permanentPath,
          embedding: embedding,
          createdAt: DateTime.now().toIso8601String(),
        );
        await NookDatabase.instance.insertItem(newItem);
      } else {
        final updated = widget.existingItem!.copyWith(
          name: name,
          tags: finalTags,
          purchaseDate: dateStr,
          price: parsedPrice,
          clearPrice: parsedPrice == null,
          currency: _selectedCurrency,
          note: note,
          imagePath: permanentPath,
          embedding: embedding,
        );
        await NookDatabase.instance.updateItem(updated);
      }

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        _showMsg('儲存失敗：$e');
      }
    }
  }

  void _showMsg(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final isEdit = widget.existingItem != null;
    final hasImage = _imagePath != null && File(_imagePath!).existsSync();
    final isBusy = _isSaving || _isCheckingDuplicate;
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final sheetBg = isDark ? const Color(0xFF151922) : Colors.white;
    final innerBoxBg =
        isDark ? const Color(0xFF10141C) : const Color(0xFFF3F4F6);
    final imgBoxBg =
        isDark ? const Color(0xFF0E1117) : const Color(0xFFE5E9F2);
    final titleColor = isDark ? Colors.white : const Color(0xFF111827);
    final labelTextColor =
        isDark ? Colors.white70 : const Color(0xFF374151);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.22)
        : Colors.black.withValues(alpha: 0.14);

    final typedPrice = double.tryParse(_priceCtrl.text.trim());
    final showConvertedHint =
        _selectedCurrency != 'TWD' && typedPrice != null && typedPrice > 0;

    final orderedTags = <String>[
      ..._availableTags.where((t) => _selectedTags.contains(t)),
      ..._availableTags.where((t) => !_selectedTags.contains(t)),
    ];
    final canToggleExpand = orderedTags.length > 4;

    final tagWrap = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ...orderedTags.map((tag) {
          final isSelected = _selectedTags.contains(tag);
          return FilterChip(
            label: Text(tag),
            selected: isSelected,
            visualDensity: VisualDensity.compact,
            onSelected: isBusy ? null : (_) => _toggleTag(tag),
          );
        }),
        ActionChip(
          avatar: Icon(
            Icons.add_circle_outline,
            size: 16,
            color: colorScheme.primary,
          ),
          label: Text(
            '新增標籤',
            style: TextStyle(
              color: colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          visualDensity: VisualDensity.compact,
          onPressed: isBusy
              ? null
              : () => setState(
                    () => _isCreatingNewTag = !_isCreatingNewTag,
                  ),
        ),
      ],
    );

    return Container(
      padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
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
              Text(
                isEdit ? '編輯資料' : '新增至收藏庫',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  GestureDetector(
                    onTap: hasImage && !isBusy ? _recropCurrentImage : null,
                    child: Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
                            width: 96,
                            height: 96,
                            color: imgBoxBg,
                            child: hasImage
                                ? Image.file(
                                    File(_imagePath!),
                                    fit: BoxFit.cover,
                                  )
                                : Icon(
                                    Icons.add_photo_alternate_outlined,
                                    size: 34,
                                    color: isDark
                                        ? Colors.white38
                                        : const Color(0xFF9CA3AF),
                                  ),
                          ),
                        ),
                        if (_isCheckingDuplicate)
                          Positioned.fill(
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: const Center(
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                  ),
                                ),
                              ),
                            ),
                          )
                        else if (hasImage)
                          Positioned(
                            right: 4,
                            bottom: 4,
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(
                                Icons.crop_rounded,
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: isBusy
                              ? null
                              : () => _pickImage(ImageSource.camera),
                          icon: const Icon(Icons.camera_alt_outlined, size: 18),
                          label: const Text('相機拍攝'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: isBusy
                              ? null
                              : () => _pickImage(ImageSource.gallery),
                          icon: const Icon(
                            Icons.photo_library_outlined,
                            size: 18,
                          ),
                          label: const Text('從相簿選圖'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: '收藏名稱',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                decoration: BoxDecoration(
                  color: innerBoxBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '標籤（可複選）',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: labelTextColor,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '已選 ${_selectedTags.length} 個',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: colorScheme.primary,
                          ),
                        ),
                        if (canToggleExpand) ...[
                          const SizedBox(width: 8),
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => setState(
                              () => _isTagsExpanded = !_isTagsExpanded,
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : Colors.black.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _isTagsExpanded ? '收合' : '全部展開',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: labelTextColor,
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  Icon(
                                    _isTagsExpanded
                                        ? Icons.expand_less_rounded
                                        : Icons.expand_more_rounded,
                                    size: 15,
                                    color: labelTextColor,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_isTagsExpanded || !canToggleExpand)
                      tagWrap
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxHeight: _collapsedTagAreaMaxHeight,
                        ),
                        child: Scrollbar(
                          controller: _tagScrollCtrl,
                          thumbVisibility: orderedTags.length > 6,
                          radius: const Radius.circular(4),
                          thickness: 3,
                          child: SingleChildScrollView(
                            controller: _tagScrollCtrl,
                            padding: const EdgeInsets.only(right: 6),
                            child: tagWrap,
                          ),
                        ),
                      ),
                    if (_isCreatingNewTag) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _newTagCtrl,
                              autofocus: true,
                              onSubmitted: (_) => _confirmNewTag(),
                              decoration: const InputDecoration(
                                labelText: '輸入新標籤名稱',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            onPressed: _confirmNewTag,
                            child: const Text('確認標籤'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _dateCtrl,
                readOnly: true,
                onTap: _pickDate,
                decoration: const InputDecoration(
                  labelText: '購入日期',
                  suffixIcon: Icon(Icons.calendar_today, size: 18),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 10,
                    child: DropdownButtonFormField<String>(
                      value: _selectedCurrency,
                      isExpanded: true,
                      dropdownColor:
                          isDark ? const Color(0xFF1E2430) : Colors.white,
                      decoration: const InputDecoration(
                        labelText: '貨幣',
                        border: OutlineInputBorder(),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 12, vertical: 15),
                      ),
                      items: ExchangeRateService.currencies
                          .map(
                            (c) => DropdownMenuItem<String>(
                              value: c.code,
                              child: Text(
                                c.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: isBusy
                          ? null
                          : (val) {
                              if (val != null) {
                                setState(() => _selectedCurrency = val);
                              }
                            },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 11,
                    child: TextField(
                      controller: _priceCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                          RegExp(r'^\d*\.?\d{0,2}'),
                        ),
                      ],
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: '購入價格（選填）',
                        prefixText:
                            '${ExchangeRateService.getCurrencyInfo(_selectedCurrency).symbol} ',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              if (showConvertedHint) ...[
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    '依當下匯率換算：${ExchangeRateService.instance.formatPriceWithTwd(typedPrice, _selectedCurrency)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.primary,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _noteCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: '備註（購入地點、款式特徵等）',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  onPressed: isBusy ? null : _save,
                  icon: isBusy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_rounded),
                  label: Text(
                    _isCheckingDuplicate
                        ? '正在比對現有收藏...'
                        : (_isSaving
                            ? '正在計算特徵向量並存檔...'
                            : (isEdit ? '儲存變更' : '儲存並建立向量快取')),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}