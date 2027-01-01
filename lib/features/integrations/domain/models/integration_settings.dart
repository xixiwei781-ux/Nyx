// 第三方能力整合配置：网络搜索 API、MCP 服务器与主聊天工具调用开关。

enum SearchProviderKind { tavily, brave, serper, searxng }

extension SearchProviderKindInfo on SearchProviderKind {
  String get label => switch (this) {
    SearchProviderKind.tavily => 'Tavily',
    SearchProviderKind.brave => 'Brave Search',
    SearchProviderKind.serper => 'Serper (Google)',
    SearchProviderKind.searxng => 'SearXNG / 自定义',
  };

  String get defaultEndpoint => switch (this) {
    SearchProviderKind.tavily => 'https://api.tavily.com/search',
    SearchProviderKind.brave => 'https://api.search.brave.com/res/v1/web/search',
    SearchProviderKind.serper => 'https://google.serper.dev/search',
    SearchProviderKind.searxng => 'https://searx.be',
  };

  String get hint => switch (this) {
    SearchProviderKind.tavily => 'API Key（tvly-…），可留空用自建代理地址',
    SearchProviderKind.brave => 'X-Subscription-Token',
    SearchProviderKind.serper => 'X-API-KEY',
    SearchProviderKind.searxng => '自建实例通常无需 Key，格式 JSON 即可',
  };

  static SearchProviderKind parse(Object? value) {
    final name = value?.toString() ?? '';
    for (final kind in SearchProviderKind.values) {
      if (kind.name == name) return kind;
    }
    return SearchProviderKind.tavily;
  }
}

final class SearchApiConfig {
  const SearchApiConfig({
    this.provider = SearchProviderKind.tavily,
    this.apiKey = '',
    this.endpoint = '',
    this.maxResults = 5,
  });

  final SearchProviderKind provider;
  final String apiKey;

  /// 留空使用服务商默认地址；SearXNG 可填实例根地址或 /search 地址。
  final String endpoint;
  final int maxResults;

  bool get isConfigured =>
      provider == SearchProviderKind.searxng
          ? endpoint.trim().isNotEmpty
          : apiKey.trim().isNotEmpty;

  String get effectiveEndpoint =>
      endpoint.trim().isNotEmpty ? endpoint.trim() : provider.defaultEndpoint;

  SearchApiConfig copyWith({
    SearchProviderKind? provider,
    String? apiKey,
    String? endpoint,
    int? maxResults,
  }) => SearchApiConfig(
    provider: provider ?? this.provider,
    apiKey: apiKey ?? this.apiKey,
    endpoint: endpoint ?? this.endpoint,
    maxResults: (maxResults ?? this.maxResults).clamp(1, 10),
  );

  Map<String, Object?> toJson() => {
    'provider': provider.name,
    'apiKey': apiKey,
    'endpoint': endpoint,
    'maxResults': maxResults.clamp(1, 10),
  };

  factory SearchApiConfig.fromJson(Map<String, Object?> json) => SearchApiConfig(
    provider: SearchProviderKindInfo.parse(json['provider']),
    apiKey: json['apiKey'] is String ? json['apiKey']! as String : '',
    endpoint: json['endpoint'] is String ? json['endpoint']! as String : '',
    maxResults: json['maxResults'] is int
        ? (json['maxResults']! as int).clamp(1, 10)
        : 5,
  );
}

enum McpTransport { auto, streamableHttp, sse }

extension McpTransportLabel on McpTransport {
  String get label => switch (this) {
    McpTransport.auto => '自动（Streamable HTTP / SSE）',
    McpTransport.streamableHttp => 'Streamable HTTP',
    McpTransport.sse => 'SSE',
  };

  static McpTransport parse(Object? value) {
    for (final item in McpTransport.values) {
      if (item.name == value) return item;
    }
    return McpTransport.auto;
  }
}

final class McpServerConfig {
  const McpServerConfig({
    required this.id,
    required this.name,
    required this.url,
    this.apiKey = '',
    this.enabled = true,
    this.transport = McpTransport.auto,
  });

  final String id;
  final String name;
  final String url;

  /// 以 Bearer 方式附带在请求头；部分服务商也接受查询参数。
  final String apiKey;
  final bool enabled;
  final McpTransport transport;

  McpServerConfig copyWith({
    String? name,
    String? url,
    String? apiKey,
    bool? enabled,
    McpTransport? transport,
  }) => McpServerConfig(
    id: id,
    name: name ?? this.name,
    url: url ?? this.url,
    apiKey: apiKey ?? this.apiKey,
    enabled: enabled ?? this.enabled,
    transport: transport ?? this.transport,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'apiKey': apiKey,
    'enabled': enabled,
    'transport': transport.name,
  };

  factory McpServerConfig.fromJson(Map<String, Object?> json) => McpServerConfig(
    id: json['id'] is String && (json['id']! as String).isNotEmpty
        ? json['id']! as String
        : 'mcp-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
    name: json['name'] is String ? json['name']! as String : '',
    url: json['url'] is String ? json['url']! as String : '',
    apiKey: json['apiKey'] is String ? json['apiKey']! as String : '',
    enabled: json['enabled'] is bool ? json['enabled']! as bool : true,
    transport: McpTransportLabel.parse(json['transport']),
  );
}

final class IntegrationSettings {
  IntegrationSettings({
    this.search = const SearchApiConfig(),
    List<McpServerConfig> mcpServers = const [],
    this.toolsEnabled = false,
    this.maxToolRounds = 4,
  }) : mcpServers = List.unmodifiable(mcpServers);

  final SearchApiConfig search;
  final List<McpServerConfig> mcpServers;

  /// 是否把工具（网络搜索 / 网页读取 / 资料库 / 记忆库 / MCP）暴露给主聊天模型。
  final bool toolsEnabled;
  final int maxToolRounds;

  List<McpServerConfig> get enabledMcpServers =>
      [for (final server in mcpServers) if (server.enabled && server.url.trim().isNotEmpty) server];

  IntegrationSettings copyWith({
    SearchApiConfig? search,
    List<McpServerConfig>? mcpServers,
    bool? toolsEnabled,
    int? maxToolRounds,
  }) => IntegrationSettings(
    search: search ?? this.search,
    mcpServers: mcpServers ?? this.mcpServers,
    toolsEnabled: toolsEnabled ?? this.toolsEnabled,
    maxToolRounds: (maxToolRounds ?? this.maxToolRounds).clamp(1, 8),
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'search': search.toJson(),
    'mcpServers': [for (final server in mcpServers) server.toJson()],
    'toolsEnabled': toolsEnabled,
    'maxToolRounds': maxToolRounds.clamp(1, 8),
  };

  factory IntegrationSettings.fromJson(Map<String, Object?> json) => IntegrationSettings(
    search: json['search'] is Map
        ? SearchApiConfig.fromJson(Map<String, Object?>.from(json['search']! as Map))
        : const SearchApiConfig(),
    mcpServers: [
      if (json['mcpServers'] is List)
        for (final item in json['mcpServers']! as List)
          if (item is Map)
            McpServerConfig.fromJson(Map<String, Object?>.from(item)),
    ],
    toolsEnabled: json['toolsEnabled'] is bool ? json['toolsEnabled']! as bool : false,
    maxToolRounds: json['maxToolRounds'] is int
        ? (json['maxToolRounds']! as int).clamp(1, 8)
        : 4,
  );
}
