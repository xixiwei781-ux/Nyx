// 资料库节点与每对话记忆库的检索、长期记忆归档与原文展回，输出注入用的文本块。
import 'dart:math' as math;

import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';

import '../../stories/domain/models/chat_session.dart';
import 'package:nyx/features/copies/data/chat_copy_store.dart';
import 'package:nyx/features/copies/domain/services/copy_patch.dart';
import '../data/lore_store.dart';
import 'lore_models.dart';

final class LoreTermSet {
  const LoreTermSet(this.terms);

  final Set<String> terms;

  static final _ascii = RegExp(r'[A-Za-z][A-Za-z0-9_-]{1,24}');
  static final _cjkRun = RegExp(r'[\u4e00-\u9fff]+');
  static final _stop = {
    '的', '了', '是', '我', '你', '他', '她', '它', '们', '这', '那', '在', '和',
    '与', '就', '都', '也', '很', '有', '不', '人', '上', '下', '中', '里', '说',
    '要', '去', '会', '着', '看', '好', '自己', '什么', '怎么', '一个', '这个',
  };

  factory LoreTermSet.parse(String text) {
    final terms = <String>{};
    for (final match in _ascii.allMatches(text)) {
      terms.add(match.group(0)!.toLowerCase());
    }
    for (final match in _cjkRun.allMatches(text)) {
      final run = match.group(0)!;
      if (run.length <= 2) {
        if (!_stop.contains(run)) terms.add(run);
        continue;
      }
      for (var i = 0; i + 1 < run.length; i++) {
        final bigram = run.substring(i, i + 2);
        if (_stop.contains(bigram)) continue;
        terms.add(bigram);
      }
      if (run.length <= 4 && !_stop.contains(run)) terms.add(run);
    }
    if (terms.length > 120) {
      return LoreTermSet(terms.take(120).toSet());
    }
    return LoreTermSet(terms);
  }

  bool get isEmpty => terms.isEmpty;

  /// 覆盖率：命中词数占查询词数的比例，另加长词命中的少量加成。
  double coverage(String haystack) {
    if (terms.isEmpty || haystack.isEmpty) return 0;
    final lower = haystack.toLowerCase();
    var hits = 0;
    var weight = 0.0;
    for (final term in terms) {
      if (lower.contains(term)) {
        hits++;
        weight += term.length >= 3 ? 1.4 : 1.0;
      }
    }
    if (hits == 0) return 0;
    final ratio = hits / terms.length;
    final bonus = math.min(0.2, weight / terms.length * 0.08);
    return (ratio + bonus).clamp(0.0, 1.0);
  }
}

String clipText(String text, int maxChars) {
  final trimmed = text.trim();
  if (maxChars <= 0 || trimmed.isEmpty) return '';
  if (trimmed.length <= maxChars) return trimmed;
  if (maxChars == 1) return '…';
  var end = maxChars - 1;
  final unit = trimmed.codeUnitAt(end - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) end--;
  return '${trimmed.substring(0, end)}…';
}

final class LoreRecallHit {
  const LoreRecallHit({
    required this.node,
    required this.score,
    this.viaLabel = '',
    this.direct = true,
  });

  final LoreNode node;
  final double score;
  final String viaLabel;
  final bool direct;
}

final class LoreRecallDirectives {
  const LoreRecallDirectives({this.memoryKeys = const [], this.libraryKeys = const []});

  final List<String> memoryKeys;
  final List<String> libraryKeys;

  bool get isEmpty => memoryKeys.isEmpty && libraryKeys.isEmpty;

  static final _pattern = RegExp(r'\[\[recall:([^\]]+)\]\]', caseSensitive: false);

  factory LoreRecallDirectives.parse(String text) {
    if (text.isEmpty) return const LoreRecallDirectives();
    final source = text.length > 4096 ? text.substring(text.length - 4096) : text;
    final memory = <String>[];
    final library = <String>[];
    for (final match in _pattern.allMatches(source)) {
      final body = match.group(1) ?? '';
      for (final part in body.split(RegExp(r'[,;]'))) {
        final trimmed = part.trim();
        final eq = trimmed.indexOf('=');
        if (eq < 1 || eq == trimmed.length - 1) continue;
        final key = trimmed.substring(0, eq).trim().toLowerCase();
        final value = trimmed.substring(eq + 1).trim();
        if (value.isEmpty || value.length > 80) continue;
        if (key == 'mem' || key == 'memory' || key == 'm') {
          if (!memory.contains(value) && memory.length < 4) memory.add(value);
        } else if (key == 'lib' || key == 'lore' || key == 'node') {
          if (!library.contains(value) && library.length < 4) library.add(value);
        }
      }
    }
    return LoreRecallDirectives(memoryKeys: memory, libraryKeys: library);
  }

  static String strip(String text) => text.replaceAll(_pattern, '').trim();
}

abstract final class LoreRecall {
  static const memoryHeader = '【记忆库召回 · 仅作背景参考，可在需要时引用】';
  static const memoryDirectiveHint =
      '需要查看某条记忆的原文时，在回复末尾附 [[recall:mem=记忆ID]]；需要某条资料时附 [[recall:lib=节点标题或ID]]，系统下回合会调出。';
  static const libraryHeader = '【资料库召回 · 相关设定节点】';

  static String _queryText(ChatSession session, String currentInput) {
    final parts = <String>[];
    final messages = session.messageStream.messages;
    var taken = 0;
    for (var i = messages.length - 1; i >= 0 && taken < 4; i--) {
      final message = messages[i];
      if (message.hidden || message.mes.trim().isEmpty) continue;
      parts.add(message.mes);
      taken++;
    }
    if (currentInput.trim().isNotEmpty) parts.add(currentInput);
    final joined = parts.join('\n').trim();
    if (joined.length <= 2000) return joined;
    return joined.substring(joined.length - 2000);
  }

  static String _lastAssistantDirectiveSource(ChatSession session) {
    for (var i = session.turns.length - 1; i >= 0; i--) {
      final turn = session.turns[i];
      final text = turn.assistantText;
      if (text.contains('[[recall:')) return text;
    }
    return '';
  }

  /// 在每轮生成前调用：归档够数的长期记忆、检索记忆库与挂载的资料库。
  static Future<String?> buildNote({
    required ChatSession session,
    required String currentInput,
    MemoryRepository? memory,
  }) async {
    final store = LoreStore.instance;
    await store.ensureLoaded();
    final doc = store.document;
    final settings = doc.settings;
    if (!settings.enabled) return null;
    final query = _queryText(session, currentInput);
    final terms = LoreTermSet.parse(query);
    final directives = LoreRecallDirectives.parse(
      _lastAssistantDirectiveSource(session),
    );
    final sections = <String>[];

    if (memory != null) {
      try {
        await syncMemoryBank(store: store, memory: memory, sessionId: session.id);
        final bank = store.document.bankOrNull(session.id);
        final entries = await memory.loadEntries(session.id);
        final text = _memorySection(
          bank: bank,
          entries: entries,
          session: session,
          settings: store.document.settings,
          terms: terms,
          directives: directives,
        );
        if (text.isNotEmpty) sections.add(text);
      } catch (_) {
        // 记忆库不可用时不影响普通对话。
      }
    }

    var libraries = store.document.mountedLibraries(session.id);
    await ChatCopyStore.instance.ensureLoaded();
    libraries = applyLoreCopies(
      libraries,
      ChatCopyStore.instance.docFor(session.id),
    );
    if (libraries.isNotEmpty) {
      final text = _librarySection(
        libraries: libraries,
        settings: store.document.settings,
        terms: terms,
        directives: directives,
      );
      if (text.isNotEmpty) sections.add(text);
    }
    if (sections.isEmpty) return null;
    return sections.join('\n\n');
  }

  // ---------------------------------------------------------------------------
  // 记忆库

  /// 长期记忆条目达到阈值时，把最旧的非置顶条目搬进本对话独有的记忆库。
  static Future<int> syncMemoryBank({
    required LoreStore store,
    required MemoryRepository memory,
    required String sessionId,
    bool force = false,
  }) async {
    final settings = store.document.settings;
    final entries = await memory.loadEntries(sessionId);
    if (entries.isEmpty) return 0;
    if (!force && (!settings.autoArchive || entries.length < settings.archiveThreshold)) {
      return 0;
    }
    if (entries.length < 2 && !force) return 0;
    final sorted = [...entries]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    var quota = force
        ? entries.where((e) => !e.pinned).length
        : entries.length - settings.archiveKeep;
    if (quota <= 0) return 0;
    final moving = <MemoryEntry>[];
    final kept = <MemoryEntry>[];
    for (final entry in sorted) {
      if (quota > 0 && !entry.pinned && entry.enabled && entry.content.trim().isNotEmpty) {
        moving.add(entry);
        quota--;
      } else {
        kept.add(entry);
      }
    }
    if (moving.isEmpty) return 0;
    await memory.saveEntries(sessionId, kept);
    await store.mutate((doc) {
      final bank = doc.bankOf(sessionId);
      final known = {for (final item in bank.items) item.entryId};
      for (final entry in moving) {
        if (known.contains(entry.id)) continue;
        final range = entry.turnRange;
        final content = entry.content.trim();
        bank.items.add(
          LoreBankItem(
            title: _titleOf(content),
            content: content,
            tags: _tagsOf(content),
            turnFrom: range?.from ?? '',
            turnTo: range?.to ?? '',
            entryId: entry.id,
            createdAtMs: entry.createdAt.millisecondsSinceEpoch,
            pinned: entry.pinned,
          ),
        );
      }
    });
    return moving.length;
  }

  /// 手动把一条长期记忆移入记忆库。
  static Future<void> archiveEntry({
    required LoreStore store,
    required MemoryRepository memory,
    required String sessionId,
    required MemoryEntry entry,
  }) async {
    final entries = await memory.loadEntries(sessionId);
    final next = [
      for (final item in entries)
        if (item.id != entry.id) item,
    ];
    await memory.saveEntries(sessionId, next);
    await store.mutate((doc) {
      final bank = doc.bankOf(sessionId);
      if (bank.items.any((item) => item.entryId == entry.id)) return;
      final range = entry.turnRange;
      final content = entry.content.trim();
      bank.items.add(
        LoreBankItem(
          title: _titleOf(content),
          content: content,
          tags: _tagsOf(content),
          turnFrom: range?.from ?? '',
          turnTo: range?.to ?? '',
          entryId: entry.id,
          createdAtMs: entry.createdAt.millisecondsSinceEpoch,
          pinned: entry.pinned,
        ),
      );
    });
  }

  static String _titleOf(String content) {
    final firstLine = content.split('\n').first.trim();
    return clipText(firstLine.replaceFirst(RegExp(r'^[#\-\*•\d\.\s]+'), ''), 28);
  }

  static List<String> _tagsOf(String content) {
    final tags = <String>[];
    for (final match in RegExp(r'[#＃]([^\s#＃，,。；;]{1,16})').allMatches(content)) {
      final tag = match.group(1)!.trim();
      if (tag.isNotEmpty && !tags.contains(tag) && tags.length < 8) tags.add(tag);
    }
    return tags;
  }

  static String _memorySection({
    required LoreBank? bank,
    required List<MemoryEntry> entries,
    required ChatSession session,
    required LoreSettings settings,
    required LoreTermSet terms,
    required LoreRecallDirectives directives,
  }) {
    final items = bank?.items ?? const <LoreBankItem>[];
    if (items.isEmpty && entries.isEmpty) return '';
    // 旧条目（更早归档、索引更小）需要更高的相似度与更低的权重。
    final ranked = [...items]..sort((a, b) => b.archivedAtMs.compareTo(a.archivedAtMs));
    final ageIndex = <String, int>{
      for (var i = 0; i < ranked.length; i++) ranked[i].id: ranked.length - 1 - i,
    };
    final picks = <({String id, double score, String card, LoreBankItem? bankItem, MemoryEntry? entry})>[];

    bool wantsDirect(String id, String text) {
      for (final key in directives.memoryKeys) {
        if (key.toLowerCase() == id.toLowerCase()) return true;
        if (key.length >= 2 && text.contains(key)) return true;
      }
      return false;
    }

    for (final item in items) {
      final haystack = '${item.title}\n${item.content}\n${item.tags.join(' ')}';
      final raw = terms.coverage(haystack);
      final age = ageIndex[item.id] ?? 0;
      final decay = item.pinned ? 1.0 : math.pow(0.985, age).toDouble();
      final required = item.pinned
          ? 0.0
          : math.min(0.95, settings.memThreshold + settings.memAgeStep * age);
      final directed = wantsDirect(item.id, haystack);
      if (!directed && raw < required) continue;
      final score = directed ? math.max(raw, 0.9) * decay : raw * decay;
      picks.add((
        id: item.id,
        score: score,
        card: item.title.isEmpty ? clipText(item.content, 60) : item.title,
        bankItem: item,
        entry: null,
      ));
    }

    for (final entry in entries) {
      final content = entry.content.trim();
      if (content.isEmpty || !entry.enabled) continue;
      final raw = terms.coverage(content);
      final directed = wantsDirect(entry.id, content);
      if (!directed && raw < settings.memThreshold) continue;
      picks.add((
        id: entry.id,
        score: directed ? math.max(raw, 0.9) : raw,
        card: _titleOf(content),
        bankItem: null,
        entry: entry,
      ));
    }

    if (picks.isEmpty) return '';
    picks.sort((a, b) => b.score.compareTo(a.score));
    final selected = <({String id, double score, String card, LoreBankItem? bankItem, MemoryEntry? entry})>[];
    final seen = <String>{};
    for (final pick in picks) {
      if (selected.length >= settings.memTopK) break;
      final text = pick.bankItem?.content ?? pick.entry?.content ?? '';
      final key = '${_titleOf(text)}|${clipText(text, 80)}';
      if (!seen.add(key)) continue;
      selected.add(pick);
    }
    if (selected.isEmpty) return '';

    final buffer = StringBuffer(memoryHeader)..writeln();
    var used = memoryHeader.length;
    var originalUsed = 0;
    final originalLimit = math.min(settings.memOriginalBudgetChars, settings.memBudgetChars);
    for (final pick in selected) {
      final bankItem = pick.bankItem;
      final entry = pick.entry;
      final content = (bankItem?.content ?? entry?.content ?? '').trim();
      final range = entry?.turnRange;
      final from = bankItem?.turnFrom ?? range?.from ?? '';
      final to = bankItem?.turnTo ?? range?.to ?? '';
      final rangeText = from.isEmpty ? '' : ' [楼层:$from~$to]';
      final card = '- 【#${pick.id}】${clipText(content, 120)}$rangeText\n';
      if (used + card.length > settings.memBudgetChars) continue;
      buffer.write(card);
      used += card.length;

      final pinned = (bankItem?.pinned ?? entry?.pinned ?? false);
      final directed = pick.score >= 0.9 || pinned || pick.score >= settings.memOriginalMinScore;
      if (!directed || originalUsed >= originalLimit) continue;
      if (from.isEmpty || to.isEmpty) continue;
      final excerpt = _originalExcerpt(session, from, to, originalLimit - originalUsed);
      if (excerpt.isEmpty) continue;
      final block = '- 原文（$from~$to）：\n$excerpt\n';
      if (used + block.length > settings.memBudgetChars) continue;
      buffer.write(block);
      used += block.length;
      originalUsed += excerpt.length;
    }
    final text = buffer.toString().trimRight();
    if (text.isEmpty) return '';
    return '$text\n$memoryDirectiveHint';
  }

  /// 按 turnRange 从会话原回合里裁出原文片段（含前后各一层缓冲）。
  static String _originalExcerpt(
    ChatSession session,
    String from,
    String to,
    int maxChars,
  ) {
    if (maxChars <= 0) return '';
    final turns = session.turns;
    if (turns.isEmpty) return '';
    var start = turns.indexWhere((turn) => turn.id == from);
    var end = turns.indexWhere((turn) => turn.id == to);
    if (start < 0 && end < 0) return '';
    if (start < 0) start = end;
    if (end < 0) end = start;
    if (start > end) {
      final swap = start;
      start = end;
      end = swap;
    }
    start = math.max(0, start - 1);
    end = math.min(turns.length - 1, end + 1);
    final buffer = StringBuffer();
    var used = 0;
    for (var i = start; i <= end; i++) {
      final turn = turns[i];
      final parts = <String>[];
      if (turn.userText.trim().isNotEmpty) {
        parts.add('用户：${clipText(turn.userText, 200)}');
      }
      if (turn.assistantText.trim().isNotEmpty) {
        parts.add('角色：${clipText(turn.assistantText, 260)}');
      }
      if (parts.isEmpty) continue;
      final piece = '${parts.join('\n')}\n';
      if (used + piece.length > maxChars) {
        final remain = maxChars - used;
        if (remain > 16) buffer.write(clipText(piece, remain));
        break;
      }
      buffer.write(piece);
      used += piece.length;
    }
    return buffer.toString().trim();
  }

  // ---------------------------------------------------------------------------
  // 资料库

  static List<LoreRecallHit> scoreLibrary({
    required LoreLibrary library,
    required LoreSettings settings,
    required LoreTermSet terms,
    LoreRecallDirectives directives = const LoreRecallDirectives(),
  }) {
    final nodes = library.nodes;
    if (nodes.isEmpty) return const [];
    final hitIds = <String>{};
    final scores = <String, double>{};
    final hits = <LoreRecallHit>[];

    bool directed(LoreNode node) {
      for (final key in directives.libraryKeys) {
        if (key == node.id) return true;
        if (key.length >= 2 &&
            (node.title.contains(key) ||
                node.tags.any((tag) => tag.contains(key)))) {
          return true;
        }
      }
      return false;
    }

    if (!terms.isEmpty) {
      for (final node in nodes) {
        final titleScore = terms.coverage('${node.title} ${node.tags.join(' ')}');
        final bodyScore = terms.coverage('${node.summary} ${node.content}');
        final score = (titleScore * 0.7 + bodyScore * 0.5).clamp(0.0, 1.0) * node.weight;
        if (score >= settings.libMinScore) {
          scores[node.id] = score;
        }
      }
    }
    for (final node in nodes) {
      if (directed(node)) {
        scores[node.id] = math.max(scores[node.id] ?? 0, 0.95);
      }
    }
    final direct = scores.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    for (final entry in direct) {
      final node = library.nodeById(entry.key);
      if (node == null) continue;
      if (hits.length >= settings.libTopK) break;
      if (!hitIds.add(node.id)) continue;
      hits.add(LoreRecallHit(node: node, score: entry.value));
    }
    // 图上 1 跳扩展：关联节点的分数按边权与衰减系数打折。
    final seedScores = Map<String, double>.of(scores);
    final expanded = <({LoreNode node, double score, String label})>[];
    for (final edge in library.edges) {
      for (final pair in [(edge.from, edge.to), (edge.to, edge.from)]) {
        final seed = seedScores[pair.$1];
        if (seed == null) continue;
        if (hitIds.contains(pair.$2)) continue;
        if (hitIds.contains(pair.$1) == false) continue;
        final target = library.nodeById(pair.$2);
        if (target == null) continue;
        expanded.add((
          node: target,
          score: seed * edge.weight * settings.libHopDecay * 0.6,
          label: edge.label,
        ));
      }
    }
    expanded.sort((a, b) => b.score.compareTo(a.score));
    for (final item in expanded) {
      if (hits.length >= settings.libTopK) break;
      if (item.score <= 0.02 || !hitIds.add(item.node.id)) continue;
      hits.add(
        LoreRecallHit(
          node: item.node,
          score: item.score,
          viaLabel: item.label,
          direct: false,
        ),
      );
    }
    return hits;
  }

  static String _librarySection({
    required List<LoreLibrary> libraries,
    required LoreSettings settings,
    required LoreTermSet terms,
    required LoreRecallDirectives directives,
  }) {
    final buffer = StringBuffer(libraryHeader)..writeln();
    var used = libraryHeader.length;
    var appended = 0;
    for (final library in libraries) {
      final hits = scoreLibrary(
        library: library,
        settings: settings,
        terms: terms,
        directives: directives,
      );
      for (final hit in hits) {
        final node = hit.node;
        final body = node.content.trim().isNotEmpty ? node.content : node.summary;
        final summary = node.summary.trim().isNotEmpty && node.content.trim().isNotEmpty
            ? node.summary.trim()
            : clipText(body, settings.libNodeMaxChars);
        final via = hit.direct ? '' : '（关联:${hit.viaLabel}）';
        final line =
            '- [${library.name}/${node.type}] ${node.title}$via：${clipText(summary, settings.libNodeMaxChars)}\n';
        if (used + line.length > settings.libBudgetChars) break;
        buffer.write(line);
        used += line.length;
        appended++;
      }
      if (used >= settings.libBudgetChars) break;
    }
    if (appended == 0) return '';
    return buffer.toString().trimRight();
  }

  /// 给「召回测试」按钮用：返回文本说明本轮会注入什么。
  static Future<String> previewFor({
    required ChatSession session,
    required String currentInput,
    MemoryRepository? memory,
  }) async {
    final note = await buildNote(
      session: session,
      currentInput: currentInput,
      memory: memory,
    );
    return note ?? '（本轮没有命中任何资料库节点或记忆库条目）';
  }
}
