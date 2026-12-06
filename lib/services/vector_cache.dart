import 'dart:math';
import '../models/collection_item.dart';

class NookVectorCache {
  NookVectorCache._();
  static final NookVectorCache instance = NookVectorCache._();

  final List<CollectionItem> _items = [];

  List<CollectionItem> get allItems => List.unmodifiable(_items);
  int get count => _items.length;

  void rebuildCache(List<CollectionItem> items) {
    _items
      ..clear()
      ..addAll(
        items.where((item) => !item.isDeleted).map(
              (item) => item.copyWith(
                embedding: _l2Normalize(item.embedding),
              ),
            ),
      );
  }

  void upsertItem(CollectionItem item) {
    if (item.isDeleted) {
      if (item.id != null) removeItem(item.id!);
      return;
    }
    final normalized = item.copyWith(embedding: _l2Normalize(item.embedding));
    final idx = _items.indexWhere((e) => e.id == item.id);
    if (idx >= 0) {
      _items[idx] = normalized;
    } else {
      _items.insert(0, normalized);
    }
  }

  void removeItem(int id) {
    _items.removeWhere((e) => e.id == id);
  }

  List<MatchResult> searchTopMatches(
    List<double> rawQueryEmbedding, {
    int topK = 3,
    double minThreshold = 0.60,
  }) {
    if (_items.isEmpty || rawQueryEmbedding.isEmpty) return [];

    final query = _l2Normalize(rawQueryEmbedding);
    final results = <MatchResult>[];

    for (final item in _items) {
      if (item.embedding.length != query.length) continue;
      final sim = _dotProduct(query, item.embedding).clamp(0.0, 1.0);
      if (sim >= minThreshold) {
        results.add(MatchResult(item: item, similarity: sim));
      }
    }

    results.sort((a, b) => b.similarity.compareTo(a.similarity));
    return results.take(topK).toList();
  }

  List<double> _l2Normalize(List<double> vec) {
    double sumSq = 0.0;
    for (final v in vec) {
      sumSq += v * v;
    }
    final norm = sqrt(sumSq);
    if (norm <= 1e-12) return vec;
    return vec.map((v) => v / norm).toList();
  }

  double _dotProduct(List<double> a, List<double> b) {
    double sum = 0.0;
    for (int i = 0; i < a.length; i++) {
      sum += a[i] * b[i];
    }
    return sum;
  }
}