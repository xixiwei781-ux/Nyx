// 网络搜索与 MCP 整合配置的本地持久化：单文件 JSON 文档，修改后串行落盘。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';

import '../domain/models/integration_settings.dart';

final class IntegrationStore extends ChangeNotifier {
  IntegrationStore({AtomicDocumentFile? file})
    : _file = file ??
          const AtomicDocumentFile(
            fileName: 'nyx_integrations.json',
            maxBytes: 2 * 1024 * 1024,
          );

  static final IntegrationStore instance = IntegrationStore();

  final AtomicDocumentFile _file;
  IntegrationSettings _settings = IntegrationSettings();
  bool _loaded = false;
  Future<void>? _loading;
  Future<void> _writeChain = Future<void>.value();

  IntegrationSettings get settings => _settings;
  bool get loaded => _loaded;

  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final bytes = await _file.read();
      if (bytes != null && bytes.isNotEmpty) {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map) {
          _settings = IntegrationSettings.fromJson(
            Map<String, Object?>.from(decoded),
          );
        }
      }
    } catch (_) {
      _settings = IntegrationSettings();
    }
    _loaded = true;
    notifyListeners();
  }

  void update(IntegrationSettings Function(IntegrationSettings current) change) {
    _settings = change(_settings);
    notifyListeners();
    unawaited(_persist());
  }

  Future<void> reload() async {
    _loading = null;
    _loaded = false;
    await ensureLoaded();
  }

  Future<void> _persist() {
    final snapshot = jsonEncode(_settings.toJson());
    _writeChain = _writeChain.then((_) async {
      try {
        final bytes = Uint8List.fromList(utf8.encode(snapshot));
        await _file.exclusive(() async {
          final previous = await _file.read();
          await _file.replace(expected: previous, next: bytes);
        });
      } catch (_) {
        // 磁盘写入失败不回滚内存状态，下一次修改会再次落盘。
      }
    });
    return _writeChain;
  }
}
