// 最小可用的 MCP（Model Context Protocol）客户端：Streamable HTTP 为主，兼容旧式 SSE 端点协商。
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../domain/models/integration_settings.dart';

final class McpException implements Exception {
  const McpException(this.message);
  final String message;
  @override
  String toString() => message;
}

final class McpToolInfo {
  const McpToolInfo({
    required this.name,
    required this.description,
    required this.inputSchema,
  });

  final String name;
  final String description;
  final Map<String, Object?> inputSchema;
}

final class McpToolCallResult {
  const McpToolCallResult({required this.text, required this.isError});
  final String text;
  final bool isError;
}

final class McpClient {
  McpClient({required this.server, http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final McpServerConfig server;
  final http.Client _client;
  final bool _ownsClient;

  static const _timeout = Duration(seconds: 30);
  static const _protocolVersion = '2025-03-26';

  String? _sessionId;
  int _nextId = 0;
  bool _initialized = false;
  bool _disposed = false;
  _LegacySseSession? _legacy;

  Uri get _endpoint {
    final uri = Uri.tryParse(server.url.trim());
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw const McpException('MCP 服务器地址需要是 http(s) URL');
    }
    return uri;
  }

  Map<String, String> _headers() => {
    'Content-Type': 'application/json',
    'Accept': 'application/json, text/event-stream',
    if (server.apiKey.trim().isNotEmpty)
      'Authorization': 'Bearer ${server.apiKey.trim()}',
    if (_sessionId != null) 'Mcp-Session-Id': _sessionId!,
  };

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    try {
      final result = await _rpc('initialize', {
        'protocolVersion': _protocolVersion,
        'capabilities': <String, Object?>{},
        'clientInfo': {'name': 'Nyx', 'version': '0.2.8'},
      });
      if (result == null) throw const McpException('MCP 初始化没有返回结果');
      await _notify('notifications/initialized', const {});
      _initialized = true;
    } on McpException {
      rethrow;
    } on Exception catch (error) {
      throw McpException('MCP 初始化失败：${error.runtimeType}');
    }
  }

  Future<List<McpToolInfo>> listTools() async {
    await _ensureInitialized();
    final result = await _rpc('tools/list', const {});
    final tools = result?['tools'];
    return [
      if (tools is List)
        for (final item in tools)
          if (item is Map && item['name'] is String)
            McpToolInfo(
              name: item['name'] as String,
              description: item['description'] is String
                  ? item['description'] as String
                  : '',
              inputSchema: item['inputSchema'] is Map
                  ? Map<String, Object?>.from(item['inputSchema'] as Map)
                  : const {'type': 'object', 'properties': <String, Object?>{}},
            ),
    ];
  }

  Future<McpToolCallResult> callTool(
    String name,
    Map<String, Object?> arguments,
  ) async {
    await _ensureInitialized();
    final result = await _rpc('tools/call', {'name': name, 'arguments': arguments});
    final content = result?['content'];
    final parts = <String>[];
    if (content is List) {
      for (final item in content) {
        if (item is Map) {
          if (item['type'] == 'text' && item['text'] is String) {
            parts.add(item['text'] as String);
          } else if (item['type'] == 'resource' && item['resource'] is Map) {
            final resource = item['resource'] as Map;
            if (resource['text'] is String) parts.add(resource['text'] as String);
          } else if (item['type'] != null) {
            parts.add('[${item['type']}]');
          }
        }
      }
    }
    if (parts.isEmpty && result != null && result['structuredContent'] != null) {
      parts.add(jsonEncode(result['structuredContent']));
    }
    return McpToolCallResult(
      text: parts.join('\n').trim(),
      isError: result?['isError'] == true,
    );
  }

  Future<void> _notify(String method, Map<String, Object?> params) async {
    await _postRpc({'jsonrpc': '2.0', 'method': method, 'params': params});
  }

  Future<Map<String, Object?>?> _rpc(
    String method,
    Map<String, Object?> params,
  ) async {
    final id = ++_nextId;
    final message = await _postRpc({
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': params,
    }, expectId: id);
    if (message == null) return null;
    if (message['error'] case final Map error) {
      final text = error['message'] is String
          ? error['message'] as String
          : '未知错误';
      throw McpException('MCP 错误：$text');
    }
    final result = message['result'];
    return result is Map ? Map<String, Object?>.from(result) : null;
  }

  Future<Map<String, Object?>?> _postRpc(
    Map<String, Object?> body, {
    int? expectId,
  }) async {
    if (_legacy != null) return _legacy!.send(body, expectId: expectId);
    final uri = _endpoint;
    http.Response response;
    try {
      response = await _client
          .post(uri, headers: _headers(), body: jsonEncode(body))
          .timeout(_timeout);
    } on Exception catch (error) {
      throw McpException('MCP 连接失败：${error.runtimeType}');
    }
    if (response.statusCode == 405 || response.statusCode == 404) {
      // 旧式 SSE 服务器不接受直接 POST 消息端点，改走 GET 事件流协商。
      if (server.transport != McpTransport.streamableHttp) {
        await _openLegacy(uri);
        return _legacy!.send(body, expectId: expectId);
      }
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw McpException('MCP 服务器返回 HTTP ${response.statusCode}');
    }
    final session = response.headers['mcp-session-id'];
    if (session != null && session.isNotEmpty) _sessionId = session;
    if (expectId == null) return null;
    final contentType = response.headers['content-type'] ?? '';
    if (contentType.contains('text/event-stream')) {
      return _pickFromSse(utf8.decode(response.bodyBytes, allowMalformed: true), expectId);
    }
    if (response.bodyBytes.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (decoded is Map) {
        return _matchId(Map<String, Object?>.from(decoded), expectId);
      }
    } on FormatException {
      // 落到统一格式错误。
    }
    throw const McpException('MCP 响应格式不正确');
  }

  Map<String, Object?>? _matchId(Map<String, Object?> message, int id) {
    final got = message['id'];
    if (got == id || got == id.toString()) return message;
    // 某些服务器用字符串 ID 或在 SSE 中夹带通知，忽略非目标消息。
    return message.containsKey('result') || message.containsKey('error')
        ? message
        : null;
  }

  Map<String, Object?>? _pickFromSse(String source, int id) {
    Map<String, Object?>? found;
    String? eventName;
    for (final rawLine in const LineSplitter().convert(source)) {
      final line = rawLine.trimRight();
      if (line.isEmpty) {
        eventName = null;
        continue;
      }
      if (line.startsWith('event:')) {
        eventName = line.substring(6).trim();
        continue;
      }
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trimLeft();
      if (data.isEmpty || eventName == 'endpoint') continue;
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map) {
          final matched = _matchId(Map<String, Object?>.from(decoded), id);
          if (matched != null) found = matched;
        }
      } catch (_) {
        // 忽略无法解析的事件行。
      }
    }
    if (found == null) throw const McpException('MCP 事件流没有返回对应结果');
    return found;
  }

  Future<void> _openLegacy(Uri uri) async {
    final session = _LegacySseSession(client: _client, uri: uri, server: server);
    await session.start();
    _legacy = session;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _legacy?.dispose();
    if (_ownsClient) _client.close();
  }
}

final class _LegacySseSession {
  _LegacySseSession({
    required this.client,
    required this.uri,
    required this.server,
  });

  final http.Client client;
  final Uri uri;
  final McpServerConfig server;

  final Map<int, Completer<Map<String, Object?>>> _pending = {};
  final _ready = Completer<Uri>();
  StreamSubscription<String>? _subscription;
  Uri? _postUri;
  int _id = 0;
  bool _disposed = false;

  Future<void> start() async {
    final request = http.Request('GET', uri)
      ..headers.addAll({
        'Accept': 'text/event-stream',
        'Cache-Control': 'no-cache',
        if (server.apiKey.trim().isNotEmpty)
          'Authorization': 'Bearer ${server.apiKey.trim()}',
      });
    final response = await client.send(request).timeout(
      const Duration(seconds: 20),
    );
    if (response.statusCode != 200) {
      throw McpException('MCP SSE 握手返回 HTTP ${response.statusCode}');
    }
    String? eventName;
    final lines = response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    _subscription = lines.listen(
      (line) {
        final trimmed = line.trimRight();
        if (trimmed.isEmpty) {
          eventName = null;
          return;
        }
        if (trimmed.startsWith('event:')) {
          eventName = trimmed.substring(6).trim();
          return;
        }
        if (!trimmed.startsWith('data:')) return;
        final data = trimmed.substring(5).trimLeft();
        if (eventName == 'endpoint' && !_ready.isCompleted) {
          final resolved = uri.resolve(data);
          _postUri = resolved;
          _ready.complete(resolved);
          return;
        }
        try {
          final decoded = jsonDecode(data);
          if (decoded is Map) {
            final map = Map<String, Object?>.from(decoded);
            final id = map['id'];
            final key = id is int ? id : int.tryParse('$id');
            if (key != null) _pending.remove(key)?.complete(map);
          }
        } catch (_) {
          // 忽略通知事件。
        }
      },
      onError: (Object _) {
        if (!_ready.isCompleted) {
          _ready.completeError(const McpException('MCP SSE 连接中断'));
        }
      },
      onDone: () {
        if (!_ready.isCompleted) {
          _ready.completeError(const McpException('MCP SSE 未发送 endpoint 事件'));
        }
        for (final completer in _pending.values) {
          if (!completer.isCompleted) {
            completer.completeError(const McpException('MCP SSE 已关闭'));
          }
        }
        _pending.clear();
      },
    );
    await _ready.future.timeout(const Duration(seconds: 20));
  }

  Future<Map<String, Object?>?> send(
    Map<String, Object?> body, {
    int? expectId,
  }) async {
    if (_disposed) throw const McpException('MCP 会话已关闭');
    final target = _postUri;
    if (target == null) throw const McpException('MCP SSE 尚未就绪');
    final isRequest = expectId != null;
    Completer<Map<String, Object?>>? completer;
    if (isRequest) {
      completer = Completer<Map<String, Object?>>();
      _pending[expectId] = completer;
    } else {
      _id++;
    }
    final outgoing = {...body};
    if (!isRequest) outgoing['id'] = 'nyx-${_id}';
    final response = await client
        .post(
          target,
          headers: {
            'Content-Type': 'application/json',
            if (server.apiKey.trim().isNotEmpty)
              'Authorization': 'Bearer ${server.apiKey.trim()}',
          },
          body: jsonEncode(outgoing),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _pending.remove(expectId);
      throw McpException('MCP SSE 消息返回 HTTP ${response.statusCode}');
    }
    if (completer == null) return null;
    try {
      return await completer.future.timeout(const Duration(seconds: 30));
    } on TimeoutException {
      _pending.remove(expectId);
      throw const McpException('MCP 工具调用超时');
    }
  }

  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _subscription = null;
  }
}

/// 一次性拉取某个 MCP 服务器提供的工具列表（供设置页检测与缓存）。
Future<List<McpToolInfo>> fetchMcpTools(
  McpServerConfig server, {
  http.Client? client,
}) async {
  final mcp = McpClient(server: server, client: client);
  try {
    return await mcp.listTools();
  } finally {
    mcp.dispose();
  }
}

/// 一次性调用某个 MCP 工具（供验证连通性）。
Future<McpToolCallResult> callMcpToolOnce(
  McpServerConfig server,
  String name,
  Map<String, Object?> arguments, {
  http.Client? client,
}) async {
  final mcp = McpClient(server: server, client: client);
  try {
    return await mcp.callTool(name, arguments);
  } finally {
    mcp.dispose();
  }
}
