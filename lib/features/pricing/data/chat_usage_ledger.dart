// 每轮对话的真实用量账本（nyx_chat_usage.json）：按会话保存每轮输入 / 缓存命中 / 输出 Token，供每轮与整段对话费用统计。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';

import '../domain/models/model_price.dart';

final class ChatUsageCall {
  const ChatUsageCall({
    required this.turnId,
    required this.modelId,
    required this.inputTokens,
    required this.cachedTokens,
    required this.cacheWriteTokens,
    required this.outputTokens,
    required this.totalTokens,
    required this.reported,
    required this.timestampMs,
  });

  final String turnId;
  final String modelId;
  final int inputTokens;
  final int cachedTokens;
  final int cacheWriteTokens;
  final int outputTokens;
  final int totalTokens;
  final bool reported;
  final int timestampMs;

  ChatUsageMetrics get metrics => ChatUsageMetrics(
    modelId: modelId,
    inputTokens: inputTokens,
    outputTokens: outputTokens,
    cachedTokens: cachedTokens,
    cacheWriteTokens: cacheWriteTokens,
    totalTokens: totalTokens,
    reported: reported,
  );

  Map<String, Object?> toJson() => {
    'turnId': turnId,
    'modelId': modelId,
    'inputTokens': inputTokens,
    'cachedTokens': cachedTokens,
    'cacheWriteTokens': cacheWriteTokens,
    'outputTokens': outputTokens,
    'totalTokens': totalTokens,
    'reported': reported,
    'timestampMs': timestampMs,
  };

  factory ChatUsageCall.fromJson(Map<String, Object?> json) {
    int integer(Object? value) =>
        value is num && value.isFinite ? (value.toInt() < 0 ? 0 : value.toInt()) : 0;
    return ChatUsageCall(
      turnId: json['turnId'] is String ? json['turnId']! as String : '',
      modelId: json['modelId'] is String ? json['modelId']! as String : '',
      inputTokens: integer(json['inputTokens']),
      cachedTokens: integer(json['cachedTokens']),
      cacheWriteTokens: integer(json['cacheWriteTokens']),
      outputTokens: integer(json['outputTokens']),
      totalTokens: integer(json['totalTokens']),
      reported: json['reported'] is bool ? json['reported']! as bool : false,
      timestampMs: integer(json['timestampMs']),
    );
  }
}

final class ChatUsageLedger extends ChangeNotifier {
  ChatUsageLedger({AtomicDocumentFile? file})
    : _file = file ??
          const AtomicDocumentFile(
            fileName: 'nyx_chat_usage.json',
            maxBytes: 16 * 1024 * 1024,
          );

  static final ChatUsageLedger instance = ChatUsageLedger();

  final AtomicDocumentFile _file;
  final Map<String, List<ChatUsageCall>> _bySession =
      <String, List<ChatUsageCall>>{};
  bool _loaded = false;
  Future<void>? _loading;
  Future<void> _writeChain = Future<void>.value();

  static const maxCallsPerSession = 600;

  bool get loaded => _loaded;

  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final bytes = await _file.read();
      if (bytes != null && bytes.isNotEmpty) {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map && decoded['sessions'] is Map) {
          for (final entry in (decoded['sessions']! as Map).entries) {
            final sessionId = '${entry.key}';
            if (entry.value is! Map) continue;
            final calls = (entry.value as Map)['calls'];
            if (calls is! List) continue;
            _bySession[sessionId] = [
              for (final item in calls)
                if (item is Map)
                  ChatUsageCall.fromJson(Map<String, Object?>.from(item)),
            ];
          }
        }
      }
    } catch (_) {
      _bySession.clear();
    }
    _loaded = true;
    notifyListeners();
  }

  List<ChatUsageCall> callsFor(String sessionId) =>
      List.unmodifiable(_bySession[sessionId] ?? const <ChatUsageCall>[]);

  ChatUsageCall? callForTurn(String sessionId, String turnId) {
    final calls = _bySession[sessionId];
    if (calls == null || turnId.isEmpty) return null;
    for (final call in calls) {
      if (call.turnId == turnId) return call;
    }
    return null;
  }

  /// 记录一轮真实用量；同一 turn 的重新生成会覆盖旧记录。先等待磁盘加载完成，避免覆盖历史记录。
  Future<void> record({
    required String sessionId,
    required String turnId,
    required ChatUsageMetrics metrics,
  }) async {
    if (sessionId.isEmpty || turnId.isEmpty || !metrics.reported) return;
    await ensureLoaded();
    final calls = _bySession.putIfAbsent(sessionId, () => <ChatUsageCall>[]);
    final call = ChatUsageCall(
      turnId: turnId,
      modelId: metrics.modelId,
      inputTokens: metrics.inputTokens,
      cachedTokens: metrics.cachedTokens,
      cacheWriteTokens: metrics.cacheWriteTokens,
      outputTokens: metrics.outputTokens,
      totalTokens: metrics.totalTokens,
      reported: metrics.reported,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    final index = calls.indexWhere((item) => item.turnId == turnId);
    if (index >= 0) {
      calls[index] = call;
    } else {
      calls.add(call);
      if (calls.length > maxCallsPerSession) {
        calls.removeRange(0, calls.length - maxCallsPerSession);
      }
    }
    notifyListeners();
    await _persist();
  }

  Future<void> reload() async {
    _loading = null;
    _loaded = false;
    await ensureLoaded();
  }

  Future<void> _persist() {
    final snapshot = jsonEncode({
      'version': 1,
      'sessions': {
        for (final entry in _bySession.entries)
          entry.key: {
            'calls': [for (final call in entry.value) call.toJson()],
          },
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
