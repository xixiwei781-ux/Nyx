// 资料库页面：库列表、图视图（蛛网/时间线/分群/径向）、列表、节点编辑、从世界书导入与挂载。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';

import '../data/lore_store.dart';
import '../domain/lore_layout.dart';
import '../domain/lore_models.dart';
import '../domain/lore_recall.dart' show clipText;
import 'lore_graph_view.dart';

class LoreLibraryPage extends StatefulWidget {
  const LoreLibraryPage({
    super.key,
    this.resources,
    this.sessionId,
    this.memoryRepository,
  });

  final ResourceCatalogRepository? resources;
  final String? sessionId;
  final MemoryRepository? memoryRepository;

  @override
  State<LoreLibraryPage> createState() => _LoreLibraryPageState();
}

class _LoreLibraryPageState extends State<LoreLibraryPage> {
  final LoreStore _store = LoreStore.instance;
  final TextEditingController _searchCtrl = TextEditingController();
  LoreLayoutMode _layout = LoreLayoutMode.web;
  String? _libraryId;
  String? _selectedNodeId;
  String _query = '';
  String _layoutCacheKey = '';
  Map<String, Offset> _layoutCache = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_store.ensureLoaded());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Map<String, Offset> _positionsFor(LoreLibrary library) {
    final key =
        '${library.id}|${library.updatedAt}|${library.nodes.length}|${library.edges.length}|${_layout.name}|${_selectedNodeId ?? ''}';
    if (key == _layoutCacheKey) return _layoutCache;
    final computed = layoutLoreGraph(
      nodes: library.nodes,
      edges: library.edges,
      mode: _layout,
      focusId: _selectedNodeId,
    );
    _layoutCacheKey = key;
    _layoutCache = computed;
    return computed;
  }

  Future<String?> _promptText({
    required String title,
    String initial = '',
    String hint = '',
  }) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 1,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result?.trim();
  }

  Future<void> _showMessage(String text) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('好'),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 库管理

  Future<void> _createLibrary() async {
    final name = await _promptText(title: '新建资料库', hint: '资料库名称');
    if (name == null) return;
    final library = LoreLibrary(name: name.isEmpty ? '新资料库' : name);
    await _store.mutate((doc) => doc.libraries.add(library));
    if (mounted) {
      setState(() {
        _libraryId = library.id;
        _selectedNodeId = null;
      });
    }
  }

  Future<void> _renameLibrary(LoreLibrary library) async {
    final name = await _promptText(title: '重命名资料库', initial: library.name);
    if (name == null || name.isEmpty) return;
    await _store.mutate((doc) {
      final target = doc.libraryById(library.id);
      if (target != null) target.name = name;
    });
  }

  Future<void> _deleteLibrary(LoreLibrary library) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除资料库'),
        content: Text('删除「${library.name}」及其 ${library.nodes.length} 个节点？对话内已挂载的引用也会失效。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _store.mutate((doc) => doc.libraries.removeWhere((lib) => lib.id == library.id));
    if (mounted) {
      setState(() {
        if (_libraryId == library.id) _libraryId = null;
        _selectedNodeId = null;
      });
    }
  }

  Future<void> _importFromWorldbook(LoreLibrary library) async {
    final resources = widget.resources;
    if (resources == null) {
      await _showMessage('当前入口没有世界书仓库，请从「工坊 → 资料库」进入再导入。');
      return;
    }
    List<CatalogResource> books;
    try {
      final snapshot = await resources.read();
      books = snapshot.resources(ResourceKind.worldbook);
    } catch (_) {
      await _showMessage('读取世界书列表失败。');
      return;
    }
    if (books.isEmpty) {
      await _showMessage('还没有世界书，先在工坊里导入或新建一本。');
      return;
    }
    if (!mounted) return;
    final picked = await showModalBottomSheet<Worldbook>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text('选择要导入为节点的世界书', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          for (final item in books.whereType<Worldbook>())
            ListTile(
              title: Text(item.name.isEmpty ? '未命名世界书' : item.name),
              subtitle: Text('${item.entries.length} 个条目'),
              onTap: () => Navigator.of(ctx).pop(item),
            ),
        ],
      ),
    );
    if (picked == null) return;
    var added = 0;
    await _store.mutate((doc) {
      final target = doc.libraryById(library.id);
      if (target == null) return;
      final known = {
        for (final node in target.nodes)
          if (node.wbEntryId.isNotEmpty) node.wbEntryId,
      };
      for (final entry in picked.entries) {
        final content = entry.content.trim();
        if (!entry.enabled || content.isEmpty) continue;
        if (!known.add(entry.id)) continue;
        final title = entry.name.trim().isNotEmpty
            ? entry.name.trim()
            : clipText(content, 18);
        target.nodes.add(
          LoreNode(
            type: '世界书',
            title: title,
            summary: clipText(content.replaceAll('\n', ' '), 90),
            content: content,
            tags: entry.keys,
            wbBookId: picked.id,
            wbEntryId: entry.id,
            position: target.nodes.length,
          ),
        );
        added++;
      }
      if (!target.worldbookIds.contains(picked.id)) {
        target.worldbookIds.add(picked.id);
      }
    });
    await _showMessage('已导入 $added 个条目为节点。');
  }

  Future<void> _setChatMount(LoreLibrary library, bool mounted) async {
    final chatId = widget.sessionId;
    if (chatId == null) return;
    if (mounted) {
      final doc = _store.document;
      final active = doc.libraries
          .where((lib) => lib.id != library.id && lib.mountedFor(chatId))
          .length;
      if (active >= doc.settings.maxMounted) {
        await _showMessage('同时挂载的资料库已达上限（${doc.settings.maxMounted}），可在菜单的召回设置里调高。');
        return;
      }
    }
    await _store.mutate((doc) {
      final target = doc.libraryById(library.id);
      if (target == null) return;
      target.chatOverrides[chatId] = mounted;
    });
  }

  Future<void> _toggleDefaultMount(LoreLibrary library) async {
    await _store.mutate((doc) {
      final target = doc.libraryById(library.id);
      if (target == null) return;
      target.defaultMounted = !target.defaultMounted;
      final chatId = widget.sessionId;
      if (chatId != null) target.chatOverrides.remove(chatId);
    });
  }

  Future<void> _openSettings() async {
    final settings = _store.document.settings;
    final keys = <String, String>{
      'libTopK': '${settings.libTopK}',
      'libBudgetChars': '${settings.libBudgetChars}',
      'libNodeMaxChars': '${settings.libNodeMaxChars}',
      'memTopK': '${settings.memTopK}',
      'memBudgetChars': '${settings.memBudgetChars}',
      'memOriginalBudgetChars': '${settings.memOriginalBudgetChars}',
      'archiveThreshold': '${settings.archiveThreshold}',
      'archiveKeep': '${settings.archiveKeep}',
      'maxMounted': '${settings.maxMounted}',
    };
    final labels = <String, String>{
      'libTopK': '资料库召回节点上限',
      'libBudgetChars': '资料库注入字数预算',
      'libNodeMaxChars': '单节点正文最多字数',
      'memTopK': '记忆库激活条数上限',
      'memBudgetChars': '记忆库注入字数预算',
      'memOriginalBudgetChars': '原文展回字数预算',
      'archiveThreshold': '长期记忆满 N 条自动归档',
      'archiveKeep': '归档后保留最近条数',
      'maxMounted': '同时挂载资料库上限',
    };
    final controllers = {
      for (final entry in keys.entries) entry.key: TextEditingController(text: entry.value),
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('召回与预算设置'),
        content: SizedBox(
          width: 320,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final entry in keys.keys)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TextField(
                      controller: controllers[entry],
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: labels[entry],
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    int intOf(String key, int fallback) =>
        int.tryParse(controllers[key]?.text.trim() ?? '') ?? fallback;
    if (ok == true) {
      final next = settings.copyWith(
        libTopK: intOf('libTopK', settings.libTopK),
        libBudgetChars: intOf('libBudgetChars', settings.libBudgetChars),
        libNodeMaxChars: intOf('libNodeMaxChars', settings.libNodeMaxChars),
        memTopK: intOf('memTopK', settings.memTopK),
        memBudgetChars: intOf('memBudgetChars', settings.memBudgetChars),
        memOriginalBudgetChars: intOf(
          'memOriginalBudgetChars',
          settings.memOriginalBudgetChars,
        ),
        archiveThreshold: intOf('archiveThreshold', settings.archiveThreshold),
        archiveKeep: intOf('archiveKeep', settings.archiveKeep),
        maxMounted: intOf('maxMounted', settings.maxMounted),
      );
      await _store.mutate((doc) => doc.settings = LoreSettings.fromJson(next.toJson()));
    }
    for (final controller in controllers.values) {
      controller.dispose();
    }
  }

  // ---------------------------------------------------------------------------
  // 节点编辑

  Future<void> _editNode(LoreLibrary library, LoreNode? existingNode) async {
    final titleCtrl = TextEditingController(text: existingNode?.title ?? '');
    final summaryCtrl = TextEditingController(text: existingNode?.summary ?? '');
    final contentCtrl = TextEditingController(text: existingNode?.content ?? '');
    final tagsCtrl = TextEditingController(text: existingNode?.tags.join(', ') ?? '');
    final positionCtrl = TextEditingController(text: '${existingNode?.position ?? library.nodes.length}');
    var type = existingNode?.type ?? loreNodeTypes.last;
    final theme = Theme.of(context);
    final existingEdges = existingNode == null
        ? const <LoreEdge>[]
        : [
            for (final edge in library.edges)
              if (edge.from == existingNode.id || edge.to == existingNode.id) edge,
          ];
    String nodeTitle(String id) => library.nodeById(id)?.title ?? id;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  existingNode == null ? '新建节点' : '编辑节点',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: '标题',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final option in loreNodeTypes)
                      ChoiceChip(
                        label: Text(option),
                        selected: type == option,
                        onSelected: (_) => setSheet(() => type = option),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: summaryCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: '摘要（给检索命中的短卡）',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: contentCtrl,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: '正文',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: tagsCtrl,
                  decoration: const InputDecoration(
                    labelText: '标签（逗号分隔）',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: positionCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '时间线顺序（数字越小越早）',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                if (existingEdges.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text('关联', style: theme.textTheme.labelLarge),
                  for (final edge in existingEdges)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${nodeTitle(edge.from)} —${edge.label}→ ${nodeTitle(edge.to)}',
                      ),
                      trailing: IconButton(
                        tooltip: '删除关联',
                        icon: const Icon(Icons.link_off, size: 20),
                        onPressed: () async {
                          await _store.mutate((doc) {
                            final lib = doc.libraryById(library.id);
                            lib?.edges.removeWhere((item) => item.id == edge.id);
                          });
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        },
                      ),
                    ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    if (existingNode != null)
                      TextButton.icon(
                        onPressed: () async {
                          final targetId = await _pickNode(library, exclude: existingNode.id);
                          if (targetId == null) return;
                          final label = await _pickEdgeLabel();
                          if (label == null) return;
                          await _store.mutate((doc) {
                            final lib = doc.libraryById(library.id);
                            lib?.edges.add(
                              LoreEdge(from: existingNode.id, to: targetId, label: label),
                            );
                          });
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        },
                        icon: const Icon(Icons.link, size: 18),
                        label: const Text('添加关联'),
                      ),
                    const Spacer(),
                    if (existingNode != null)
                      TextButton(
                        onPressed: () async {
                          await _store.mutate((doc) {
                            final lib = doc.libraryById(library.id);
                            if (lib == null) return;
                            lib.nodes.removeWhere((item) => item.id == existingNode.id);
                            lib.edges.removeWhere(
                              (edge) => edge.from == existingNode.id || edge.to == existingNode.id,
                            );
                          });
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        },
                        child: const Text('删除节点'),
                      ),
                    FilledButton(
                      onPressed: () async {
                        final title = titleCtrl.text.trim();
                        if (title.isEmpty) return;
                        final tags = [
                          for (final part in tagsCtrl.text.split(RegExp(r'[,，]')))
                            if (part.trim().isNotEmpty) part.trim(),
                        ];
                        final position = int.tryParse(positionCtrl.text.trim());
                        await _store.mutate((doc) {
                          final lib = doc.libraryById(library.id);
                          if (lib == null) return;
                          if (existingNode == null) {
                            lib.nodes.add(
                              LoreNode(
                                type: type,
                                title: title,
                                summary: summaryCtrl.text.trim(),
                                content: contentCtrl.text.trim(),
                                tags: tags,
                                position: position ?? lib.nodes.length,
                              ),
                            );
                          } else {
                            final index = lib.nodes.indexWhere((item) => item.id == existingNode.id);
                            if (index < 0) return;
                            lib.nodes[index] = existingNode.copyWith(
                              type: type,
                              title: title,
                              summary: summaryCtrl.text.trim(),
                              content: contentCtrl.text.trim(),
                              tags: tags,
                              position: position ?? existingNode.position,
                            );
                          }
                        });
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      },
                      child: const Text('保存'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    titleCtrl.dispose();
    summaryCtrl.dispose();
    contentCtrl.dispose();
    tagsCtrl.dispose();
    positionCtrl.dispose();
  }

  Future<String?> _pickNode(LoreLibrary library, {required String exclude}) {
    final candidates = [
      for (final node in library.nodes)
        if (node.id != exclude) node,
    ];
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text('选择关联节点', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          for (final node in candidates)
            ListTile(
              dense: true,
              leading: CircleAvatar(
                radius: 7,
                backgroundColor: loreTypeColor(node.type),
              ),
              title: Text(node.title),
              subtitle: Text(node.type),
              onTap: () => Navigator.of(ctx).pop(node.id),
            ),
          if (candidates.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('没有其它节点可以关联。'),
            ),
        ],
      ),
    );
  }

  Future<String?> _pickEdgeLabel() {
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text('选择关系', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          for (final label in loreEdgeLabels)
            ListTile(
              dense: true,
              title: Text(label),
              onTap: () => Navigator.of(ctx).pop(label),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 界面

  Widget _menu(LoreLibrary? library) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert),
      onSelected: (value) async {
        switch (value) {
          case 'new':
            await _createLibrary();
          case 'rename':
            if (library != null) await _renameLibrary(library);
          case 'import':
            if (library != null) await _importFromWorldbook(library);
          case 'settings':
            await _openSettings();
          case 'delete':
            if (library != null) await _deleteLibrary(library);
        }
      },
      itemBuilder: (context) => [
        const PopupMenuItem(value: 'new', child: Text('新建资料库')),
        if (library != null) const PopupMenuItem(value: 'rename', child: Text('重命名当前库')),
        if (library != null) const PopupMenuItem(value: 'import', child: Text('从世界书导入条目')),
        const PopupMenuItem(value: 'settings', child: Text('召回与预算设置')),
        if (library != null) const PopupMenuItem(value: 'delete', child: Text('删除当前库')),
      ],
    );
  }

  Widget _libraryChip(LoreLibrary library, bool selected, int index) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text('${library.name}（${library.nodes.length}）'),
        selected: selected,
        onSelected: (_) {
          setState(() {
            _libraryId = library.id;
            _selectedNodeId = null;
          });
        },
      ),
    );
  }

  Widget _mountBar(LoreLibrary library) {
    final chatId = widget.sessionId!;
    final mounted = library.mountedFor(chatId);
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                mounted
                    ? '本对话已挂载「${library.name}」${library.chatOverrides.containsKey(chatId) ? '（手动覆盖）' : ''}'
                    : '本对话未挂载「${library.name}」',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ),
            Switch(
              value: mounted,
              onChanged: (value) => _setChatMount(library, value),
            ),
            TextButton(
              onPressed: () => _toggleDefaultMount(library),
              child: Text(library.defaultMounted ? '取消常驻' : '常驻所有对话'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _graphArea(LoreLibrary library) {
    if (library.nodes.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            '这个库还没有节点。\n点右下角 + 新建节点，或从右上角菜单「从世界书导入条目」。',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    if (_layout != LoreLayoutMode.list) {
      return LoreGraphView(
        library: library,
        positions: _positionsFor(library),
        selectedNodeId: _selectedNodeId,
        query: _query,
        onSelect: (id) {
          if (id == null) {
            setState(() => _selectedNodeId = null);
            return;
          }
          setState(() => _selectedNodeId = id);
          final node = library.nodeById(id);
          if (node != null) unawaited(_editNode(library, node));
        },
      );
    }
    // 列表模式
    final queryLower = _query.trim().toLowerCase();
    final visible = [
      for (final node in library.nodes)
        if (queryLower.isEmpty ||
            node.title.toLowerCase().contains(queryLower) ||
            node.tags.any((tag) => tag.toLowerCase().contains(queryLower)) ||
            node.content.toLowerCase().contains(queryLower))
          node,
    ];
    if (visible.isEmpty) {
      return const Center(child: Text('没有匹配的节点。'));
    }
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 80),
      itemCount: visible.length,
      separatorBuilder: (_, _) => const Divider(height: 0.6),
      itemBuilder: (context, index) {
        final node = visible[index];
        final degree = library.edges
            .where((edge) => edge.from == node.id || edge.to == node.id)
            .length;
        return ListTile(
          leading: CircleAvatar(radius: 8, backgroundColor: loreTypeColor(node.type)),
          title: Text(node.title),
          subtitle: Text(
            '${node.type} · 关联 $degree'
            '${node.summary.trim().isEmpty ? '' : ' · ${clipText(node.summary, 40)}'}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => _editNode(library, node),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        if (!_store.loaded) {
          return const NyxPageScaffold(
            title: '资料库',
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final doc = _store.document;
        final libraries = doc.libraries;
        final library =
            doc.libraryById(_libraryId ?? '') ??
            (libraries.isEmpty ? null : libraries.first);
        return NyxPageScaffold(
          title: '资料库',
          actions: [_menu(library)],
          floatingActionButton: library == null
              ? null
              : FloatingActionButton(
                  tooltip: '新建节点',
                  onPressed: () => _editNode(library, null),
                  child: const Icon(Icons.add),
                ),
          body: library == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('还没有资料库', style: TextStyle(fontSize: 16)),
                        const SizedBox(height: 8),
                        const Text(
                          '资料库是跨对话的节点—关系网：可手写、可从世界书导入，\n挂载到对话后按关键词与关系自动召回。',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _createLibrary,
                          icon: const Icon(Icons.add),
                          label: const Text('新建资料库'),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    SizedBox(
                      height: 48,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                        children: [
                          for (var i = 0; i < libraries.length; i++)
                            _libraryChip(libraries[i], identical(libraries[i], library), i),
                          ActionChip(
                            avatar: const Icon(Icons.add, size: 16),
                            label: const Text('新建'),
                            onPressed: _createLibrary,
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (value) => setState(() => _query = value),
                        decoration: const InputDecoration(
                          isDense: true,
                          prefixIcon: Icon(Icons.search, size: 18),
                          hintText: '搜索节点（标题/标签/正文）',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                      child: NyxSegmentedControl<LoreLayoutMode>(
                        compact: true,
                        scrollable: true,
                        selected: _layout,
                        onChanged: (mode) => setState(() => _layout = mode),
                        segments: [
                          for (final mode in LoreLayoutMode.values)
                            NyxSegment<LoreLayoutMode>(
                              value: mode,
                              label: mode.zhLabel,
                            ),
                        ],
                      ),
                    ),
                    Expanded(child: _graphArea(library)),
                    if (widget.sessionId != null) _mountBar(library),
                  ],
                ),
        );
      },
    );
  }
}
