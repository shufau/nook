import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

/// 基於 MobileNetV2 的本地影像嵌入向量擷取器
/// 結合「雙尺度前景聚焦（全框 + 中央特寫）」與「邊緣中性灰背景抑制」，
/// 輸出 1280 維 L2 正規化特徵向量，降低不同背景造成的辨識落差。
class FeatureExtractorService {
  static const String modelAssetPath =
      'assets/models/mobilenet_v2_embedding.tflite';
  static const int inputSize = 224;
  static const int vectorDimension = 1280;

  /// 掃描辨識畫面中央正方形準心框佔短邊的比例（約 185 / 265）
  static const double scanAimBoxFraction = 0.70;

  static Interpreter? _interpreter;
  static Future<void>? _initFuture;

  /// 初始化 TFLite 解譯器（單例快取，避免重複載入模型）
  static Future<void> ensureInitialized() async {
    if (_interpreter != null) return;
    _initFuture ??= _loadInterpreter();
    await _initFuture;
  }

  static Future<void> _loadInterpreter() async {
    final options = InterpreterOptions()..threads = 4;
    _interpreter = await Interpreter.fromAsset(modelAssetPath, options: options);
  }

  /// 依指定比例（預設 0.70）裁切畫面中央正方形並存回檔案
  static Future<String> cropCenterSquareToFile(
    String sourcePath, {
    double squareFraction = scanAimBoxFraction,
  }) async {
    final file = File(sourcePath);
    if (!await file.exists()) return sourcePath;

    final bytes = await file.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return sourcePath;

    final oriented = img.bakeOrientation(decoded);

    final minSide = min(oriented.width, oriented.height);
    final clampedFrac = squareFraction.clamp(0.2, 1.0);
    final cropSide = max(16, (minSide * clampedFrac).round());
    final offsetX = ((oriented.width - cropSide) / 2).round();
    final offsetY = ((oriented.height - cropSide) / 2).round();

    final cropped = img.copyCrop(
      oriented,
      x: offsetX,
      y: offsetY,
      width: cropSide,
      height: cropSide,
    );

    return _encodeAndWriteSquare(file, cropped);
  }

  /// 依取景容器實際寬高與中央方框邊長，對應 BoxFit.cover 可見範圍精準裁切正方形
  static Future<String> cropVisibleBoxToFile(
    String sourcePath, {
    required double viewWidth,
    required double viewHeight,
    required double boxSize,
  }) async {
    final file = File(sourcePath);
    if (!await file.exists() ||
        viewWidth <= 0 ||
        viewHeight <= 0 ||
        boxSize <= 0) {
      return sourcePath;
    }

    final bytes = await file.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return sourcePath;

    final oriented = img.bakeOrientation(decoded);
    final imgW = oriented.width.toDouble();
    final imgH = oriented.height.toDouble();

    final scale = max(viewWidth / imgW, viewHeight / imgH);
    final displayedW = imgW * scale;
    final displayedH = imgH * scale;

    final overflowX = max(0.0, (displayedW - viewWidth) / 2.0);
    final overflowY = max(0.0, (displayedH - viewHeight) / 2.0);

    final boxLeftInDisplayed = overflowX + (viewWidth - boxSize) / 2.0;
    final boxTopInDisplayed = overflowY + (viewHeight - boxSize) / 2.0;

    final cropX = (boxLeftInDisplayed / scale)
        .round()
        .clamp(0, oriented.width - 1)
        .toInt();
    final cropY = (boxTopInDisplayed / scale)
        .round()
        .clamp(0, oriented.height - 1)
        .toInt();
    final maxSide =
        max(16, min(oriented.width - cropX, oriented.height - cropY));
    final cropSide = (boxSize / scale).round().clamp(16, maxSide).toInt();

    final cropped = img.copyCrop(
      oriented,
      x: cropX,
      y: cropY,
      width: cropSide,
      height: cropSide,
    );

    return _encodeAndWriteSquare(file, cropped);
  }

  /// 依 InteractiveViewer 的縮放平移矩陣（column-major 16 元素），
  /// 精準裁切出畫面中央橙色方框內的 1:1 正方形（超出照片邊界處自動補中性灰）
  static img.Image? _cropSquareFromTransform(
    img.Image oriented, {
    required double viewWidth,
    required double viewHeight,
    required double boxSize,
    required Float64List transformStorage,
  }) {
    if (viewWidth <= 0 || viewHeight <= 0 || boxSize <= 0) return null;

    final imgW = oriented.width.toDouble();
    final imgH = oriented.height.toDouble();

    // BoxFit.contain 在 (viewWidth x viewHeight) 內的基準縮放與置中偏移
    final baseScale = min(viewWidth / imgW, viewHeight / imgH);
    final baseOffsetX = (viewWidth - imgW * baseScale) / 2.0;
    final baseOffsetY = (viewHeight - imgH * baseScale) / 2.0;

    final userScale =
        transformStorage[0].abs() > 1e-6 ? transformStorage[0] : 1.0;
    final tx = transformStorage[12];
    final ty = transformStorage[13];

    final boxLeft = (viewWidth - boxSize) / 2.0;
    final boxTop = (viewHeight - boxSize) / 2.0;

    // 視窗準心框座標 -> InteractiveViewer 子元件座標
    final childLeft = (boxLeft - tx) / userScale;
    final childTop = (boxTop - ty) / userScale;
    final childSide = boxSize / userScale;

    // 子元件座標 -> 原始圖片像素座標
    final cropLeft = ((childLeft - baseOffsetX) / baseScale).round();
    final cropTop = ((childTop - baseOffsetY) / baseScale).round();
    final cropSide = max(16, (childSide / baseScale).round());

    if (cropLeft >= 0 &&
        cropTop >= 0 &&
        cropLeft + cropSide <= oriented.width &&
        cropTop + cropSide <= oriented.height) {
      return img.copyCrop(
        oriented,
        x: cropLeft,
        y: cropTop,
        width: cropSide,
        height: cropSide,
      );
    }

    // 若使用者將照片角落拖進準心框導致超出圖片邊界，以中性灰 (128) 補齊保持 1:1 比例
    final canvas = img.Image(width: cropSide, height: cropSide);
    img.fill(canvas, color: img.ColorRgb8(128, 128, 128));

    final srcX0 = max(0, cropLeft);
    final srcY0 = max(0, cropTop);
    final srcX1 = min(oriented.width, cropLeft + cropSide);
    final srcY1 = min(oriented.height, cropTop + cropSide);

    if (srcX1 > srcX0 && srcY1 > srcY0) {
      final overlap = img.copyCrop(
        oriented,
        x: srcX0,
        y: srcY0,
        width: srcX1 - srcX0,
        height: srcY1 - srcY0,
      );
      img.compositeImage(
        canvas,
        overlap,
        dstX: srcX0 - cropLeft,
        dstY: srcY0 - cropTop,
      );
    }

    return canvas;
  }

  /// 從「縮放／平移後的預覽畫面」擷取準心框內的特徵向量
  static Future<List<double>> extractFromTransformedFile(
    String imagePath, {
    required double viewWidth,
    required double viewHeight,
    required double boxSize,
    required Float64List transformStorage,
  }) async {
    await ensureInitialized();
    if (_interpreter == null) {
      return List<double>.filled(vectorDimension, 0.0);
    }

    final file = File(imagePath);
    if (!await file.exists()) {
      return List<double>.filled(vectorDimension, 0.0);
    }

    final bytes = await file.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return List<double>.filled(vectorDimension, 0.0);
    }

    final oriented = img.bakeOrientation(decoded);
    final cropped = _cropSquareFromTransform(
      oriented,
      viewWidth: viewWidth,
      viewHeight: viewHeight,
      boxSize: boxSize,
      transformStorage: transformStorage,
    );
    if (cropped == null) {
      return extractFromFile(imagePath);
    }

    return _extractForegroundFocusedVector(
      cropped,
      includeHorizontalFlip: false,
    );
  }

  /// 將「縮放／平移後的準心框區域」存成暫存 1:1 圖片檔（供「新增至收藏」使用，不覆蓋相簿原圖）
  static Future<String> cropTransformedBoxToTempFile(
    String sourcePath, {
    required double viewWidth,
    required double viewHeight,
    required double boxSize,
    required Float64List transformStorage,
  }) async {
    final file = File(sourcePath);
    if (!await file.exists()) return sourcePath;

    final bytes = await file.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return sourcePath;

    final oriented = img.bakeOrientation(decoded);
    final cropped = _cropSquareFromTransform(
      oriented,
      viewWidth: viewWidth,
      viewHeight: viewHeight,
      boxSize: boxSize,
      transformStorage: transformStorage,
    );
    if (cropped == null) return sourcePath;

    final tempFile = File(
      '${Directory.systemTemp.path}/doll_zoom_crop_${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    return _encodeAndWriteSquare(tempFile, cropped);
  }

  /// 直接將整張照片置中裁成 1:1 正方形；若本身已是 1:1 則不裁切（用於表單「相機拍攝」）
  static Future<String> cropToSquareIfNeeded(String sourcePath) async {
    final file = File(sourcePath);
    if (!await file.exists()) return sourcePath;

    final bytes = await file.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return sourcePath;

    final oriented = img.bakeOrientation(decoded);

    if (oriented.width == oriented.height) {
      return _encodeAndWriteSquare(file, oriented);
    }

    final side = min(oriented.width, oriented.height);
    final offsetX = ((oriented.width - side) / 2).round();
    final offsetY = ((oriented.height - side) / 2).round();

    final squared = img.copyCrop(
      oriented,
      x: offsetX,
      y: offsetY,
      width: side,
      height: side,
    );

    return _encodeAndWriteSquare(file, squared);
  }

  static Future<String> _encodeAndWriteSquare(
    File targetFile,
    img.Image squareImg,
  ) async {
    final side = max(squareImg.width, squareImg.height);
    final finalImg = side > 1024
        ? img.copyResize(
            squareImg,
            width: 1024,
            height: 1024,
            interpolation: img.Interpolation.average,
          )
        : squareImg;

    final outBytes = img.encodeJpg(finalImg, quality: 90);
    await targetFile.writeAsBytes(outBytes, flush: true);
    return targetFile.path;
  }

  /// 從圖片檔案擷取 MobileNetV2 嵌入向量
  static Future<List<double>> extractFromFile(
    String imagePath, {
    double squareFraction = scanAimBoxFraction,
    bool buildPrototype = false,
  }) async {
    await ensureInitialized();
    if (_interpreter == null) {
      return List<double>.filled(vectorDimension, 0.0);
    }

    final file = File(imagePath);
    if (!await file.exists()) {
      return List<double>.filled(vectorDimension, 0.0);
    }

    final bytes = await file.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return List<double>.filled(vectorDimension, 0.0);
    }

    final oriented = img.bakeOrientation(decoded);

    final minSide = min(oriented.width, oriented.height);
    final clampedFrac = squareFraction.clamp(0.2, 1.0);
    final cropSide = max(16, (minSide * clampedFrac).round());
    final offsetX = ((oriented.width - cropSide) / 2).round();
    final offsetY = ((oriented.height - cropSide) / 2).round();

    final cropped = img.copyCrop(
      oriented,
      x: offsetX,
      y: offsetY,
      width: cropSide,
      height: cropSide,
    );

    return _extractForegroundFocusedVector(
      cropped,
      includeHorizontalFlip: buildPrototype,
    );
  }

  /// 從即時相機畫面擷取 MobileNetV2 嵌入向量
  static Future<List<double>> extractFromCameraImage(
    CameraImage cameraImage, {
    int sensorOrientation = 90,
    double squareFraction = scanAimBoxFraction,
  }) async {
    await ensureInitialized();
    if (_interpreter == null) {
      return List<double>.filled(vectorDimension, 0.0);
    }

    final rawW = cameraImage.width;
    final rawH = cameraImage.height;
    if (rawW <= 0 || rawH <= 0 || cameraImage.planes.isEmpty) {
      return List<double>.filled(vectorDimension, 0.0);
    }

    final isRotated90or270 =
        sensorOrientation == 90 || sensorOrientation == 270;
    final uprightW = isRotated90or270 ? rawH : rawW;
    final uprightH = isRotated90or270 ? rawW : rawH;

    final minSide = min(uprightW, uprightH);
    final clampedFrac = squareFraction.clamp(0.2, 1.0);
    final cropSide = max(16, (minSide * clampedFrac).round());
    final offsetX = ((uprightW - cropSide) / 2).round();
    final offsetY = ((uprightH - cropSide) / 2).round();

    const workSize = 256;
    final buffer = img.Image(width: workSize, height: workSize);

    final planeCount = cameraImage.planes.length;
    final yPlane = cameraImage.planes[0];
    final yBytes = yPlane.bytes;
    final yRowStride = yPlane.bytesPerRow;

    final uBytes = planeCount >= 2 ? cameraImage.planes[1].bytes : yBytes;
    final uRowStride = planeCount >= 2 ? cameraImage.planes[1].bytesPerRow : 1;
    final uvPixelStride =
        planeCount >= 2 ? (cameraImage.planes[1].bytesPerPixel ?? 1) : 1;

    final vBytes = planeCount >= 3 ? cameraImage.planes[2].bytes : uBytes;
    final vRowStride =
        planeCount >= 3 ? cameraImage.planes[2].bytesPerRow : uRowStride;
    final vPixelStride = planeCount >= 3
        ? (cameraImage.planes[2].bytesPerPixel ?? uvPixelStride)
        : uvPixelStride;

    for (int dstY = 0; dstY < workSize; dstY++) {
      final uy = (offsetY + ((dstY + 0.5) * cropSide / workSize).floor())
          .clamp(0, uprightH - 1);

      for (int dstX = 0; dstX < workSize; dstX++) {
        final ux = (offsetX + ((dstX + 0.5) * cropSide / workSize).floor())
            .clamp(0, uprightW - 1);

        int sx;
        int sy;
        switch (sensorOrientation) {
          case 90:
            sx = uy;
            sy = rawH - 1 - ux;
          case 270:
            sx = rawW - 1 - uy;
            sy = ux;
          case 180:
            sx = rawW - 1 - ux;
            sy = rawH - 1 - uy;
          default:
            sx = ux;
            sy = uy;
        }

        sx = sx.clamp(0, rawW - 1);
        sy = sy.clamp(0, rawH - 1);

        if (planeCount >= 2) {
          final uvX = sx >> 1;
          final uvY = sy >> 1;

          final yIdx = sy * yRowStride + sx;
          final uIdx = uvY * uRowStride + uvX * uvPixelStride;
          final vIdx = planeCount >= 3
              ? (uvY * vRowStride + uvX * vPixelStride)
              : (uIdx + 1);

          if (yIdx < yBytes.length &&
              uIdx < uBytes.length &&
              vIdx < vBytes.length) {
            final yVal = yBytes[yIdx] & 0xFF;
            final uVal = (uBytes[uIdx] & 0xFF) - 128;
            final vVal = (vBytes[vIdx] & 0xFF) - 128;

            final r = (yVal + 1.370705 * vVal).round().clamp(0, 255);
            final g = (yVal - 0.337633 * uVal - 0.698001 * vVal)
                .round()
                .clamp(0, 255);
            final b = (yVal + 1.732446 * uVal).round().clamp(0, 255);

            buffer.setPixelRgb(dstX, dstY, r, g, b);
          }
        } else {
          final idx = sy * yRowStride + sx * 4;
          if (idx + 2 < yBytes.length) {
            final b = yBytes[idx];
            final g = yBytes[idx + 1];
            final r = yBytes[idx + 2];
            buffer.setPixelRgb(dstX, dstY, r, g, b);
          }
        }
      }
    }

    return _extractForegroundFocusedVector(buffer, includeHorizontalFlip: false);
  }

  static List<double> _extractForegroundFocusedVector(
    img.Image squareImg, {
    required bool includeHorizontalFlip,
  }) {
    final baseVec = _inferSingleView(squareImg);
    if (_isZeroVector(baseVec)) return baseVec;

    if (!includeHorizontalFlip) {
      return baseVec;
    }

    final flipped = img.flipHorizontal(img.Image.from(squareImg));
    final flipVec = _inferSingleView(flipped);
    if (_isZeroVector(flipVec)) return baseVec;

    final merged = List<double>.generate(
      baseVec.length,
      (i) => 0.5 * baseVec[i] + 0.5 * flipVec[i],
    );
    return _l2Normalize(merged);
  }

  static List<double> _inferSingleView(img.Image squareImg) {
    final full224 = img.copyResize(
      squareImg,
      width: inputSize,
      height: inputSize,
      interpolation: img.Interpolation.average,
    );

    final vecFull = _runInferenceOn224x224(full224, edgeSuppression: 0.85);
    if (_isZeroVector(vecFull)) return vecFull;

    final side = squareImg.width;
    final innerSide = max(16, (side * 0.68).round());
    final offset = ((side - innerSide) / 2).round();
    final innerCrop = img.copyCrop(
      squareImg,
      x: offset,
      y: offset,
      width: innerSide,
      height: innerSide,
    );
    final inner224 = img.copyResize(
      innerCrop,
      width: inputSize,
      height: inputSize,
      interpolation: img.Interpolation.average,
    );

    final vecCenter = _runInferenceOn224x224(inner224, edgeSuppression: 0.45);
    if (_isZeroVector(vecCenter)) return vecFull;

    final fused = List<double>.generate(
      vecFull.length,
      (i) => 0.35 * vecFull[i] + 0.65 * vecCenter[i],
    );
    return _l2Normalize(fused);
  }

  static List<double> _runInferenceOn224x224(
    img.Image image224, {
    required double edgeSuppression,
  }) {
    final interpreter = _interpreter;
    if (interpreter == null) {
      return List<double>.filled(vectorDimension, 0.0);
    }

    double sumLuma = 0.0;
    double sumLumaSq = 0.0;
    const pixelCount = inputSize * inputSize;
    const half = (inputSize - 1) / 2.0;

    final input = List.generate(
      1,
      (_) => List.generate(
        inputSize,
        (y) {
          final ny = (y - half) / half;
          return List.generate(inputSize, (x) {
            final nx = (x - half) / half;
            final p = image224.getPixel(x, y);
            final rawR = p.r.toDouble();
            final rawG = p.g.toDouble();
            final rawB = p.b.toDouble();

            final luma = 0.299 * rawR + 0.587 * rawG + 0.114 * rawB;
            sumLuma += luma;
            sumLumaSq += luma * luma;

            final radial = sqrt(nx * nx + ny * ny);
            final fade =
                ((radial - 0.60) / 0.75).clamp(0.0, 1.0) * edgeSuppression;
            final keep = 1.0 - fade;
            final neutral = 128.0 * fade;

            return [
              rawR * keep + neutral,
              rawG * keep + neutral,
              rawB * keep + neutral,
            ];
          });
        },
      ),
    );

    final meanLuma = sumLuma / pixelCount;
    final stdLuma = sqrt(max(0.0, (sumLumaSq / pixelCount) - meanLuma * meanLuma));
    if (meanLuma < 12.0 || stdLuma < 6.0) {
      return List<double>.filled(vectorDimension, 0.0);
    }

    final outputTensor = interpreter.getOutputTensor(0);
    final outDim = outputTensor.shape.last;
    final output = List.generate(1, (_) => List<double>.filled(outDim, 0.0));

    interpreter.run(input, output);

    return _l2Normalize(output[0]);
  }

  static bool _isZeroVector(List<double> vec) {
    for (final v in vec) {
      if (v.abs() > 1e-12) return false;
    }
    return true;
  }

  static List<double> _l2Normalize(List<double> vec) {
    double sumSq = 0.0;
    for (final v in vec) {
      sumSq += v * v;
    }
    final norm = sqrt(sumSq);
    if (norm <= 1e-12) return vec;
    return vec.map((v) => v / norm).toList();
  }
}