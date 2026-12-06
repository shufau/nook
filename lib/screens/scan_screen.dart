import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../models/collection_item.dart';
import '../services/nook_database.dart';
import '../services/feature_extractor.dart';
import '../services/settings_service.dart';
import '../services/vector_cache.dart';
import '../widgets/add_edit_item_sheet.dart';
import '../widgets/match_result_card.dart';

class ScanScreen extends StatefulWidget {
  final VoidCallback onDatabaseChanged;
  final bool isActiveTab;

  const ScanScreen({
    super.key,
    required this.onDatabaseChanged,
    this.isActiveTab = true,
  });

  @override
  State<ScanScreen> createState() => ScanScreenState();
}

class ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  static const double _previewHeight = 265;
  static const double _squareFraction =
      FeatureExtractorService.scanAimBoxFraction;

  static const double _baseDisplayThreshold = 0.60;

  static const int _liveScanIntervalMs = 1000;
  static const int _resultHoldDurationMs = 2000;

  final _picker = ImagePicker();
  final TransformationController _photoTransformCtrl = TransformationController();
  Timer? _photoReevalDebounce;

  CameraController? _cameraController;
  bool _cameraReady = false;
  String? _cameraErrorMsg;

  double _minCamZoom = 1.0;
  double _maxCamZoom = 4.0;
  double _currentCamZoom = 1.0;
  double _basePinchCamZoom = 1.0;

  double _currentPhotoZoom = 1.0;
  double _defaultPhotoZoom = 1.0;
  double _minPhotoZoom = 0.35;
  bool _isReevaluatingPhoto = false;

  bool _liveAutoScan = true;
  bool _isFrozenPhoto = false;
  String? _frozenImagePath;

  DateTime _lastStreamScanTime = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastMatchHoldUntil = DateTime.fromMillisecondsSinceEpoch(0);
  bool _isStreamProcessing = false;
  bool _isBusyAction = false;

  double _lastPreviewWidth = 360;
  double _lastAimBoxSize = _previewHeight * _squareFraction;

  List<MatchResult> _matches = [];
  int _lastElapsedMs = 0;

  bool get isFrozenPhoto => _isFrozenPhoto;

  double get _duplicateWarningThreshold =>
      SettingsService.instance.duplicateAlertThreshold;

  double get _effectiveMatchThreshold =>
      min(_baseDisplayThreshold, _duplicateWarningThreshold);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _photoTransformCtrl.addListener(_onPhotoTransformChanged);
    _initCameraIfMobile();
  }

  void _onPhotoTransformChanged() {
    final s = _photoTransformCtrl.value.storage[0];
    if ((s - _currentPhotoZoom).abs() > 0.01 && mounted) {
      setState(() => _currentPhotoZoom = s);
    }
  }

  @override
  void didUpdateWidget(covariant ScanScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActiveTab != widget.isActiveTab) {
      if (widget.isActiveTab && !_isFrozenPhoto) {
        _startStreamIfNeeded();
      } else {
        _stopStreamIfNeeded();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final ctrl = _cameraController;
    if (ctrl == null || !ctrl.value.isInitialized) return;

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _stopStreamIfNeeded();
    } else if (state == AppLifecycleState.resumed &&
        widget.isActiveTab &&
        !_isFrozenPhoto) {
      _startStreamIfNeeded();
    }
  }

  Future<void> _initCameraIfMobile() async {
    if (!(Platform.isAndroid || Platform.isIOS)) {
      setState(() {
        _cameraReady = false;
        _cameraErrorMsg = '桌面預覽模式（請點下方「相簿選圖」進行比對測試）';
      });
      return;
    }

    try {
      await FeatureExtractorService.ensureInitialized();

      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        setState(() {
          _cameraReady = false;
          _cameraErrorMsg = '裝置找不到可用相機，請使用「相簿選圖」';
        });
        return;
      }

      final backCam = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final ctrl = CameraController(
        backCam,
        ResolutionPreset.medium,
        enableAudio: false,
      );

      await ctrl.initialize();
      final minZ = await ctrl.getMinZoomLevel();
      final maxZ = await ctrl.getMaxZoomLevel();

      if (!mounted) {
        await ctrl.dispose();
        return;
      }

      setState(() {
        _cameraController = ctrl;
        _minCamZoom = minZ;
        _maxCamZoom = min(maxZ, 5.0);
        _currentCamZoom = minZ;
        _cameraReady = true;
        _cameraErrorMsg = null;
      });

      if (widget.isActiveTab && !_isFrozenPhoto) {
        await _startStreamIfNeeded();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _cameraReady = false;
        _cameraErrorMsg = '無法開啟相機預覽（請確認相機權限或改用相簿選圖）';
      });
    }
  }

  Future<void> _setCameraZoom(double zoom) async {
    final ctrl = _cameraController;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final clamped = zoom.clamp(_minCamZoom, _maxCamZoom);
    if ((clamped - _currentCamZoom).abs() < 0.02) return;
    try {
      await ctrl.setZoomLevel(clamped);
      if (mounted) {
        setState(() => _currentCamZoom = clamped);
      }
    } catch (_) {}
  }

  Future<Size?> _getOrientedImageSize(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final size = Size(
        frame.image.width.toDouble(),
        frame.image.height.toDouble(),
      );
      frame.image.dispose();
      codec.dispose();
      return size;
    } catch (_) {
      return null;
    }
  }

  Matrix4 _buildCenteredPhotoMatrix(double scale) {
    final cx = _lastPreviewWidth / 2.0;
    final cy = _previewHeight / 2.0;
    final tx = cx * (1.0 - scale);
    final ty = cy * (1.0 - scale);
    return Matrix4.translationValues(tx, ty, 0.0)..scale(scale);
  }

  void _setPhotoZoomCentered(double targetScale) {
    final clamped = targetScale.clamp(_minPhotoZoom, 5.0);
    final storage = _photoTransformCtrl.value.storage;
    final curScale = storage[0].abs() > 1e-6 ? storage[0] : 1.0;
    final curTx = storage[12];
    final curTy = storage[13];

    final cx = _lastPreviewWidth / 2.0;
    final cy = _previewHeight / 2.0;

    final childCenterX = (cx - curTx) / curScale;
    final childCenterY = (cy - curTy) / curScale;

    final newTx = cx - clamped * childCenterX;
    final newTy = cy - clamped * childCenterY;

    _photoTransformCtrl.value = Matrix4.translationValues(newTx, newTy, 0.0)
      ..scale(clamped);
    _schedulePhotoReeval();
  }

  void _resetPhotoTransform() {
    _photoTransformCtrl.value = _buildCenteredPhotoMatrix(_defaultPhotoZoom);
    _schedulePhotoReeval();
  }

  void _schedulePhotoReeval() {
    if (!_isFrozenPhoto || _frozenImagePath == null) return;
    _photoReevalDebounce?.cancel();
    _photoReevalDebounce = Timer(const Duration(milliseconds: 220), () {
      _reevaluateFrozenPhoto();
    });
  }

  Future<void> _reevaluateFrozenPhoto() async {
    final path = _frozenImagePath;
    if (!_isFrozenPhoto || path == null || _isReevaluatingPhoto) return;

    _isReevaluatingPhoto = true;
    try {
      final sw = Stopwatch()..start();
      final queryVec = await FeatureExtractorService.extractFromTransformedFile(
        path,
        viewWidth: _lastPreviewWidth,
        viewHeight: _previewHeight,
        boxSize: _lastAimBoxSize,
        transformStorage: _photoTransformCtrl.value.storage,
      );
      final found = NookVectorCache.instance.searchTopMatches(
        queryVec,
        topK: 3,
        minThreshold: _effectiveMatchThreshold,
      );
      sw.stop();

      if (mounted && _isFrozenPhoto) {
        setState(() {
          _matches = found;
          _lastElapsedMs = sw.elapsedMilliseconds;
        });
      }
    } finally {
      _isReevaluatingPhoto = false;
    }
  }

  Future<void> _startStreamIfNeeded() async {
    final ctrl = _cameraController;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (ctrl.value.isStreamingImages) return;

    try {
      await ctrl.startImageStream(_onCameraFrame);
    } catch (_) {}
  }

  Future<void> _stopStreamIfNeeded() async {
    final ctrl = _cameraController;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (!ctrl.value.isStreamingImages) return;

    try {
      await ctrl.stopImageStream();
    } catch (_) {}
  }

  Future<void> _onCameraFrame(CameraImage image) async {
    if (!_liveAutoScan || _isFrozenPhoto || _isBusyAction || _isStreamProcessing) {
      return;
    }
    if (NookVectorCache.instance.count == 0) return;

    final now = DateTime.now();
    if (_matches.isNotEmpty && now.isBefore(_lastMatchHoldUntil)) {
      return;
    }
    if (now.difference(_lastStreamScanTime).inMilliseconds <
        _liveScanIntervalMs) {
      return;
    }

    _lastStreamScanTime = now;
    _isStreamProcessing = true;

    try {
      final sensorOrientation =
          _cameraController?.description.sensorOrientation ?? 90;
      final sw = Stopwatch()..start();
      final queryVec = await FeatureExtractorService.extractFromCameraImage(
        image,
        sensorOrientation: sensorOrientation,
        squareFraction: _squareFraction,
      );
      final found = NookVectorCache.instance.searchTopMatches(
        queryVec,
        topK: 3,
        minThreshold: _effectiveMatchThreshold,
      );
      sw.stop();

      if (mounted && !_isFrozenPhoto && widget.isActiveTab) {
        if (found.isNotEmpty) {
          _lastMatchHoldUntil = DateTime.now().add(
            const Duration(milliseconds: _resultHoldDurationMs),
          );
        }
        setState(() {
          _matches = found;
          _lastElapsedMs = sw.elapsedMilliseconds;
        });
      }
    } finally {
      _isStreamProcessing = false;
    }
  }

  Future<void> _captureAndFreeze() async {
    final ctrl = _cameraController;
    if (ctrl == null || !ctrl.value.isInitialized) {
      _showSnack('目前無法使用即時相機，請使用右側「相簿選圖」');
      return;
    }

    setState(() => _isBusyAction = true);
    try {
      await _stopStreamIfNeeded();
      final xfile = await ctrl.takePicture();

      final imgSize = await _getOrientedImageSize(xfile.path);
      double initialZoom = 1.0;
      if (imgSize != null && imgSize.width > 0 && imgSize.height > 0) {
        final containScale = min(
          _lastPreviewWidth / imgSize.width,
          _previewHeight / imgSize.height,
        );
        final coverScale = max(
          _lastPreviewWidth / imgSize.width,
          _previewHeight / imgSize.height,
        );
        if (containScale > 0) {
          initialZoom = (coverScale / containScale).clamp(0.35, 5.0);
        }
      }

      _defaultPhotoZoom = initialZoom;
      _minPhotoZoom = min(0.5, initialZoom);
      _photoTransformCtrl.value = _buildCenteredPhotoMatrix(initialZoom);

      final sw = Stopwatch()..start();
      final queryVec = await FeatureExtractorService.extractFromTransformedFile(
        xfile.path,
        viewWidth: _lastPreviewWidth,
        viewHeight: _previewHeight,
        boxSize: _lastAimBoxSize,
        transformStorage: _photoTransformCtrl.value.storage,
      );
      final found = NookVectorCache.instance.searchTopMatches(
        queryVec,
        topK: 3,
        minThreshold: _effectiveMatchThreshold,
      );
      sw.stop();

      if (!mounted) return;
      _lastMatchHoldUntil = DateTime.fromMillisecondsSinceEpoch(0);
      setState(() {
        _isFrozenPhoto = true;
        _frozenImagePath = xfile.path;
        _currentPhotoZoom = initialZoom;
        _matches = found;
        _lastElapsedMs = sw.elapsedMilliseconds;
        _isBusyAction = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isBusyAction = false);
      _showSnack('拍照失敗：$e');
      await _startStreamIfNeeded();
    }
  }

  Future<void> resumeLiveCamera() async {
    _photoReevalDebounce?.cancel();
    _defaultPhotoZoom = 1.0;
    _minPhotoZoom = 0.35;
    _photoTransformCtrl.value = Matrix4.identity();
    _lastMatchHoldUntil = DateTime.fromMillisecondsSinceEpoch(0);
    setState(() {
      _isFrozenPhoto = false;
      _frozenImagePath = null;
      _currentPhotoZoom = 1.0;
      _matches = [];
    });
    await _startStreamIfNeeded();
  }

  Future<void> _pickFromGallery() async {
    try {
      await _stopStreamIfNeeded();
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 90,
      );
      if (picked == null) {
        if (!_isFrozenPhoto) await _startStreamIfNeeded();
        return;
      }

      setState(() => _isBusyAction = true);

      final imgSize = await _getOrientedImageSize(picked.path);
      double initialZoom = _squareFraction;
      if (imgSize != null && imgSize.width > 0 && imgSize.height > 0) {
        final containScale = min(
          _lastPreviewWidth / imgSize.width,
          _previewHeight / imgSize.height,
        );
        final dispW = imgSize.width * containScale;
        final dispH = imgSize.height * containScale;
        final maxDispSide = max(dispW, dispH);
        if (maxDispSide > 0) {
          initialZoom = (_lastAimBoxSize / maxDispSide).clamp(0.35, 5.0);
        }
      }

      _defaultPhotoZoom = initialZoom;
      _minPhotoZoom = min(0.35, initialZoom);
      _photoTransformCtrl.value = _buildCenteredPhotoMatrix(initialZoom);

      final sw = Stopwatch()..start();
      final queryVec = await FeatureExtractorService.extractFromTransformedFile(
        picked.path,
        viewWidth: _lastPreviewWidth,
        viewHeight: _previewHeight,
        boxSize: _lastAimBoxSize,
        transformStorage: _photoTransformCtrl.value.storage,
      );
      final found = NookVectorCache.instance.searchTopMatches(
        queryVec,
        topK: 3,
        minThreshold: _effectiveMatchThreshold,
      );
      sw.stop();

      if (!mounted) return;
      _lastMatchHoldUntil = DateTime.fromMillisecondsSinceEpoch(0);
      setState(() {
        _isFrozenPhoto = true;
        _frozenImagePath = picked.path;
        _currentPhotoZoom = initialZoom;
        _matches = found;
        _lastElapsedMs = sw.elapsedMilliseconds;
        _isBusyAction = false;
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() => _isBusyAction = false);
      _showSnack('無法開啟相簿：${e.message ?? e.code}');
    }
  }

  Future<void> _openAddSheet() async {
    String? initialPath;

    if (_isFrozenPhoto && _frozenImagePath != null) {
      setState(() => _isBusyAction = true);
      try {
        initialPath =
            await FeatureExtractorService.cropTransformedBoxToTempFile(
          _frozenImagePath!,
          viewWidth: _lastPreviewWidth,
          viewHeight: _previewHeight,
          boxSize: _lastAimBoxSize,
          transformStorage: _photoTransformCtrl.value.storage,
        );
      } catch (_) {
        initialPath = _frozenImagePath;
      }
      if (mounted) setState(() => _isBusyAction = false);
    } else if (_cameraController != null &&
        _cameraController!.value.isInitialized) {
      setState(() => _isBusyAction = true);
      try {
        await _stopStreamIfNeeded();
        final shot = await _cameraController!.takePicture();
        initialPath = await FeatureExtractorService.cropVisibleBoxToFile(
          shot.path,
          viewWidth: _lastPreviewWidth,
          viewHeight: _previewHeight,
          boxSize: _lastAimBoxSize,
        );
      } catch (_) {}
      if (mounted) setState(() => _isBusyAction = false);
    }

    if (!mounted) return;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddEditItemSheet(initialImagePath: initialPath),
    );

    if (saved == true) {
      widget.onDatabaseChanged();
      if (initialPath != null && mounted) {
        final queryVec = await FeatureExtractorService.extractFromFile(
          initialPath,
          squareFraction: 1.0,
        );
        final found = NookVectorCache.instance.searchTopMatches(
          queryVec,
          topK: 3,
          minThreshold: _effectiveMatchThreshold,
        );
        if (mounted) {
          _lastMatchHoldUntil = DateTime.fromMillisecondsSinceEpoch(0);
          setState(() => _matches = found);
        }
      }
    }

    if (!_isFrozenPhoto) {
      await _startStreamIfNeeded();
    }
  }

  void _openDetail(MatchResult match) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => ItemDetailSheet(
        item: match.item,
        similarity: match.similarity,
        onEdit: () async {
          Navigator.of(sheetCtx).pop();
          final updated = await showModalBottomSheet<bool>(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) => AddEditItemSheet(existingItem: match.item),
          );
          if (updated == true) {
            widget.onDatabaseChanged();
            _lastMatchHoldUntil = DateTime.fromMillisecondsSinceEpoch(0);
            setState(() {});
          }
        },
        onDelete: () async {
          final confirmed = await showDialog<bool>(
            context: sheetCtx,
            builder: (dialogCtx) => AlertDialog(
              title: const Text('移至垃圾桶'),
              content: Text(
                '確定要將「${match.item.name}」移至垃圾桶嗎？\n項目將在垃圾桶保留 30 天，期間隨時可還原。',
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
          await NookDatabase.instance.moveToTrash(match.item);
          widget.onDatabaseChanged();
          _lastMatchHoldUntil = DateTime.fromMillisecondsSinceEpoch(0);
          if (mounted) {
            setState(() {
              _matches.removeWhere((m) => m.item.id == match.item.id);
            });
            _showSnack('已將「${match.item.name}」移至垃圾桶（30 天後自動刪除）');
          }
        },
      ),
    );
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  void dispose() {
    _photoReevalDebounce?.cancel();
    _photoTransformCtrl.removeListener(_onPhotoTransformChanged);
    _photoTransformCtrl.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _cameraController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cachedCount = NookVectorCache.instance.count;

    final panelBg = isDark ? const Color(0xFF131720) : Colors.white;
    final previewBg =
        isDark ? const Color(0xFF151A23) : const Color(0xFFE5E9F2);
    final titleColor = isDark ? Colors.white : const Color(0xFF111827);
    final mutedText =
        isDark ? Colors.white54 : const Color(0xFF6B7280);
    final subtleText =
        isDark ? Colors.white38 : const Color(0xFF9CA3AF);

    return ListenableBuilder(
      listenable: SettingsService.instance,
      builder: (context, _) {
        final hasDuplicateRisk = _matches.isNotEmpty &&
            _matches.first.similarity >= _duplicateWarningThreshold;

        return Scaffold(
          appBar: AppBar(
            title: const Text(
              'NOOK',
              style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.4),
            ),
            actions: [
              if (_cameraReady && !_isFrozenPhoto)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    label: Text(
                      _liveAutoScan ? '即時辨識中' : '暫停辨識',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    selected: _liveAutoScan,
                    onSelected: (val) => setState(() => _liveAutoScan = val),
                  ),
                ),
              Container(
                margin: const EdgeInsets.only(right: 16),
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: colorScheme.primary.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.bolt_rounded,
                      size: 15,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      '$cachedCount 筆',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final shortSide = min(constraints.maxWidth, _previewHeight);
                    final aimBoxSize = shortSide * _squareFraction;
                    _lastPreviewWidth = constraints.maxWidth;
                    _lastAimBoxSize = aimBoxSize;

                    return ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: Container(
                        height: _previewHeight,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: previewBg,
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.09)
                                : Colors.black.withValues(alpha: 0.08),
                          ),
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            if (_isFrozenPhoto &&
                                _frozenImagePath != null &&
                                File(_frozenImagePath!).existsSync())
                              InteractiveViewer(
                                transformationController: _photoTransformCtrl,
                                minScale: _minPhotoZoom,
                                maxScale: 5.0,
                                boundaryMargin: const EdgeInsets.all(200),
                                onInteractionEnd: (_) => _schedulePhotoReeval(),
                                child: SizedBox(
                                  width: constraints.maxWidth,
                                  height: _previewHeight,
                                  child: Image.file(
                                    File(_frozenImagePath!),
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              )
                            else if (_cameraReady && _cameraController != null)
                              GestureDetector(
                                onScaleStart: (_) {
                                  _basePinchCamZoom = _currentCamZoom;
                                },
                                onScaleUpdate: (details) {
                                  if ((details.scale - 1.0).abs() > 0.01) {
                                    _setCameraZoom(
                                      _basePinchCamZoom * details.scale,
                                    );
                                  }
                                },
                                child: SizedBox.expand(
                                  child: FittedBox(
                                    fit: BoxFit.cover,
                                    child: SizedBox(
                                      width: _cameraController!
                                              .value.previewSize?.height ??
                                          300,
                                      height: _cameraController!
                                              .value.previewSize?.width ??
                                          300,
                                      child: CameraPreview(_cameraController!),
                                    ),
                                  ),
                                ),
                              )
                            else
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 24),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(14),
                                      decoration: BoxDecoration(
                                        color: colorScheme.primary
                                            .withValues(alpha: 0.14),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        Icons.center_focus_strong_rounded,
                                        size: 38,
                                        color: colorScheme.primary,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      _cameraErrorMsg ?? '正在初始化相機鏡頭...',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: isDark
                                            ? Colors.white70
                                            : const Color(0xFF374151),
                                        fontSize: 13.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                            IgnorePointer(
                              child: Container(
                                width: aimBoxSize,
                                height: aimBoxSize,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(22),
                                  border: Border.all(
                                    color: hasDuplicateRisk
                                        ? colorScheme.primary
                                        : (isDark
                                            ? Colors.white
                                                .withValues(alpha: 0.55)
                                            : Colors.black
                                                .withValues(alpha: 0.35)),
                                    width: hasDuplicateRisk ? 2.4 : 2.0,
                                  ),
                                ),
                              ),
                            ),

                            Positioned(
                              top: 12,
                              left: 12,
                              child: IgnorePointer(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.58),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    _isFrozenPhoto
                                        ? '雙指縮放・單指拖曳調整框內範圍'
                                        : (_cameraReady
                                            ? '將目標放入框內辨識（雙指可變焦）'
                                            : '相簿比對模式'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            if (_isFrozenPhoto)
                              Positioned(
                                top: 10,
                                right: 12,
                                child: Material(
                                  color: Colors.black.withValues(alpha: 0.62),
                                  borderRadius: BorderRadius.circular(14),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(14),
                                    onTap: _resetPhotoTransform,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 5,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.refresh_rounded,
                                            size: 14,
                                            color: Colors.white,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            '${_currentPhotoZoom.toStringAsFixed(1)}x',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),

                            if (_isFrozenPhoto ||
                                (_cameraReady && _maxCamZoom > _minCamZoom))
                              Positioned(
                                left: 14,
                                right: 14,
                                bottom: 8,
                                child: Container(
                                  height: 30,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.52),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.zoom_out_rounded,
                                        size: 16,
                                        color: Colors.white70,
                                      ),
                                      Expanded(
                                        child: SliderTheme(
                                          data: SliderTheme.of(context).copyWith(
                                            trackHeight: 2.5,
                                            thumbShape:
                                                const RoundSliderThumbShape(
                                              enabledThumbRadius: 6,
                                            ),
                                            overlayShape:
                                                const RoundSliderOverlayShape(
                                              overlayRadius: 12,
                                            ),
                                          ),
                                          child: Slider(
                                            value: _isFrozenPhoto
                                                ? _currentPhotoZoom.clamp(
                                                    _minPhotoZoom, 5.0)
                                                : _currentCamZoom.clamp(
                                                    _minCamZoom, _maxCamZoom),
                                            min: _isFrozenPhoto
                                                ? _minPhotoZoom
                                                : _minCamZoom,
                                            max: _isFrozenPhoto
                                                ? 5.0
                                                : _maxCamZoom,
                                            onChanged: (val) {
                                              if (_isFrozenPhoto) {
                                                _setPhotoZoomCentered(val);
                                              } else {
                                                _setCameraZoom(val);
                                              }
                                            },
                                          ),
                                        ),
                                      ),
                                      const Icon(
                                        Icons.zoom_in_rounded,
                                        size: 16,
                                        color: Colors.white70,
                                      ),
                                      const SizedBox(width: 6),
                                      SizedBox(
                                        width: 34,
                                        child: Text(
                                          '${(_isFrozenPhoto ? _currentPhotoZoom : _currentCamZoom).toStringAsFixed(1)}x',
                                          textAlign: TextAlign.right,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                            if (_isBusyAction)
                              Container(
                                color: Colors.black54,
                                child: const Center(
                                  child: CircularProgressIndicator(),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: _isFrozenPhoto && _cameraReady
                          ? FilledButton.tonalIcon(
                              onPressed:
                                  _isBusyAction ? null : resumeLiveCamera,
                              icon: const Icon(Icons.videocam_rounded),
                              label: const Text(
                                '恢復即時鏡頭',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              style: FilledButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                            )
                          : FilledButton.icon(
                              onPressed:
                                  _isBusyAction ? null : _captureAndFreeze,
                              icon: const Icon(Icons.camera_alt_rounded),
                              label: const Text(
                                '定格拍照辨識',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              style: FilledButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton.tonalIcon(
                        onPressed: _isBusyAction ? null : _pickFromGallery,
                        icon: const Icon(Icons.photo_library_rounded, size: 20),
                        label: const Text(
                          '相簿選圖',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  decoration: BoxDecoration(
                    color: panelBg,
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(28)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '比對結果',
                            style: TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: titleColor,
                            ),
                          ),
                          if (_lastElapsedMs > 0) ...[
                            const SizedBox(width: 8),
                            Text(
                              '(${_lastElapsedMs}ms)',
                              style: TextStyle(
                                fontSize: 12,
                                color: subtleText,
                              ),
                            ),
                          ],
                          const Spacer(),
                          if ((_isFrozenPhoto || _cameraReady) && !_isBusyAction)
                            TextButton.icon(
                              onPressed: _openAddSheet,
                              icon: const Icon(
                                Icons.add_circle_outline,
                                size: 18,
                              ),
                              label: const Text('新增至收藏'),
                            ),
                        ],
                      ),

                      if (hasDuplicateRisk && !_isBusyAction)
                        Container(
                          margin: const EdgeInsets.only(top: 6, bottom: 10),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.primary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: colorScheme.primary.withValues(alpha: 0.5),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.warning_amber_rounded,
                                color: colorScheme.primary,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '疑似已收藏過！（已達 ${(_duplicateWarningThreshold * 100).round()}% 提醒門檻）建議點擊下方卡片確認詳情',
                                  style: TextStyle(
                                    color: isDark
                                        ? Color.lerp(
                                            colorScheme.primary,
                                            Colors.white,
                                            0.35,
                                          )
                                        : colorScheme.primary,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        const SizedBox(height: 8),

                      Expanded(child: _buildResultBody(mutedText)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildResultBody(Color mutedText) {
    if (_isBusyAction) {
      return Center(
        child: Text(
          '正在提取特徵並比對向量快取...',
          style: TextStyle(color: mutedText),
        ),
      );
    }

    if (_matches.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              NookVectorCache.instance.count == 0
                  ? '目前收藏庫還是空的\n可對準目標按「新增至收藏」建立第一筆紀錄'
                  : (_isFrozenPhoto
                      ? '資料庫中找不到相似的紀錄\n這應該是你的新收藏！（可雙指縮放拖曳調整範圍）'
                      : '將鏡頭對準中央方框，或點「相簿選圖」比對'),
              textAlign: TextAlign.center,
              style: TextStyle(color: mutedText, height: 1.55),
            ),
            if (_isFrozenPhoto) ...[
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: _openAddSheet,
                icon: const Icon(Icons.add_rounded),
                label: const Text('立即加入收藏庫'),
              ),
            ],
          ],
        ),
      );
    }

    return ListView.separated(
      itemCount: _matches.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, idx) {
        final match = _matches[idx];
        return MatchResultCard(
          match: match,
          rank: idx + 1,
          onTap: () => _openDetail(match),
        );
      },
    );
  }
}