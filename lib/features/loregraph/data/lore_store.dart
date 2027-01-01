// 资料库文档的本地持久化：单文件 JSON 文档（库、节点、边、每对话记忆库与设置）。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';

import '../domain/lore_models.dart';

final class LoreStore extends ChangeNotifier {
  LoreStore({AtomicDocumentFile? file})
    : _file = file ??
          const AtomicDocumentFile(
            fileName: 'nyx_loregraph.json',
            maxBytes: 32 * 1024 * 1024,
          );

  static final LoreStore instance = LoreStore();

  final AtomicDocumentFile _file;
  LoreDocument _doc = LoreDocument.empty();
  bool _loaded = false;
  bool _disposed = false;
  Future<void>? _loading;
  Future<void> _writeChain = Future<void>.value();

  LoreDocument get document => _doc;
  bool get loaded => _loaded;
  bool get isDisposed => _disposed;

  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final bytes = await _file.read();
      if (bytes != null && bytes.isNotEmpty) {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map) {
          _doc = LoreDocument.fromJson(Map<String, Object?>.from(decoded));
        }
      }
    } catch (_) {
      // 损坏或不可读时从空文档开始，不阻断对话。
      _doc = LoreDocument.empty();
    }
    _loaded = true;
    _notify();
  }

  Future<void> reload() async {
    _loading = null;
    _loaded = false;
    await ensureLoaded();
  }

  /// 修改文档并保存；同进程内写操作串行排队。
  Future<void> mutate(void Function(LoreDocument doc) change) async {
    await ensureLoaded();
    change(_doc);
    for (final library in _doc.libraries) {
      library.updatedAt = DateTime.now().millisecondsSinceEpoch;
    }
    _notify();
    await _persist();
  }

  /// 只通知界面（例如外部直接改字段后）。
  void notifyChanged() {
    _notify();
    unawaited(_persist());
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  Future<void> _persist() {
    final snapshot = jsonEncode(_doc.toJson());
    _writeChain = _writeChain.then((_) async {
      try {
        final bytes = Uint8List.fromList(utf8.encode(snapshot));
        await _file.exclusive(() async {
          final previous = await _file.read();
          await _file.replace(expected: previous, next: bytes);
        });
      } catch (_) {
        // 磁盘写入失败不回滚内存状态，下一步操作会重试写入。
      }
    });
    return _writeChain;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
