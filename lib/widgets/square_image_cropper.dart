import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as img;

/// 開啟 1:1 正方形手動對齊與縮放裁切視窗
/// 使用者確認後回傳裁切後的暫存圖片路徑；取消則回傳 null
Future<String?> showSquareImageCropperDialog(
  BuildContext context,
  String sourcePath,
) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SquareImageCropperDialog(sourcePath: sourcePath),
  );
}

class _SquareImageCropperDialog extends StatefulWidget {
  final String sourcePath;

  const _SquareImageCropperDialog({required this.sourcePath});

  @override
  State<_SquareImageCropperDialog> createState() =>
      _SquareImageCropperDialogState();
}

class _SquareImageCropperDialogState extends State<_SquareImageCropperDialog> {
  static const double _minScale = 0.7;
  static const double _maxScale = 5.0;

  final TransformationController _transformCtrl = TransformationController();

  img.Image? _bakedImage;
  Uint8List? _previewBytes;
  bool _isLoading = true;
  bool _isExporting = false;
  String? _errorMsg;

  double _viewportSize = 280.0;
  double _baseScale = 1.0;
  double _childW = 280.0;
  double _childH = 280.0;
  double _currentScale = 1.0;
  bool _initializedTransform = false;

  @override
  void initState() {
    super.initState();
    _transformCtrl.addListener(_onTransformChanged);
    _loadAndBakeImage();
  }

  void _onTransformChanged() {
    final s = _transformCtrl.value.storage[0];
    if ((s - _currentScale).abs() > 0.01 && mounted) {
      setState(() => _currentScale = s);
    }
  }

  Future<void> _loadAndBakeImage() async {
    try {
      final file = File(widget.sourcePath);
      if (!await file.exists()) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _errorMsg = '找不到選擇的圖片檔案';
          });
        }
        return;
      }

      final bytes = await file.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _errorMsg = '無法解析圖片格式';
          });
        }
        return;
      }

      // 先依 EXIF 轉正方向，確保預覽與最終像素裁切座標完全一致
      final baked = img.bakeOrientation(decoded);
      final previewJpg = Uint8List.fromList(img.encodeJpg(baked, quality: 92));

      if (!mounted) return;
      setState(() {
        _bakedImage = baked;
        _previewBytes = previewJpg;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMsg = '載入圖片失敗：$e';
      });
    }
  }

  void _configureViewport(double viewportSize) {
    final baked = _bakedImage;
    if (baked == null) return;

    final imgW = baked.width.toDouble();
    final imgH = baked.height.toDouble();
    final baseScale = viewportSize / min(imgW, imgH);
    final childW = imgW * baseScale;
    final childH = imgH * baseScale;

    _viewportSize = viewportSize;
    _baseScale = baseScale;
    _childW = childW;
    _childH = childH;

    if (!_initializedTransform) {
      _initializedTransform = true;
      final initTx = (viewportSize - childW) / 2.0;
      final initTy = (viewportSize - childH) / 2.0;
      _transformCtrl.value = Matrix4.translationValues(initTx, initTy, 0.0);
    }
  }

  void _setZoomCentered(double targetScale) {
    final clamped = targetScale.clamp(_minScale, _maxScale);
    final storage = _transformCtrl.value.storage;
    final curScale = storage[0].abs() > 1e-6 ? storage[0] : 1.0;
    final curTx = storage[12];
    final curTy = storage[13];

    final half = _viewportSize / 2.0;
    final childCenterX = (half - curTx) / curScale;
    final childCenterY = (half - curTy) / curScale;

    final newTx = half - clamped * childCenterX;
    final newTy = half - clamped * childCenterY;

    _transformCtrl.value = Matrix4.translationValues(newTx, newTy, 0.0)
      ..scale(clamped);
  }

  void _resetTransform() {
    final initTx = (_viewportSize - _childW) / 2.0;
    final initTy = (_viewportSize - _childH) / 2.0;
    _transformCtrl.value = Matrix4.translationValues(initTx, initTy, 0.0);
    setState(() => _currentScale = 1.0);
  }

  Future<void> _confirmCrop() async {
    final baked = _bakedImage;
    if (baked == null || _isExporting) return;

    setState(() => _isExporting = true);

    try {
      final storage = _transformCtrl.value.storage;
      final userScale = storage[0].abs() > 1e-6 ? storage[0] : 1.0;
      final tx = storage[12];
      final ty = storage[13];

      final cropLeft = ((-tx / userScale) / _baseScale).round();
      final cropTop = ((-ty / userScale) / _baseScale).round();
      final cropSide =
          max(16, ((_viewportSize / userScale) / _baseScale).round());

      img.Image squareImg;
      if (cropLeft >= 0 &&
          cropTop >= 0 &&
          cropLeft + cropSide <= baked.width &&
          cropTop + cropSide <= baked.height) {
        squareImg = img.copyCrop(
          baked,
          x: cropLeft,
          y: cropTop,
          width: cropSide,
          height: cropSide,
        );
      } else {
        // 若縮小超出原圖邊界，以中性灰 (128, 128, 128) 補齊保持 1:1 比例
        squareImg = img.Image(width: cropSide, height: cropSide);
        img.fill(squareImg, color: img.ColorRgb8(128, 128, 128));

        final srcX0 = max(0, cropLeft);
        final srcY0 = max(0, cropTop);
        final srcX1 = min(baked.width, cropLeft + cropSide);
        final srcY1 = min(baked.height, cropTop + cropSide);

        if (srcX1 > srcX0 && srcY1 > srcY0) {
          final overlap = img.copyCrop(
            baked,
            x: srcX0,
            y: srcY0,
            width: srcX1 - srcX0,
            height: srcY1 - srcY0,
          );
          img.compositeImage(
            squareImg,
            overlap,
            dstX: srcX0 - cropLeft,
            dstY: srcY0 - cropTop,
          );
        }
      }

      final finalImg = cropSide > 1024
          ? img.copyResize(
              squareImg,
              width: 1024,
              height: 1024,
              interpolation: img.Interpolation.average,
            )
          : squareImg;

      final outFile = File(
        '${Directory.systemTemp.path}/doll_manual_crop_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      await outFile.writeAsBytes(
        img.encodeJpg(finalImg, quality: 92),
        flush: true,
      );

      if (mounted) {
        Navigator.of(context).pop(outFile.path);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isExporting = false;
          _errorMsg = '裁切失敗：$e';
        });
      }
    }
  }

  @override
  void dispose() {
    _transformCtrl.removeListener(_onTransformChanged);
    _transformCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.of(context).size.width;
    final viewportSize = (screenW - 88).clamp(220.0, 320.0);
    if (_bakedImage != null) {
      _configureViewport(viewportSize);
    }

    return Dialog(
      backgroundColor: const Color(0xFF151922),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '調整正方形裁切範圍',
                    style: TextStyle(
                      fontSize: 17.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                if (_bakedImage != null)
                  TextButton.icon(
                    onPressed: _isExporting ? null : _resetTransform,
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('重設'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '雙指縮放、單指拖曳，將主體置於框內中央',
                style: TextStyle(fontSize: 12.5, color: Colors.white60),
              ),
            ),
            const SizedBox(height: 14),
            if (_isLoading)
              SizedBox(
                width: viewportSize,
                height: viewportSize,
                child: const Center(child: CircularProgressIndicator()),
              )
            else if (_errorMsg != null)
              SizedBox(
                width: viewportSize,
                height: 160,
                child: Center(
                  child: Text(
                    _errorMsg!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ),
              )
            else ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  width: viewportSize,
                  height: viewportSize,
                  color: const Color(0xFF0E1117),
                  child: Stack(
                    children: [
                      InteractiveViewer(
                        transformationController: _transformCtrl,
                        constrained: false,
                        minScale: _minScale,
                        maxScale: _maxScale,
                        boundaryMargin: EdgeInsets.all(viewportSize * 0.65),
                        child: SizedBox(
                          width: _childW,
                          height: _childH,
                          child: Image.memory(
                            _previewBytes!,
                            width: _childW,
                            height: _childH,
                            fit: BoxFit.fill,
                          ),
                        ),
                      ),
                      // 九宮格對齊輔助線與外框
                      IgnorePointer(
                        child: CustomPaint(
                          size: Size(viewportSize, viewportSize),
                          painter: _SquareGridPainter(
                            borderColor: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(
                    Icons.zoom_out_rounded,
                    size: 18,
                    color: Colors.white60,
                  ),
                  Expanded(
                    child: Slider(
                      value: _currentScale.clamp(_minScale, _maxScale),
                      min: _minScale,
                      max: _maxScale,
                      onChanged: _isExporting ? null : _setZoomCentered,
                    ),
                  ),
                  const Icon(
                    Icons.zoom_in_rounded,
                    size: 18,
                    color: Colors.white60,
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 38,
                    child: Text(
                      '${_currentScale.toStringAsFixed(1)}x',
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isExporting
                        ? null
                        : () => Navigator.of(context).pop(null),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: (_isLoading || _errorMsg != null || _isExporting)
                        ? null
                        : _confirmCrop,
                    icon: _isExporting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.crop_rounded, size: 18),
                    label: Text(
                      _isExporting ? '裁切中...' : '確認裁切',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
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
    );
  }
}

class _SquareGridPainter extends CustomPainter {
  final Color borderColor;

  _SquareGridPainter({required this.borderColor});

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.24)
      ..strokeWidth = 1.0;

    final thirdW = size.width / 3.0;
    final thirdH = size.height / 3.0;

    for (int i = 1; i <= 2; i++) {
      canvas.drawLine(
        Offset(thirdW * i, 0),
        Offset(thirdW * i, size.height),
        gridPaint,
      );
      canvas.drawLine(
        Offset(0, thirdH * i),
        Offset(size.width, thirdH * i),
        gridPaint,
      );
    }

    final borderPaint = Paint()
      ..color = borderColor.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        const Radius.circular(18),
      ),
      borderPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _SquareGridPainter oldDelegate) =>
      oldDelegate.borderColor != borderColor;
}