import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'nook_database.dart';
import 'vector_cache.dart';

class BackupService {
  static Future<String?> exportBackupZip() async {
    final storageDir = await NookDatabase.instance.getStorageDir();
    final dbFile = File(p.join(storageDir.path, 'nook.db'));
    if (!await dbFile.exists()) {
      throw Exception('目前尚無資料庫可匯出');
    }

    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    final zipName = 'nook_backup_$stamp.zip';

    final tempDir = await getTemporaryDirectory();
    final tempZipPath = p.join(tempDir.path, zipName);
    final tempZipFile = File(tempZipPath);
    if (await tempZipFile.exists()) {
      await tempZipFile.delete();
    }

    final encoder = ZipFileEncoder();
    encoder.create(tempZipPath);
    await encoder.addFile(dbFile, 'nook.db');

    final imagesDir = await NookDatabase.instance.getImagesDir();
    if (await imagesDir.exists()) {
      await for (final entity in imagesDir.list()) {
        if (entity is File) {
          await encoder.addFile(entity, 'images/${p.basename(entity.path)}');
        }
      }
    }
    encoder.close();

    final zipBytes = await tempZipFile.readAsBytes();
    final saveUri = await FilePicker.saveFile(
      dialogTitle: '選擇備份 ZIP 儲存位置',
      fileName: zipName,
      type: FileType.custom,
      allowedExtensions: ['zip'],
      bytes: zipBytes,
    );

    if (saveUri == null) return null;

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final destPath = saveUri.toFilePath();
      await tempZipFile.copy(destPath);
      return destPath;
    }

    return saveUri.toString();
  }

  static Future<int?> importBackupZip() async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: '選擇要還原的備份 ZIP 檔',
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (picked.isEmpty) {
      return null;
    }

    final filePath = picked.first.path;
    if (filePath == null) {
      throw Exception('無法取得選擇的備份檔案路徑');
    }

    final bytes = await File(filePath).readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    final hasDb = archive.files.any((f) => f.isFile && f.name == 'nook.db');
    if (!hasDb) {
      throw Exception('選擇的 ZIP 檔內找不到 nook.db，請確認是否為正確的備份檔');
    }

    await NookDatabase.instance.closeConnection();

    final storageDir = await NookDatabase.instance.getStorageDir();
    final imagesDir = await NookDatabase.instance.getImagesDir();

    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final data = entry.content as List<int>;

      if (entry.name == 'nook.db') {
        final destDb = File(p.join(storageDir.path, 'nook.db'));
        await destDb.writeAsBytes(data, flush: true);
      } else if (entry.name.startsWith('images/')) {
        final fileName = p.basename(entry.name);
        if (fileName.isNotEmpty) {
          final destImg = File(p.join(imagesDir.path, fileName));
          await destImg.writeAsBytes(data, flush: true);
        }
      }
    }

    final db = await NookDatabase.instance.database;
    final rows = await db.query('items');
    for (final row in rows) {
      final oldPath = row['image_path'] as String? ?? '';
      if (oldPath.isNotEmpty) {
        final fixedPath = p.join(imagesDir.path, p.basename(oldPath));
        if (fixedPath != oldPath) {
          await db.update(
            'items',
            {'image_path': fixedPath},
            where: 'id = ?',
            whereArgs: [row['id']],
          );
        }
      }
    }

    final restoredItems = await NookDatabase.instance.getAllItems();
    NookVectorCache.instance.rebuildCache(restoredItems);
    return restoredItems.length;
  }
}