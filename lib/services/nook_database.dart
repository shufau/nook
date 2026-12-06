import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import '../models/collection_item.dart';
import 'vector_cache.dart';

class _TagOrderIndex {
  final Map<String, int> positions;
  const _TagOrderIndex(this.positions);

  int rankOf(String tag) => positions[tag] ?? 999999;
}

class NookDatabase {
  NookDatabase._();
  static final NookDatabase instance = NookDatabase._();

  static const int trashRetentionDays = 30;

  static const List<String> defaultSeedTags = [
    '娃娃',
    '立牌',
    '扭蛋',
    '其他',
  ];

  Database? _db;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    _db = await _initDatabase();
    return _db!;
  }

  Future<Directory> getStorageDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final baseDir = Directory(p.join(docs.path, 'nook_data'));
    if (!await baseDir.exists()) {
      await baseDir.create(recursive: true);
    }
    return baseDir;
  }

  Future<Directory> getImagesDir() async {
    final baseDir = await getStorageDir();
    final imgDir = Directory(p.join(baseDir.path, 'images'));
    if (!await imgDir.exists()) {
      await imgDir.create(recursive: true);
    }
    return imgDir;
  }

  Future<Database> _initDatabase() async {
    final baseDir = await getStorageDir();
    final dbPath = p.join(baseDir.path, 'nook.db');

    return openDatabase(
      dbPath,
      version: 2,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE items (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            series TEXT NOT NULL,
            tags_json TEXT NOT NULL DEFAULT '[]',
            purchase_date TEXT NOT NULL,
            price REAL,
            currency TEXT NOT NULL DEFAULT 'TWD',
            note TEXT NOT NULL,
            image_path TEXT NOT NULL,
            embedding_json TEXT NOT NULL,
            created_at TEXT NOT NULL,
            deleted_at TEXT
          )
        ''');

        await _createTagsTable(db);
        final now = DateTime.now().toIso8601String();
        for (int i = 0; i < defaultSeedTags.length; i++) {
          await db.insert(
            'tags',
            {
              'name': defaultSeedTags[i],
              'sort_order': i,
              'created_at': now,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _ensureDeletedAtColumn(db);
        }
      },
      onOpen: (db) async {
        await _ensureDeletedAtColumn(db);
      },
    );
  }

  Future<void> _ensureDeletedAtColumn(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(items)');
    final hasDeletedAt = cols.any((c) => c['name'] == 'deleted_at');
    if (!hasDeletedAt) {
      await db.execute('ALTER TABLE items ADD COLUMN deleted_at TEXT');
    }
  }

  Future<void> _createTagsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tags (
        name TEXT PRIMARY KEY,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )
    ''');
  }

  Future<_TagOrderIndex> _getTagOrderIndex(DatabaseExecutor db) async {
    await _createTagsTable(db);
    final rows = await db.query(
      'tags',
      columns: ['name'],
      orderBy: 'sort_order ASC, rowid ASC',
    );
    final positions = <String, int>{};
    for (int i = 0; i < rows.length; i++) {
      positions[rows[i]['name'] as String] = i;
    }
    return _TagOrderIndex(positions);
  }

  Future<int> _nextTagSortOrder(DatabaseExecutor db) async {
    final res = await db.rawQuery(
      'SELECT COALESCE(MAX(sort_order), -1) + 1 AS next_order FROM tags',
    );
    return (res.first['next_order'] as int?) ?? 0;
  }

  List<String> _sortTagsByGlobalOrder(
    Iterable<String> tags,
    _TagOrderIndex orderIndex,
  ) {
    final unique = <String>[];
    for (final raw in tags) {
      final clean = raw.trim();
      if (clean.isNotEmpty && !unique.contains(clean)) {
        unique.add(clean);
      }
    }
    unique.sort((a, b) => orderIndex.rankOf(a).compareTo(orderIndex.rankOf(b)));
    return unique;
  }

  List<String> _extractTagsFromRow(Map<String, Object?> row) {
    final rawTagsJson = row['tags_json'] as String?;
    if (rawTagsJson != null && rawTagsJson.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawTagsJson) as List<dynamic>;
        return decoded
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList();
      } catch (_) {}
    }
    final legacySeries = (row['series'] as String? ?? '').trim();
    if (legacySeries.isNotEmpty) {
      return legacySeries
          .split('、')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList();
    }
    return [];
  }

  Future<void> closeConnection() async {
    if (_db != null && _db!.isOpen) {
      await _db!.close();
    }
    _db = null;
  }

  Future<String> savePermanentImage(String sourcePath) async {
    final imgDir = await getImagesDir();

    if (p.isWithin(imgDir.path, sourcePath) && await File(sourcePath).exists()) {
      return sourcePath;
    }

    final ext = p.extension(sourcePath).isEmpty ? '.jpg' : p.extension(sourcePath);
    final fileName = 'nook_${DateTime.now().millisecondsSinceEpoch}$ext';
    final destPath = p.join(imgDir.path, fileName);

    final copied = await File(sourcePath).copy(destPath);
    return copied.path;
  }

  /// 取得所有「未移入垃圾桶」的正常收藏項目
  Future<List<CollectionItem>> getAllItems() async {
    final db = await database;
    final orderIndex = await _getTagOrderIndex(db);
    final rows = await db.query(
      'items',
      where: 'deleted_at IS NULL OR deleted_at = ?',
      whereArgs: [''],
      orderBy: 'id DESC',
    );
    return rows.map((row) {
      final item = CollectionItem.fromMap(row);
      final sortedTags = _sortTagsByGlobalOrder(item.tags, orderIndex);
      return item.copyWith(tags: sortedTags);
    }).toList();
  }

  /// 取得垃圾桶內所有項目（依刪除時間由新到舊排序）
  Future<List<CollectionItem>> getTrashItems() async {
    final db = await database;
    final orderIndex = await _getTagOrderIndex(db);
    final rows = await db.query(
      'items',
      where: 'deleted_at IS NOT NULL AND deleted_at != ?',
      whereArgs: [''],
      orderBy: 'deleted_at DESC, id DESC',
    );
    return rows.map((row) {
      final item = CollectionItem.fromMap(row);
      final sortedTags = _sortTagsByGlobalOrder(item.tags, orderIndex);
      return item.copyWith(tags: sortedTags);
    }).toList();
  }

  /// 取得目前垃圾桶內的項目數量
  Future<int> getTrashCount() async {
    final db = await database;
    final res = await db.rawQuery(
      "SELECT COUNT(*) AS cnt FROM items WHERE deleted_at IS NOT NULL AND deleted_at != ''",
    );
    return (res.first['cnt'] as int?) ?? 0;
  }

  Future<CollectionItem> insertItem(CollectionItem item) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();
    int nextOrder = await _nextTagSortOrder(db);

    for (final t in item.tags) {
      final clean = t.trim();
      if (clean.isNotEmpty) {
        final inserted = await db.insert(
          'tags',
          {'name': clean, 'sort_order': nextOrder, 'created_at': now},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (inserted != 0) nextOrder++;
      }
    }

    final orderIndex = await _getTagOrderIndex(db);
    final sortedTags = _sortTagsByGlobalOrder(item.tags, orderIndex);
    final sortedItem = item.copyWith(tags: sortedTags, clearDeletedAt: true);

    final id = await db.insert('items', sortedItem.toMap());
    final saved = sortedItem.copyWith(id: id);
    NookVectorCache.instance.upsertItem(saved);
    return saved;
  }

  Future<void> updateItem(CollectionItem item) async {
    if (item.id == null) return;
    final db = await database;
    final now = DateTime.now().toIso8601String();
    int nextOrder = await _nextTagSortOrder(db);

    for (final t in item.tags) {
      final clean = t.trim();
      if (clean.isNotEmpty) {
        final inserted = await db.insert(
          'tags',
          {'name': clean, 'sort_order': nextOrder, 'created_at': now},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (inserted != 0) nextOrder++;
      }
    }

    final orderIndex = await _getTagOrderIndex(db);
    final sortedTags = _sortTagsByGlobalOrder(item.tags, orderIndex);
    final sortedItem = item.copyWith(tags: sortedTags);

    await db.update(
      'items',
      sortedItem.toMap(),
      where: 'id = ?',
      whereArgs: [sortedItem.id],
    );

    if (sortedItem.isDeleted) {
      NookVectorCache.instance.removeItem(sortedItem.id!);
    } else {
      NookVectorCache.instance.upsertItem(sortedItem);
    }
  }

  /// 軟刪除：將收藏移至垃圾桶（保留圖片，30 天內可還原）
  Future<void> moveToTrash(CollectionItem item) async {
    if (item.id == null) return;
    final db = await database;
    final now = DateTime.now().toIso8601String();
    await db.update(
      'items',
      {'deleted_at': now},
      where: 'id = ?',
      whereArgs: [item.id],
    );
    NookVectorCache.instance.removeItem(item.id!);
  }

  /// 從垃圾桶還原回收藏庫與向量快取
  Future<void> restoreFromTrash(CollectionItem item) async {
    if (item.id == null) return;
    final db = await database;
    await db.update(
      'items',
      {'deleted_at': null},
      where: 'id = ?',
      whereArgs: [item.id],
    );

    final rows = await db.query(
      'items',
      where: 'id = ?',
      whereArgs: [item.id],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      final orderIndex = await _getTagOrderIndex(db);
      final restored = CollectionItem.fromMap(rows.first);
      final sortedTags = _sortTagsByGlobalOrder(restored.tags, orderIndex);
      NookVectorCache.instance.upsertItem(
        restored.copyWith(tags: sortedTags, clearDeletedAt: true),
      );
    }
  }

  /// 立即永久刪除（自資料庫與本機圖片檔案徹底移除）
  Future<void> permanentlyDeleteItem(CollectionItem item) async {
    if (item.id == null) return;
    final db = await database;
    await db.delete('items', where: 'id = ?', whereArgs: [item.id]);
    NookVectorCache.instance.removeItem(item.id!);

    if (item.imagePath.isNotEmpty) {
      final f = File(item.imagePath);
      if (await f.exists()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
  }

  /// 向下相容別名（直接永久刪除）
  Future<void> deleteItem(CollectionItem item) => permanentlyDeleteItem(item);

  /// 清空整個垃圾桶
  Future<void> emptyTrash() async {
    final trashItems = await getTrashItems();
    for (final item in trashItems) {
      await permanentlyDeleteItem(item);
    }
  }

  /// 清除移入垃圾桶已滿 30 天的過期項目
  Future<int> purgeExpiredTrash() async {
    final trashItems = await getTrashItems();
    final cutoff = DateTime.now().subtract(
      const Duration(days: trashRetentionDays),
    );
    int purgedCount = 0;

    for (final item in trashItems) {
      final deletedDt = DateTime.tryParse(item.deletedAt ?? '');
      if (deletedDt != null && deletedDt.isBefore(cutoff)) {
        await permanentlyDeleteItem(item);
        purgedCount++;
      }
    }
    return purgedCount;
  }

  Future<List<String>> getAllTags() async {
    final db = await database;
    await _createTagsTable(db);

    final now = DateTime.now().toIso8601String();
    int nextOrder = await _nextTagSortOrder(db);
    final itemRows = await db.query(
      'items',
      columns: ['series', 'tags_json'],
      where: 'deleted_at IS NULL OR deleted_at = ?',
      whereArgs: [''],
    );
    for (final row in itemRows) {
      for (final tag in _extractTagsFromRow(row)) {
        final inserted = await db.insert(
          'tags',
          {'name': tag, 'sort_order': nextOrder, 'created_at': now},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (inserted != 0) nextOrder++;
      }
    }

    final rows = await db.query(
      'tags',
      columns: ['name'],
      orderBy: 'sort_order ASC, rowid ASC',
    );
    return rows.map((r) => r['name'] as String).toList();
  }

  Future<void> updateTagOrders(List<String> orderedTags) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      await _createTagsTable(txn);
      int order = 0;
      final seen = <String>{};

      for (final raw in orderedTags) {
        final name = raw.trim();
        if (name.isEmpty || !seen.add(name)) continue;

        final updatedCount = await txn.update(
          'tags',
          {'sort_order': order},
          where: 'name = ?',
          whereArgs: [name],
        );
        if (updatedCount == 0) {
          await txn.insert(
            'tags',
            {
              'name': name,
              'sort_order': order,
              'created_at': now,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        order++;
      }

      final remainingRows = await txn.query(
        'tags',
        columns: ['name'],
        orderBy: 'sort_order ASC, rowid ASC',
      );
      for (final row in remainingRows) {
        final name = row['name'] as String;
        if (seen.add(name)) {
          await txn.update(
            'tags',
            {'sort_order': order++},
            where: 'name = ?',
            whereArgs: [name],
          );
        }
      }

      final orderIndex = await _getTagOrderIndex(txn);
      final itemRows =
          await txn.query('items', columns: ['id', 'series', 'tags_json']);
      for (final row in itemRows) {
        final id = row['id'] as int?;
        if (id == null) continue;
        final currentTags = _extractTagsFromRow(row);
        final sortedTags = _sortTagsByGlobalOrder(currentTags, orderIndex);

        await txn.update(
          'items',
          {
            'series': sortedTags.join('、'),
            'tags_json': jsonEncode(sortedTags),
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    });

    final refreshed = await getAllItems();
    NookVectorCache.instance.rebuildCache(refreshed);
  }

  Future<bool> createTag(String rawName) async {
    final name = rawName.trim();
    if (name.isEmpty) return false;

    final existing = await getAllTags();
    if (existing.contains(name)) return false;

    final db = await database;
    final nextOrder = await _nextTagSortOrder(db);
    await db.insert(
      'tags',
      {
        'name': name,
        'sort_order': nextOrder,
        'created_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    return true;
  }

  Future<void> renameOrMergeTag({
    required String oldName,
    required String newName,
  }) async {
    final cleanOld = oldName.trim();
    final cleanNew = newName.trim();
    if (cleanOld.isEmpty || cleanNew.isEmpty || cleanOld == cleanNew) return;

    final db = await database;
    final now = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      await _createTagsTable(txn);
      final oldRows = await txn.query(
        'tags',
        columns: ['sort_order'],
        where: 'name = ?',
        whereArgs: [cleanOld],
      );
      final inheritedOrder = oldRows.isNotEmpty
          ? (oldRows.first['sort_order'] as int? ?? await _nextTagSortOrder(txn))
          : await _nextTagSortOrder(txn);

      await txn.insert(
        'tags',
        {
          'name': cleanNew,
          'sort_order': inheritedOrder,
          'created_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      await txn.delete('tags', where: 'name = ?', whereArgs: [cleanOld]);

      final orderIndex = await _getTagOrderIndex(txn);
      final rows = await txn.query('items');
      for (final row in rows) {
        final tags = _extractTagsFromRow(row);
        if (!tags.contains(cleanOld)) continue;

        final updatedTags = <String>[];
        for (final t in tags) {
          final mapped = (t == cleanOld) ? cleanNew : t;
          if (!updatedTags.contains(mapped)) {
            updatedTags.add(mapped);
          }
        }
        final sortedTags = _sortTagsByGlobalOrder(updatedTags, orderIndex);

        await txn.update(
          'items',
          {
            'series': sortedTags.join('、'),
            'tags_json': jsonEncode(sortedTags),
          },
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }
    });

    final refreshed = await getAllItems();
    NookVectorCache.instance.rebuildCache(refreshed);
  }

  Future<void> deleteTag({
    required String tagName,
    String? inheritToTag,
  }) async {
    final cleanTarget = tagName.trim();
    final cleanInherit = inheritToTag?.trim();
    if (cleanTarget.isEmpty) return;

    final hasValidInherit = cleanInherit != null &&
        cleanInherit.isNotEmpty &&
        cleanInherit != cleanTarget;

    final db = await database;
    final now = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      await _createTagsTable(txn);
      await txn.delete('tags', where: 'name = ?', whereArgs: [cleanTarget]);

      if (hasValidInherit) {
        final nextOrder = await _nextTagSortOrder(txn);
        await txn.insert(
          'tags',
          {'name': cleanInherit, 'sort_order': nextOrder, 'created_at': now},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }

      final orderIndex = await _getTagOrderIndex(txn);
      final rows = await txn.query('items');
      for (final row in rows) {
        final tags = _extractTagsFromRow(row);
        if (!tags.contains(cleanTarget)) continue;

        final updatedTags = <String>[];
        for (final t in tags) {
          if (t == cleanTarget) {
            if (hasValidInherit && !updatedTags.contains(cleanInherit)) {
              updatedTags.add(cleanInherit);
            }
          } else if (!updatedTags.contains(t)) {
            updatedTags.add(t);
          }
        }
        final sortedTags = _sortTagsByGlobalOrder(updatedTags, orderIndex);

        await txn.update(
          'items',
          {
            'series': sortedTags.join('、'),
            'tags_json': jsonEncode(sortedTags),
          },
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }
    });

    final refreshed = await getAllItems();
    NookVectorCache.instance.rebuildCache(refreshed);
  }

  Future<void> setTagForItems({
    required String tagName,
    required Set<int> targetItemIds,
  }) async {
    final cleanTag = tagName.trim();
    if (cleanTag.isEmpty) return;

    final db = await database;
    final now = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      await _createTagsTable(txn);
      final nextOrder = await _nextTagSortOrder(txn);
      await txn.insert(
        'tags',
        {'name': cleanTag, 'sort_order': nextOrder, 'created_at': now},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );

      final orderIndex = await _getTagOrderIndex(txn);
      final rows = await txn.query('items');
      for (final row in rows) {
        final id = row['id'] as int?;
        if (id == null) continue;

        final tags = _extractTagsFromRow(row);
        final shouldHave = targetItemIds.contains(id);
        final currentlyHas = tags.contains(cleanTag);

        if (shouldHave == currentlyHas) continue;

        final updatedTags = List<String>.from(tags);
        if (shouldHave) {
          updatedTags.add(cleanTag);
        } else {
          updatedTags.removeWhere((t) => t == cleanTag);
        }
        final sortedTags = _sortTagsByGlobalOrder(updatedTags, orderIndex);

        await txn.update(
          'items',
          {
            'series': sortedTags.join('、'),
            'tags_json': jsonEncode(sortedTags),
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    });

    final refreshed = await getAllItems();
    NookVectorCache.instance.rebuildCache(refreshed);
  }
}