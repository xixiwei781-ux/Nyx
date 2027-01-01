// 网络搜索与网页正文读取：兼容 Tavily / Brave / Serper / SearXNG 四种搜索接口，供模型工具调用。
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../domain/models/integration_settings.dart';

final class WebSearchException implements Exception {
  const WebSearchException(this.message);
  final String message;
  @override
  String toString() => message;
}

final class WebSearchItem {
  const WebSearchItem({
    required this.title,
    required this.url,
    required this.snippet,
  });

  final String title;
  final String url;
  final String snippet;
}

final class WebSearchService {
  WebSearchService({http.Client? client}) : _client = client;

  final http.Client? _client;

  static const _timeout = Duration(seconds: 25);

  Future<List<WebSearchItem>> search(
    SearchApiConfig config,
    String query, {
    int? count,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      throw const WebSearchException('搜索关键词为空');
    }
    if (!config.isConfigured) {
      throw const WebSearchException('尚未配置网络搜索 API（设置 → 网络搜索与 MCP）');
    }
    final limit = (count ?? config.maxResults).clamp(1, 10);
    final client = _client ?? http.Client();
    try {
      switch (config.provider) {
        case SearchProviderKind.tavily:
          return _tavily(client, config, trimmed, limit);
        case SearchProviderKind.brave:
          return _brave(client, config, trimmed, limit);
        case SearchProviderKind.serper:
          return _serper(client, config, trimmed, limit);
        case SearchProviderKind.searxng:
          return _searxng(client, config, trimmed, limit);
      }
    } on WebSearchException {
      rethrow;
    } on Exception catch (error) {
      throw WebSearchException('搜索请求失败：${error.runtimeType}');
    } finally {
      if (_client == null) client.close();
    }
  }

  Future<List<WebSearchItem>> _tavily(
    http.Client client,
    SearchApiConfig config,
    String query,
    int limit,
  ) async {
    final response = await client
        .post(
          Uri.parse(config.effectiveEndpoint),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'api_key': config.apiKey.trim(),
            'query': query,
            'max_results': limit,
            'search_depth': 'basic',
          }),
        )
        .timeout(_timeout);
    final json = _requireJson(response);
    final results = json['results'];
    return [
      if (results is List)
        for (final item in results)
          if (item is Map)
            WebSearchItem(
              title: '${item['title'] ?? ''}'.trim(),
              url: '${item['url'] ?? ''}'.trim(),
              snippet: '${item['content'] ?? item['snippet'] ?? ''}'.trim(),
            ),
    ];
  }

  Future<List<WebSearchItem>> _brave(
    http.Client client,
    SearchApiConfig config,
    String query,
    int limit,
  ) async {
    final base = config.effectiveEndpoint;
    final uri = Uri.parse(
      '$base${base.contains('?') ? '&' : '?'}q=${Uri.encodeQueryComponent(query)}&count=$limit',
    );
    final response = await client
        .get(
          uri,
          headers: {
            'Accept': 'application/json',
            'X-Subscription-Token': config.apiKey.trim(),
          },
        )
        .timeout(_timeout);
    final json = _requireJson(response);
    final web = json['web'];
    final results = web is Map ? web['results'] : null;
    return [
      if (results is List)
        for (final item in results)
          if (item is Map)
            WebSearchItem(
              title: '${item['title'] ?? ''}'.trim(),
              url: '${item['url'] ?? ''}'.trim(),
              snippet: '${item['description'] ?? ''}'.trim(),
            ),
    ];
  }

  Future<List<WebSearchItem>> _serper(
    http.Client client,
    SearchApiConfig config,
    String query,
    int limit,
  ) async {
    final response = await client
        .post(
          Uri.parse(config.effectiveEndpoint),
          headers: {
            'Content-Type': 'application/json',
            'X-API-KEY': config.apiKey.trim(),
          },
          body: jsonEncode({'q': query, 'num': limit}),
        )
        .timeout(_timeout);
    final json = _requireJson(response);
    final results = json['organic'];
    return [
      if (results is List)
        for (final item in results)
          if (item is Map)
            WebSearchItem(
              title: '${item['title'] ?? ''}'.trim(),
              url: '${item['link'] ?? ''}'.trim(),
              snippet: '${item['snippet'] ?? ''}'.trim(),
            ),
    ];
  }

  Future<List<WebSearchItem>> _searxng(
    http.Client client,
    SearchApiConfig config,
    String query,
    int limit,
  ) async {
    var base = config.effectiveEndpoint.replaceFirst(RegExp(r'/+$'), '');
    if (!base.endsWith('/search')) base = '$base/search';
    final uri = Uri.parse(
      '$base?q=${Uri.encodeQueryComponent(query)}&format=json&safesearch=0',
    );
    final response = await client
        .get(uri, headers: const {'Accept': 'application/json'})
        .timeout(_timeout);
    final json = _requireJson(response);
    final results = json['results'];
    return [
      if (results is List)
        for (final item in results.take(limit))
          if (item is Map)
            WebSearchItem(
              title: '${item['title'] ?? ''}'.trim(),
              url: '${item['url'] ?? ''}'.trim(),
              snippet: '${item['content'] ?? item['snippet'] ?? ''}'.trim(),
            ),
    ];
  }

  Map<String, Object?> _requireJson(http.Response response) {
    if (response.statusCode != 200) {
      throw WebSearchException('搜索接口返回 HTTP ${response.statusCode}');
    }
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map) return Map<String, Object?>.from(decoded);
    } catch (_) {
      // 非 JSON 响应按格式错误处理。
    }
    throw const WebSearchException('搜索接口返回了无法解析的内容');
  }

  /// 读取网页正文并抽取可读文本（去除脚本、样式与标签，限制长度）。
  Future<({String title, String text, String url})> fetchPage(
    String url, {
    int maxChars = 6000,
  }) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw const WebSearchException('仅支持 http/https 网页地址');
    }
    final client = _client ?? http.Client();
    try {
      final response = await client
          .get(
            uri,
            headers: const {
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
              'Accept': 'text/html,application/xhtml+xml,text/plain;q=0.9,*/*;q=0.5',
            },
          )
          .timeout(_timeout);
      if (response.statusCode != 200) {
        throw WebSearchException('网页返回 HTTP ${response.statusCode}');
      }
      final raw = utf8.decode(response.bodyBytes, allowMalformed: true);
      final title = RegExp(
        r'<title[^>]*>([\s\S]*?)</title>',
        caseSensitive: false,
      ).firstMatch(raw)?.group(1)?.trim() ?? '';
      final text = _htmlToText(raw);
      return (
        title: title.replaceAll(RegExp(r'\s+'), ' ').trim(),
        text: text.length > maxChars ? '${text.substring(0, maxChars)}…' : text,
        url: uri.toString(),
      );
    } on WebSearchException {
      rethrow;
    } on Exception catch (error) {
      throw WebSearchException('网页读取失败：${error.runtimeType}');
    } finally {
      if (_client == null) client.close();
    }
  }

  static String _htmlToText(String html) {
    var text = html
        .replaceAll(
          RegExp(
            r'<(script|style|noscript|svg|head)[^>]*>[\s\S]*?</\1>',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ')
        .replaceAll(
          RegExp(r'<(?:br|/p|/div|/li|/h[1-6]|/tr)[^>]*>', caseSensitive: false),
          '\n',
        )
        .replaceAll(RegExp(r'<[^>]+>'), ' ');
    const entities = <String, String>{
      '&nbsp;': ' ',
      '&amp;': '&',
      '&lt;': '<',
      '&gt;': '>',
      '&quot;': '"',
      '&#39;': "'",
      '&apos;': "'",
      '&hellip;': '…',
      '&mdash;': '—',
      '&ndash;': '–',
      '&middot;': '·',
    };
    for (final entry in entities.entries) {
      text = text.replaceAll(entry.key, entry.value);
    }
    return text
        .replaceAll(RegExp(r'[ \t\f\r]+'), ' ')
        .replaceAll(RegExp(r'\n\s*\n+'), '\n')
        .trim();
  }
}
