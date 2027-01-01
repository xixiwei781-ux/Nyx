// 对话内的「资料库 · 记忆库」页签：挂载资料库、查看/管理本对话的记忆库与未归档长期记忆。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';

import '../data/lore_store.dart';
import '../domain/lore_models.dart';
import '../domain/lore_recall.dart';
import 'lore_library_page.dart';

class LoreSessionTab extends StatefulWidget {
  const LoreSessionTab({
    super.key,
    required this.sessionId,
    required this.memoryRepository,
  });

  final String sessionId;
  final MemoryRepository memoryRepository;

  @override
  State<LoreSessionTab> createState() => _LoreSessionTabState();
}

class _LoreSessionTabState extends State<LoreSessionTab> {
  final LoreStore _store = LoreStore.instance;
  List<MemoryEntry> _entries = const [];
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    try {
      await _store.ensureLoaded();
      final entries = await widget.memoryRepository.loadEntries(widget.sessionId);
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _reload();
  }

  Future<void> _editBankItem(LoreBankItem item) async {
    final ctrl = TextEditingController(text: item.content);
    final titleCtrl = TextEditingController(text: item.title);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('编辑记忆库条目'),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: '标题', isDense: true),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: ctrl,
                maxLines: 6,
                decoration: const InputDecoration(labelText: '内容', isDense: true),
              ),
            ],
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
    if (saved == true) {
      await _store.mutate((doc) {
        final bank = doc.bankOf(widget.sessionId);
        final index = bank.items.indexWhere((it) => it.id == item.id);
        if (index < 0) return;
        bank.items[index] = bank.items[index].copyWith(
          title: titleCtrl.text.trim(),
          content: ctrl.text.trim(),
        );
      });
    }
    ctrl.dispose();
    titleCtrl.dispose();
  }

  Future<void> _archiveOld() async {
    final count = await LoreRecall.syncMemoryBank(
      store: _store,
      memory: widget.memoryRepository,
      sessionId: widget.sessionId,
      force: true,
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(count > 0 ? '已归档 $count 条长期记忆到记忆库' : '没有可归档的长期记忆')),
    );
  }

  Future<void> _archiveSingle(MemoryEntry entry) async {
    await LoreRecall.archiveEntry(
      store: _store,
      memory: widget.memoryRepository,
      sessionId: widget.sessionId,
      entry: entry,
    );
  }

  Widget _sectionTitle(BuildContext context, String text, {String? trailing}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          if (trailing != null)
            Text(trailing, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading || !_store.loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    final doc = _store.document;
    final settings = doc.settings;
    final bank = doc.bankOrNull(widget.sessionId);
    final bankItems = bank?.items ?? const <LoreBankItem>[];
    final libraries = doc.libraries;

    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            Text(
              '记忆库：长期记忆满 ${settings.archiveThreshold} 条自动把最旧的搬进本对话专属的记忆库；'
              '越久远的条目需要更高的相似度、权重更低；每轮最多激活 ${settings.memTopK} 条，'
              '命中足够高时自动展回对应楼层原文（${settings.memOriginalBudgetChars} 字以内）。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                FilledButton.icon(
                  onPressed: _busy
                      ? null
                      : () => unawaited(
                          Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) => LoreLibraryPage(
                                sessionId: widget.sessionId,
                                memoryRepository: widget.memoryRepository,
                              ),
                            ),
                          ),
                        ),
                  icon: const Icon(Icons.account_tree_outlined, size: 18),
                  label: const Text('打开资料库'),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: _busy ? null : () => _run(_archiveOld),
                  child: const Text('归档旧长记忆'),
                ),
              ],
            ),
            _sectionTitle(context, '挂载的资料库', trailing: '共 ${libraries.length} 个'),
            if (libraries.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('还没有资料库。点「打开资料库」新建，或从世界书导入条目。'),
              )
            else
              for (final library in libraries)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.auto_stories_outlined, size: 20),
                  title: Text(library.name),
                  subtitle: Text(
                    library.mountedFor(widget.sessionId)
                        ? '已挂载${library.chatOverrides.containsKey(widget.sessionId) ? '（手动覆盖）' : library.defaultMounted ? '（常驻默认）' : ''}'
                        : '未挂载',
                  ),
                  trailing: Switch(
                    value: library.mountedFor(widget.sessionId),
                    onChanged: (value) => unawaited(
                      _store.mutate((doc) {
                        final lib = doc.libraryById(library.id);
                        lib?.chatOverrides[widget.sessionId] = value;
                      }),
                    ),
                  ),
                  onTap: () => unawaited(
                    _store.mutate((doc) {
                      final lib = doc.libraryById(library.id);
                      if (lib == null) return;
                      lib.defaultMounted = !lib.defaultMounted;
                      lib.chatOverrides.remove(widget.sessionId);
                    }),
                  ),
                ),
            _sectionTitle(context, '记忆库（本对话）', trailing: '${bankItems.length} 条'),
            if (bankItems.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('记忆库还是空的：长期记忆条数达到阈值会自动归档，也可以点「归档旧长记忆」。'),
              )
            else
              for (final item in bankItems.reversed)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    item.pinned ? Icons.push_pin : Icons.inventory_2_outlined,
                    size: 20,
                  ),
                  title: Text(item.title.isEmpty ? clipText(item.content, 24) : item.title),
                  subtitle: Text(
                    [
                      clipText(item.content.replaceAll('\n', ' '), 90),
                      if (item.hasTurnRange) '楼层 ${item.turnFrom}~${item.turnTo}',
                    ].join('\n'),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: item.pinned ? '取消置顶' : '置顶',
                        icon: Icon(
                          item.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                          size: 20,
                        ),
                        onPressed: () => unawaited(
                          _store.mutate((doc) {
                            final b = doc.bankOf(widget.sessionId);
                            final index = b.items.indexWhere((it) => it.id == item.id);
                            if (index < 0) return;
                            b.items[index] = b.items[index].copyWith(
                              pinned: !item.pinned,
                            );
                          }),
                        ),
                      ),
                      IconButton(
                        tooltip: '删除',
                        icon: const Icon(Icons.delete_outline, size: 20),
                        onPressed: () => unawaited(
                          _store.mutate((doc) {
                            doc.bankOf(widget.sessionId).items.removeWhere(
                              (it) => it.id == item.id,
                            );
                          }),
                        ),
                      ),
                    ],
                  ),
                  onTap: () => unawaited(_editBankItem(item)),
                ),
            _sectionTitle(context, '未归档的长期记忆', trailing: '${_entries.length} 条'),
            if (_entries.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('暂无长期记忆。对话里自动摘要或手动添加后，这里会列出条目。'),
              )
            else
              for (final entry in _entries.reversed)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.psychology_outlined, size: 20),
                  title: Text(clipText(entry.content.replaceAll('\n', ' '), 60)),
                  subtitle: Text(
                    entry.turnRange == null
                        ? (entry.pinned ? '置顶' : '手动条目')
                        : '楼层 ${entry.turnRange!.from}~${entry.turnRange!.to}',
                  ),
                  trailing: TextButton(
                    onPressed: _busy ? null : () => _run(() => _archiveSingle(entry)),
                    child: const Text('归档'),
                  ),
                ),
          ],
        );
      },
    );
  }
}
