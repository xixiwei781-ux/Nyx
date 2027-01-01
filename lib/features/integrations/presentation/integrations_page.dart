// 设置中心 · 网络搜索与 MCP：配置搜索 API、MCP 服务器，并开关主聊天模型工具调用。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';

import '../data/integration_store.dart';
import '../data/mcp_client.dart';
import '../data/web_search_service.dart';
import '../domain/models/integration_settings.dart';

class IntegrationsPage extends StatefulWidget {
  const IntegrationsPage({super.key});

  @override
  State<IntegrationsPage> createState() => _IntegrationsPageState();
}

class _IntegrationsPageState extends State<IntegrationsPage> {
  final _store = IntegrationStore.instance;
  final _searchService = WebSearchService();
  bool _testingSearch = false;
  String? _searchMessage;
  final Set<String> _mcpTesting = <String>{};
  final Map<String, String> _mcpStatus = <String, String>{};

  @override
  void initState() {
    super.initState();
    _store.ensureLoaded();
  }

  Future<void> _editSearch(SearchApiConfig current) async {
    final edited = await showModalBottomSheet<SearchApiConfig>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _SearchConfigSheet(initial: current),
    );
    if (edited == null) return;
    _store.update((settings) => settings.copyWith(search: edited));
    setState(() => _searchMessage = null);
  }

  Future<void> _testSearch(SearchApiConfig config) async {
    if (_testingSearch) return;
    setState(() {
      _testingSearch = true;
      _searchMessage = null;
    });
    try {
      final items = await _searchService.search(config, 'OpenAI', count: 2);
      if (!mounted) return;
      setState(() {
        _searchMessage = items.isEmpty
            ? '连接成功，但没有返回结果。'
            : '连接成功：${items.first.title}';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _searchMessage = '$error');
    } finally {
      if (mounted) setState(() => _testingSearch = false);
    }
  }

  Future<void> _editServer([McpServerConfig? existing]) async {
    final edited = await showModalBottomSheet<McpServerConfig>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _McpServerSheet(existing: existing),
    );
    if (edited == null) return;
    _store.update((settings) {
      final servers = [...settings.mcpServers];
      final index = servers.indexWhere((item) => item.id == edited.id);
      if (index >= 0) {
        servers[index] = edited;
      } else {
        servers.add(edited);
      }
      return settings.copyWith(mcpServers: servers);
    });
  }

  void _removeServer(McpServerConfig server) {
    _store.update(
      (settings) => settings.copyWith(
        mcpServers: [
          for (final item in settings.mcpServers)
            if (item.id != server.id) item,
        ],
      ),
    );
    setState(() => _mcpStatus.remove(server.id));
  }

  Future<void> _testServer(McpServerConfig server) async {
    if (_mcpTesting.contains(server.id)) return;
    setState(() {
      _mcpTesting.add(server.id);
      _mcpStatus.remove(server.id);
    });
    String message;
    try {
      final tools = await fetchMcpTools(server);
      message = tools.isEmpty
          ? '连接成功，但服务器没有提供工具。'
          : '连接成功，共 ${tools.length} 个工具：${tools.take(6).map((t) => t.name).join('、')}'
                '${tools.length > 6 ? ' …' : ''}';
    } catch (error) {
      message = '连接失败：$error';
    }
    if (!mounted) return;
    setState(() {
      _mcpTesting.remove(server.id);
      _mcpStatus[server.id] = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return NyxPageScaffold(
      title: s.text('网络搜索与 MCP', 'Web Search & MCP'),
      body: ListenableBuilder(
        listenable: _store,
        builder: (context, _) {
          if (!_store.loaded) {
            return const Center(child: CircularProgressIndicator());
          }
          final settings = _store.settings;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              _SectionCard(
                title: s.text('模型工具调用', 'Model Tool Calling'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SwitchListTile(
                      key: const Key('integrations-tools-enabled'),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      title: Text(
                        s.text('允许模型调用工具', 'Let the model use tools'),
                      ),
                      subtitle: Text(
                        s.text(
                          '启用后，主聊天可自动联网搜索、读取网页、检索资料库与记忆库、掷骰，并调用 MCP 工具；每轮最多循环若干次，最终正文仍照常流式显示。',
                          'When on, chat can search the web, fetch pages, search lore and memory, roll dice and call MCP tools, then stream the final reply.',
                        ),
                      ),
                      value: settings.toolsEnabled,
                      onChanged: (value) => _store.update(
                        (current) => current.copyWith(toolsEnabled: value),
                      ),
                    ),
                    Divider(height: 1, color: context.nyx.border.withValues(alpha: 0.4)),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      title: Text(s.text('每轮最大工具循环次数', 'Max tool rounds per turn')),
                      trailing: Text(
                        '${settings.maxToolRounds}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      onTap: () async {
                        final picked = await showNyxSelectSheet<int>(
                          context: context,
                          title: s.text('最大工具循环次数', 'Max tool rounds'),
                          selected: settings.maxToolRounds,
                          options: [
                            for (final value in [1, 2, 3, 4, 5, 6, 8])
                              NyxSelectOption(value: value, label: '$value 次'),
                          ],
                        );
                        if (picked != null) {
                          _store.update(
                            (current) => current.copyWith(maxToolRounds: picked),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _SectionCard(
                title: s.text('网络搜索 API', 'Web Search API'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListTile(
                      key: const Key('integrations-search-config'),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      title: Text(settings.search.provider.label),
                      subtitle: Text(
                        settings.search.isConfigured
                            ? s.text(
                                '已配置 · ${settings.search.effectiveEndpoint}',
                                'Configured · ${settings.search.effectiveEndpoint}',
                              )
                            : s.text(
                                '未配置（点右侧按钮填写 API Key / 端点）',
                                'Not configured (tap to set API key / endpoint)',
                              ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: IconButton(
                        key: const Key('integrations-search-edit'),
                        tooltip: s.text('编辑', 'Edit'),
                        onPressed: () => _editSearch(settings.search),
                        icon: const Icon(Icons.tune_rounded),
                      ),
                    ),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 4, bottom: 4),
                        child: OutlinedButton.icon(
                          key: const Key('integrations-search-test'),
                          onPressed:
                              _testingSearch ||
                                  !settings.search.isConfigured
                              ? null
                              : () => _testSearch(settings.search),
                          icon: _testingSearch
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.wifi_tethering_rounded, size: 18),
                          label: Text(s.text('测试搜索', 'Test search')),
                        ),
                      ),
                    ),
                    if (_searchMessage != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                        child: Text(
                          _searchMessage!,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: context.nyx.muted),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _SectionCard(
                title: s.text('MCP 服务器', 'MCP Servers'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (settings.mcpServers.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          s.text(
                            '还没有 MCP 服务器。支持 Streamable HTTP 与旧式 SSE 两种远程 MCP 端点，工具会以 mcp_服务器_工具 的名称提供给模型。',
                            'No MCP servers yet. Streamable HTTP and legacy SSE remote endpoints are supported; tools are exposed as mcp_server_tool.',
                          ),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: context.nyx.muted),
                        ),
                      ),
                    for (final server in settings.mcpServers)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _McpServerCard(
                          server: server,
                          testing: _mcpTesting.contains(server.id),
                          status: _mcpStatus[server.id],
                          onToggle: (value) => _store.update(
                            (current) => current.copyWith(
                              mcpServers: [
                                for (final item in current.mcpServers)
                                  if (item.id == server.id)
                                    item.copyWith(enabled: value)
                                  else
                                    item,
                              ],
                            ),
                          ),
                          onEdit: () => _editServer(server),
                          onDelete: () => _removeServer(server),
                          onTest: () => _testServer(server),
                        ),
                      ),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FilledButton.tonalIcon(
                        key: const Key('integrations-mcp-add'),
                        onPressed: () => _editServer(),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: Text(s.text('添加 MCP 服务器', 'Add MCP server')),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
          child: Text(
            title,
            style: theme.textTheme.labelMedium?.copyWith(
              color: nyx.muted,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          decoration: BoxDecoration(
            color: nyx.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: nyx.border.withValues(alpha: 0.7)),
          ),
          child: child,
        ),
      ],
    );
  }
}

class _McpServerCard extends StatelessWidget {
  const _McpServerCard({
    required this.server,
    required this.testing,
    required this.status,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
    required this.onTest,
  });

  final McpServerConfig server;
  final bool testing;
  final String? status;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onTest;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 6),
      decoration: BoxDecoration(
        color: nyx.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: nyx.border.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      server.name.trim().isEmpty ? server.id : server.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      server.url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: nyx.muted,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(value: server.enabled, onChanged: onToggle),
              IconButton(
                tooltip: NyxStrings.tr(context, '编辑', 'Edit'),
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 20),
              ),
              IconButton(
                tooltip: NyxStrings.tr(context, '删除', 'Delete'),
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
              ),
            ],
          ),
          Row(
            children: [
              TextButton.icon(
                onPressed: testing ? null : onTest,
                icon: testing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.wifi_tethering_rounded, size: 16),
                label: Text(NyxStrings.tr(context, '测试连接', 'Test connection')),
              ),
            ],
          ),
          if (status != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
              child: Text(
                status!,
                style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
              ),
            ),
        ],
      ),
    );
  }
}

class _SearchConfigSheet extends StatefulWidget {
  const _SearchConfigSheet({required this.initial});
  final SearchApiConfig initial;

  @override
  State<_SearchConfigSheet> createState() => _SearchConfigSheetState();
}

class _SearchConfigSheetState extends State<_SearchConfigSheet> {
  late SearchProviderKind _provider;
  late int _maxResults;
  late final TextEditingController _apiKey;
  late final TextEditingController _endpoint;

  @override
  void initState() {
    super.initState();
    _provider = widget.initial.provider;
    _maxResults = widget.initial.maxResults;
    _apiKey = TextEditingController(text: widget.initial.apiKey);
    _endpoint = TextEditingController(text: widget.initial.endpoint);
  }

  @override
  void dispose() {
    _apiKey.dispose();
    _endpoint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(
              s.text('网络搜索 API', 'Web Search API'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            NyxSelectField<SearchProviderKind>(
              label: s.text('服务商', 'Provider'),
              value: _provider,
              options: [
                for (final kind in SearchProviderKind.values)
                  NyxSelectOption(value: kind, label: kind.label),
              ],
              onChanged: (value) => setState(() => _provider = value),
            ),
            TextField(
              key: const Key('search-api-key'),
              controller: _apiKey,
              decoration: InputDecoration(
                labelText: s.text('API Key', 'API Key'),
                helperText: _provider.hint,
                helperMaxLines: 2,
              ),
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
            ),
            TextField(
              key: const Key('search-api-endpoint'),
              controller: _endpoint,
              decoration: InputDecoration(
                labelText: s.text('接口地址（可选）', 'Endpoint (optional)'),
                hintText: _provider.defaultEndpoint,
              ),
              autocorrect: false,
              enableSuggestions: false,
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.text('每次返回条数：$_maxResults', 'Results per search: $_maxResults'),
                  ),
                ),
                SizedBox(
                  width: 150,
                  child: Slider(
                    value: _maxResults.toDouble(),
                    min: 1,
                    max: 10,
                    divisions: 9,
                    label: '$_maxResults',
                    onChanged: (value) =>
                        setState(() => _maxResults = value.round()),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(s.text('取消', 'Cancel')),
                ),
                FilledButton(
                  key: const Key('search-config-save'),
                  onPressed: () => Navigator.of(context).pop(
                    SearchApiConfig(
                      provider: _provider,
                      apiKey: _apiKey.text.trim(),
                      endpoint: _endpoint.text.trim(),
                      maxResults: _maxResults,
                    ),
                  ),
                  child: Text(s.text('保存', 'Save')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _McpServerSheet extends StatefulWidget {
  const _McpServerSheet({this.existing});
  final McpServerConfig? existing;

  @override
  State<_McpServerSheet> createState() => _McpServerSheetState();
}

class _McpServerSheetState extends State<_McpServerSheet> {
  late final TextEditingController _name;
  late final TextEditingController _url;
  late final TextEditingController _apiKey;
  late McpTransport _transport;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _name = TextEditingController(text: existing?.name ?? '');
    _url = TextEditingController(text: existing?.url ?? '');
    _apiKey = TextEditingController(text: existing?.apiKey ?? '');
    _transport = existing?.transport ?? McpTransport.auto;
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final existing = widget.existing;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(
              existing == null
                  ? s.text('添加 MCP 服务器', 'Add MCP server')
                  : s.text('编辑 MCP 服务器', 'Edit MCP server'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            TextField(
              key: const Key('mcp-name'),
              controller: _name,
              decoration: InputDecoration(
                labelText: s.text('名称', 'Name'),
                hintText: s.text('如 search / memory / 我的工具', 'e.g. search / memory'),
              ),
            ),
            TextField(
              key: const Key('mcp-url'),
              controller: _url,
              decoration: InputDecoration(
                labelText: s.text('服务器地址（MCP 端点 URL）', 'Server URL (MCP endpoint)'),
                hintText: 'https://example.com/mcp',
              ),
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
            ),
            TextField(
              key: const Key('mcp-api-key'),
              controller: _apiKey,
              decoration: InputDecoration(
                labelText: s.text('Bearer Token（可选）', 'Bearer token (optional)'),
              ),
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
            ),
            NyxSelectField<McpTransport>(
              label: s.text('传输方式', 'Transport'),
              value: _transport,
              options: [
                for (final transport in McpTransport.values)
                  NyxSelectOption(value: transport, label: transport.label),
              ],
              onChanged: (value) => setState(() => _transport = value),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(s.text('取消', 'Cancel')),
                ),
                FilledButton(
                  key: const Key('mcp-save'),
                  onPressed: () {
                    final url = _url.text.trim();
                    if (url.isEmpty) return;
                    Navigator.of(context).pop(
                      McpServerConfig(
                        id: existing?.id ??
                            'mcp-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
                        name: _name.text.trim().isEmpty
                            ? url
                            : _name.text.trim(),
                        url: url,
                        apiKey: _apiKey.text.trim(),
                        enabled: existing?.enabled ?? true,
                        transport: _transport,
                      ),
                    );
                  },
                  child: Text(s.text('保存', 'Save')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
