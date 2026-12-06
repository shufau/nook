import 'dart:convert';

class CollectionItem {
  final int? id;
  final String name;
  final List<String> tags;
  final String purchaseDate;
  final double? price;
  final String currency;
  final String note;
  final String imagePath;
  final List<double> embedding;
  final String createdAt;

  const CollectionItem({
    this.id,
    required this.name,
    required this.tags,
    required this.purchaseDate,
    this.price,
    this.currency = 'TWD',
    required this.note,
    required this.imagePath,
    required this.embedding,
    required this.createdAt,
  });

  String get series => tags.isEmpty ? '無標籤' : tags.join('、');

  CollectionItem copyWith({
    int? id,
    String? name,
    List<String>? tags,
    String? purchaseDate,
    double? price,
    bool clearPrice = false,
    String? currency,
    String? note,
    String? imagePath,
    List<double>? embedding,
    String? createdAt,
  }) {
    return CollectionItem(
      id: id ?? this.id,
      name: name ?? this.name,
      tags: tags ?? this.tags,
      purchaseDate: purchaseDate ?? this.purchaseDate,
      price: clearPrice ? null : (price ?? this.price),
      currency: currency ?? this.currency,
      note: note ?? this.note,
      imagePath: imagePath ?? this.imagePath,
      embedding: embedding ?? this.embedding,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toMap() {
    final normalizedTags = tags
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toSet()
        .toList();

    return {
      if (id != null) 'id': id,
      'name': name,
      'series': normalizedTags.join('、'),
      'tags_json': jsonEncode(normalizedTags),
      'purchase_date': purchaseDate,
      'price': price,
      'currency': currency,
      'note': note,
      'image_path': imagePath,
      'embedding_json': jsonEncode(embedding),
      'created_at': createdAt,
    };
  }

  factory CollectionItem.fromMap(Map<String, dynamic> map) {
    final rawList = jsonDecode(map['embedding_json'] as String) as List<dynamic>;
    final rawPrice = map['price'];

    List<String> parsedTags = [];
    final rawTagsJson = map['tags_json'] as String?;
    if (rawTagsJson != null && rawTagsJson.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawTagsJson) as List<dynamic>;
        parsedTags = decoded
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList();
      } catch (_) {}
    } else {
      final legacySeries = (map['series'] as String? ?? '').trim();
      if (legacySeries.isNotEmpty) {
        parsedTags = legacySeries
            .split('、')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList();
      }
    }

    return CollectionItem(
      id: map['id'] as int?,
      name: map['name'] as String? ?? '未命名收藏',
      tags: parsedTags,
      purchaseDate: map['purchase_date'] as String? ?? '',
      price: rawPrice != null ? (rawPrice as num).toDouble() : null,
      currency: map['currency'] as String? ?? 'TWD',
      note: map['note'] as String? ?? '',
      imagePath: map['image_path'] as String? ?? '',
      embedding: rawList.map((e) => (e as num).toDouble()).toList(),
      createdAt: map['created_at'] as String? ?? '',
    );
  }
}

class MatchResult {
  final CollectionItem item;
  final double similarity;

  const MatchResult({
    required this.item,
    required this.similarity,
  });
}