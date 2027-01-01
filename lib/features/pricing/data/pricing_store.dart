// 模型价格表本地持久化（nyx_pricing.json）与价格匹配查询。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';

import '../domain/models/model_price.dart';

final class PricingStore extends ChangeNotifier {
  PricingStore({AtomicDocumentFile? file})
    : _file = file ??
          const AtomicDocumentFile(
            fileName: 'nyx_pricing.json',
            maxBytes: 1024 * 1024,
          );

  static final PricingStore instance = PricingStore();

  final AtomicDocumentFile _file;
  final List<ModelPriceEntry> _entries = <ModelPriceEntry>[];
  bool _loaded = false;
  Future<void>? _loading;
  Future<void> _writeChain = Future<void>.value();

  List<ModelPriceEntry> get entries => List.unmodifiable(_entries);
  bool get loaded => _loaded;

  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final bytes = await _file.read();
      if (bytes != null && bytes.isNotEmpty) {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map && decoded['entries'] is List) {
          _entries
            ..clear()
            ..addAll([
              for (final item in decoded['entries']! as List)
                if (item is Map)
                  ModelPriceEntry.fromJson(Map<String, Object?>.from(item)),
            ]);
        }
      }
    } catch (_) {
      _entries.clear();
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> reload() async {
    _loading = null;
    _loaded = false;
    await ensureLoaded();
  }

  void upsert(ModelPriceEntry entry) {
    final index = _entries.indexWhere((item) => item.id == entry.id);
    if (index >= 0) {
      _entries[index] = entry;
    } else {
      _entries.add(entry);
    }
    notifyListeners();
    unawaited(_persist());
  }

  void remove(String id) {
    _entries.removeWhere((item) => item.id == id);
    notifyListeners();
    unawaited(_persist());
  }

  /// 选择匹配该模型的最具体价格条目。
  ModelPriceEntry? find(String modelId, {String providerName = ''}) {
    if (modelId.trim().isEmpty) return null;
    ModelPriceEntry? best;
    for (final entry in _entries) {
      if (!entry.matches(modelId, providerName: providerName)) continue;
      if (best == null || entry.specificity > best.specificity) best = entry;
    }
    return best;
  }

  Future<void> _persist() {
    final snapshot = jsonEncode({
      'version': 1,
      'entries': [for (final entry in _entries) entry.toJson()],
    });
    _writeChain = _writeChain.then((_) async {
      try {
        final bytes = Uint8List.fromList(utf8.encode(snapshot));
        await _file.exclusive(() async {
          final previous = await _file.read();
          await _file.replace(expected: previous, next: bytes);
        });
      } catch (_) {
        // 写入失败不回滚内存状态。
      }
    });
    return _writeChain;
  }
}
