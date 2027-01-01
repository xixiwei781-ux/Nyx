// 汇集聊天可用的原生工具（网络搜索、网页读取、资料库/记忆库检索、时间、骰子）与 MCP 工具。
import 'dart:math';

import 'package:nyx/features/loregraph/data/lore_store.dart';
import 'package:nyx/features/loregraph/domain/lore_models.dart';

import '../domain/models/agent_tool.dart';
import '../domain/models/integration_settings.dart';
import 'integration_store.dart';
import 'mcp_client.dart';
import 'web_search_service.dart';

final class AgentToolRegistry {
  AgentToolRegistry({
    IntegrationStore? store,
    WebSearchService? search,
    LoreStore? lore,
  }) : _store = store ?? IntegrationStore.instance,
       _search = search ?? WebSearchService(),
       _lore = lore ?? LoreStore.instance;

  final IntegrationStore _store;
  final WebSearchService _search;
  final LoreStore _lore;

  static final _mcpToolCache = <String, ({DateTime at, List<McpToolInfo> tools})>{};
  static const _mcpCacheTtl = Duration(minutes: 5);

  /// 为当前会话构建工具快照。工具执行把异常转为可读文本，不向上抛出。
  Future<List<AgentTool>> buildTools({
    required String sessionId,
    String? characterName,
  }) async {
    await _store.ensureLoaded();
    final settings = _store.settings;
    final tools = <AgentTool>[];

    if (settings.search.isConfigured) {
      tools.add(
        AgentTool(
          name: 'web_search',
          description:
              '联网搜索最新信息，返回标题、链接与摘要。适用于现实世界事实、新闻、资料查询。',
          parameters: const {
            'type': 'object',
            'properties': {
              'query': {'type': 'string', 'description': '搜索关键词'},
              'count': {
                'type': 'integer',
                'description': '返回结果数量（1-10，可省略）',
                'minimum': 1,
                'maximum': 10,
              },
            },
            'required': ['query'],
          },
          invoke: (args) async {
            try {
              final query = '${args['query'] ?? ''}'.trim();
              final count = args['count'] is num
                  ? (args['count'] as num).toInt()
                  : null;
              final items = await _search.search(
                settings.search,
                query,
                count: count,
              );
              if (items.isEmpty) return '没有找到相关结果。';
              final buffer = StringBuffer();
              for (final (index, item) in items.indexed) {
                buffer.writeln('${index + 1}. ${item.title}');
                buffer.writeln('   ${item.url}');
                if (item.snippet.isNotEmpty) {
                  buffer.writeln('   ${item.snippet}');
                }
              }
              return buffer.toString().trim();
            } catch (error) {
              return '搜索失败：$error';
            }
          },
        ),
      );
      tools.add(
        AgentTool(
          name: 'web_fetch',
          description: '读取指定网页的正文文字，用于核实细节或获取长内容。',
          parameters: const {
            'type': 'object',
            'properties': {
              'url': {'type': 'string', 'description': 'http/https 网页地址'},
            },
            'required': ['url'],
          },
          invoke: (args) async {
            try {
              final page = await _search.fetchPage('${args['url'] ?? ''}');
              final buffer = StringBuffer();
              if (page.title.isNotEmpty) buffer.writeln('标题：${page.title}');
              buffer.writeln('地址：${page.url}');
              buffer.writeln(page.text);
              return buffer.toString().trim();
            } catch (error) {
              return '读取网页失败：$error';
            }
          },
        ),
      );
    }

    await _lore.ensureLoaded();
    tools.add(
      AgentTool(
        name: 'lore_search',
        description:
            '检索当前挂载及全局资料库中的设定节点（人物、地点、事件、物品、组织、规则等），返回标题与内容节选。',
        parameters: const {
          'type': 'object',
          'properties': {
            'query': {'type': 'string', 'description': '检索关键词'},
            'limit': {
              'type': 'integer',
              'description': '最多返回条目数（默认 5）',
            },
          },
          'required': ['query'],
        },
        invoke: (args) async {
          try {
            return _searchLore(
              lore: _lore.document,
              sessionId: sessionId,
              query: '${args['query'] ?? ''}',
              limit: args['limit'] is num ? (args['limit'] as num).toInt() : 5,
            );
          } catch (error) {
            return '资料库检索失败：$error';
          }
        },
      ),
    );
    tools.add(
      AgentTool(
        name: 'memory_search',
        description: '检索本对话的长期记忆库（归档的旧长记忆与摘要），返回标题与内容节选。',
        parameters: const {
          'type': 'object',
          'properties': {
            'query': {'type': 'string', 'description': '检索关键词'},
            'limit': {
              'type': 'integer',
              'description': '最多返回条目数（默认 5）',
            },
          },
          'required': ['query'],
        },
        invoke: (args) async {
          try {
            return _searchMemory(
              lore: _lore.document,
              sessionId: sessionId,
              query: '${args['query'] ?? ''}',
              limit: args['limit'] is num ? (args['limit'] as num).toInt() : 5,
            );
          } catch (error) {
            return '记忆库检索失败：$error';
          }
        },
      ),
    );
    tools.add(
      AgentTool(
        name: 'dice_roll',
        description: '投掷骰子，如 1d20、2d6+3、4d6-1。用于需要随机判定的剧情。',
        parameters: const {
          'type': 'object',
          'properties': {
            'expression': {'type': 'string', 'description': '骰子表达式，例如 2d6+3'},
          },
          'required': ['expression'],
        },
        invoke: (args) async => _rollDice('${args['expression'] ?? '1d20'}'),
      ),
    );
    tools.add(
      AgentTool(
        name: 'current_time',
        description: '读取设备当前的本地日期、时间与星期。',
        parameters: const {'type': 'object', 'properties': <String, Object?>{}},
        invoke: (_) async {
          final now = DateTime.now();
          String two(int v) => v.toString().padLeft(2, '0');
          const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
          return '${now.year}-${two(now.month)}-${two(now.day)} '
              '${two(now.hour)}:${two(now.minute)} '
              '${weekdays[now.weekday - 1]}';
        },
      ),
    );

    // MCP 服务器工具
    for (final server in settings.enabledMcpServers) {
      try {
        final remote = await _listMcpTools(server);
        final prefix = sanitizeToolNamePart(server.name.trim().isNotEmpty ? server.name : server.id);
        for (final tool in remote) {
          final rawName = 'mcp_${prefix}_${sanitizeToolNamePart(tool.name)}';
          final name = rawName.length > 64 ? rawName.substring(0, 64) : rawName;
          if (tools.any((existing) => existing.name == name)) continue;
          final schema = tool.inputSchema;
          final parameters = schema['type'] == 'object'
              ? schema
              : const {'type': 'object', 'properties': <String, Object?>{}};
          tools.add(
            AgentTool(
              name: name,
              description: '[MCP:${server.name}] ${tool.description}'.trim(),
              parameters: parameters,
              invoke: (args) async {
                try {
                  final result = await callMcpToolOnce(server, tool.name, args);
                  final text = result.text.isEmpty ? '（无输出）' : result.text;
                  return result.isError ? 'MCP 工具报错：$text' : text;
                } catch (error) {
                  return 'MCP 调用失败：$error';
                }
              },
            ),
          );
        }
      } catch (_) {
        // 单个 MCP 服务器不可用不影响其他工具。
      }
    }
    return tools;
  }

  Future<List<McpToolInfo>> _listMcpTools(McpServerConfig server) async {
    final key = '${server.url}|${server.apiKey}|${server.transport.name}';
    final cached = _mcpToolCache[key];
    if (cached != null && DateTime.now().difference(cached.at) < _mcpCacheTtl) {
      return cached.tools;
    }
    try {
      final tools = await fetchMcpTools(server);
      _mcpToolCache[key] = (at: DateTime.now(), tools: tools);
      return tools;
    } catch (_) {
      // 失败的服务器短时间内不再重试，避免每轮生成都被超时拖慢。
      _mcpToolCache[key] = (at: DateTime.now(), tools: const []);
      rethrow;
    }
  }

  static List<String> _tokens(String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return const [];
    final parts = trimmed
        .split(RegExp(r'[\s,，。；;、/|]+'))
        .where((part) => part.isNotEmpty)
        .toList();
    return {trimmed, for (final p in parts) if (p.length >= 2) p}.toList();
  }

  static int _score(String haystack, List<String> tokens) {
    final text = haystack.toLowerCase();
    var score = 0;
    for (final token in tokens) {
      if (text.contains(token)) score += token.length >= 2 ? 3 : 1;
    }
    return score;
  }

  static String _excerpt(String text, int maxChars) {
    final single = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return single.length > maxChars ? '${single.substring(0, maxChars)}…' : single;
  }

  static String _searchLore({
    required LoreDocument lore,
    required String sessionId,
    required String query,
    required int limit,
  }) {
    final tokens = _tokens(query);
    if (tokens.isEmpty) return '请提供检索关键词。';
    final mounted = {for (final lib in lore.mountedLibraries(sessionId)) lib.id};
    final scored = <({int score, String line})>[];
    for (final library in lore.libraries) {
      final boost = mounted.contains(library.id) ? 1 : 0;
      for (final node in library.nodes) {
        final haystack = '${node.title} ${node.type} ${node.summary} ${node.content} ${node.tags.join(' ')}';
        final score = _score(haystack, tokens) + boost;
        if (score <= boost) continue;
        final body = node.summary.trim().isNotEmpty ? node.summary : node.content;
        scored.add((
          score: score,
          line: '- 【${node.type}】${node.title}（${library.name}）：${_excerpt(body, 220)}',
        ));
      }
    }
    if (scored.isEmpty) return '资料库中没有找到与「$query」相关的节点。';
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(limit.clamp(1, 12)).map((item) => item.line).join('\n');
  }

  static String _searchMemory({
    required LoreDocument lore,
    required String sessionId,
    required String query,
    required int limit,
  }) {
    final tokens = _tokens(query);
    if (tokens.isEmpty) return '请提供检索关键词。';
    final bank = lore.bankOrNull(sessionId);
    if (bank == null || bank.items.isEmpty) {
      return '本对话的记忆库还是空的。';
    }
    final scored = <({int score, LoreBankItem item})>[];
    for (final item in bank.items) {
      final haystack = '${item.title} ${item.content} ${item.tags.join(' ')}';
      var score = _score(haystack, tokens);
      if (item.pinned) score += 1;
      if (score <= 0) continue;
      scored.add((score: score, item: item));
    }
    if (scored.isEmpty) return '记忆库中没有找到与「$query」相关的条目。';
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored
        .take(limit.clamp(1, 12))
        .map((entry) {
          final range = entry.item.hasTurnRange
              ? '（楼层 ${entry.item.turnFrom}~${entry.item.turnTo}）'
              : '';
          return '- ${entry.item.title}$range：${_excerpt(entry.item.content, 220)}';
        })
        .join('\n');
  }

  static String _rollDice(String expression) {
    final match = RegExp(
      r'^\s*(\d{1,3})?\s*[dD]\s*(\d{1,4})\s*([+-]\s*\d{1,4})?\s*$',
    ).firstMatch(expression);
    if (match == null) {
      return '骰子表达式无效，请使用如 1d20、2d6+3 的形式。';
    }
    final count = int.tryParse(match.group(1) ?? '') ?? 1;
    final sides = int.tryParse(match.group(2) ?? '') ?? 0;
    if (count < 1 || count > 20 || sides < 2 || sides > 1000) {
      return '骰子数量需为 1-20，面数需为 2-1000。';
    }
    final modifierText = (match.group(3) ?? '').replaceAll(' ', '');
    final modifier = modifierText.isEmpty ? 0 : int.parse(modifierText);
    final random = Random();
    final rolls = [for (var i = 0; i < count; i++) random.nextInt(sides) + 1];
    final total = rolls.fold<int>(0, (sum, value) => sum + value) + modifier;
    final detail = modifier == 0
        ? rolls.join(' + ')
        : '${rolls.join(' + ')} ${modifier > 0 ? '+' : '-'} ${modifier.abs()}';
    return '${count}d$sides：[$detail] = $total';
  }
}
