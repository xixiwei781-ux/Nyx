// 导入主题的本地持久化：主题列表与明/暗当前激活的导入主题 ID（nyx_imported_themes.json）。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';

import '../domain/models/imported_theme.dart';

final class ImportedThemeStore extends ChangeNotifier {
  ImportedThemeStore({AtomicDocumentFile? file})
    : _file = file ??
          const AtomicDocumentFile(
            fileName: 'nyx_imported_themes.json',
            maxBytes: 2 * 1024 * 1024,
          );

  static final ImportedThemeStore instance = ImportedThemeStore();

  final AtomicDocumentFile _file;
  final List<ImportedTheme> _themes = <ImportedTheme>[];
  String? _activeLightId;
  String? _activeDarkId;
  bool _loaded = false;
  Future<void>? _loading;
  Future<void> _writeChain = Future<void>.value();

  List<ImportedTheme> get themes => List.unmodifiable(_themes);
  String? get activeLightId => _activeLightId;
  String? get activeDarkId => _activeDarkId;
  bool get loaded => _loaded;

  ImportedTheme? themeById(String? id) {
    if (id == null) return null;
    for (final theme in _themes) {
      if (theme.id == id) return theme;
    }
    return null;
  }

  ImportedTheme? activeFor({required bool light}) =>
      themeById(light ? _activeLightId : _activeDarkId);

  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final bytes = await _file.read();
      if (bytes != null && bytes.isNotEmpty) {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map) {
          _themes
            ..clear()
            ..addAll([
              if (decoded['themes'] is List)
                for (final item in decoded['themes']! as List)
                  if (item is Map)
                    ImportedTheme.fromJson(Map<String, Object?>.from(item)),
            ]);
          _activeLightId = decoded['activeLightId'] is String
              ? decoded['activeLightId']! as String
              : null;
          _activeDarkId = decoded['activeDarkId'] is String
              ? decoded['activeDarkId']! as String
              : null;
        }
      }
    } catch (_) {
      _themes.clear();
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> reload() async {
    _loading = null;
    _loaded = false;
    await ensureLoaded();
  }

  Future<void> add(ImportedTheme theme) async {
    await ensureLoaded();
    _themes.add(theme);
    if (_themes.length > 30) {
      _themes.removeAt(0);
    }
    notifyListeners();
    await _persist();
  }

  Future<void> remove(String id) async {
    await ensureLoaded();
    _themes.removeWhere((theme) => theme.id == id);
    if (_activeLightId == id) _activeLightId = null;
    if (_activeDarkId == id) _activeDarkId = null;
    notifyListeners();
    await _persist();
  }

  Future<void> setActive({required bool light, String? id}) async {
    await ensureLoaded();
    if (light) {
      if (_activeLightId == id) return;
      _activeLightId = id;
    } else {
      if (_activeDarkId == id) return;
      _activeDarkId = id;
    }
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() {
    final snapshot = jsonEncode({
      'version': 1,
      'themes': [for (final theme in _themes) theme.toJson()],
      'activeLightId': _activeLightId,
      'activeDarkId': _activeDarkId,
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
