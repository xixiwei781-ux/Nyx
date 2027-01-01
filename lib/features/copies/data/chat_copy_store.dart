// 每对话资源副本的本地持久化（nyx_chat_copies.json）：世界书条目与资料库节点的副本、演化设置。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';

import '../domain/models/chat_copy_models.dart';

final class ChatCopyStore extends ChangeNotifier {
  ChatCopyStore({AtomicDocumentFile? file})
    : _file = file ??
          const AtomicDocumentFile(
            fileName: 'nyx_chat_copies.json',
            maxBytes: 16 * 1024 * 1024,
          );

  static final ChatCopyStore instance = ChatCopyStore();

  final AtomicDocumentFile _file;
  final Map<String, ChatCopyDocument> _docs = <String, ChatCopyDocument>{};
  bool _loaded = false;
  Future<void>? _loading;
  Future<void> _writeChain = Future<void>.value();

  Future<void> ensureLoaded() => _loading ??= _load();

  ChatCopyDocument? docFor(String chatId) => _docs[chatId];

  ChatCopySettings settingsFor(String chatId) =>
      _docs[chatId]?.settings ?? const ChatCopySettings();

  Future<void> _load() async {
    try {
      final bytes = await _file.read();
      if (bytes != null && bytes.isNotEmpty) {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map && decoded['chats'] is Map) {
          for (final entry in (decoded['chats']! as Map).entries) {
            if (entry.value is! Map) continue;
            final chatId = '${entry.key}';
            _docs[chatId] = ChatCopyDocument.fromJson(
              chatId,
              Map<String, Object?>.from(entry.value as Map),
            );
          }
        }
      }
    } catch (_) {
      _docs.clear();
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> reload() async {
    _loading = null;
    _loaded = false;
    await ensureLoaded();
  }

  /// 修改某对话的副本文档并落盘；文档不存在时按空文档创建。
  void update(
    String chatId,
    ChatCopyDocument Function(ChatCopyDocument current) change,
  ) {
    if (chatId.isEmpty) return;
    final current =
        _docs[chatId] ?? ChatCopyDocument(chatId: chatId);
    final next = change(current);
    _docs[chatId] = next;
    notifyListeners();
    unawaited(_persist());
  }

  void updateSettings(
    String chatId,
    ChatCopySettings Function(ChatCopySettings current) change,
  ) => update(chatId, (doc) {
    return doc.copyWith(settings: change(doc.settings));
  });

  /// 清空副本内容（世界书与资料库），保留演化设置与统计。
  void clearCopies(String chatId) => update(chatId, (doc) {
    return ChatCopyDocument(chatId: chatId, settings: doc.settings);
  });

  /// 删除整个对话的副本文档（会话删除时调用）。
  void remove(String chatId) {
    if (_docs.remove(chatId) == null) return;
    notifyListeners();
    unawaited(_persist());
  }

  Future<void> _persist() {
    final snapshot = jsonEncode({
      'version': 1,
      'chats': {
        for (final entry in _docs.entries) entry.key: entry.value.toJson(),
      },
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
