// 每对话资源副本演化调度器：每完成 N 轮对话，在后台用「后台决策」模型按最近剧情更新角色卡覆盖、世界书条目副本与资料库节点副本。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/copies/data/chat_copy_store.dart';
import 'package:nyx/features/copies/domain/models/chat_copy_models.dart';
import 'package:nyx/features/loregraph/data/lore_store.dart';
import 'package:nyx/features/loregraph/domain/lore_models.dart';
import 'package:nyx/features/model_settings/domain/models/model_usage_purpose.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';

import '../../domain/models/chat_character_overrides.dart';
import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_signal.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_generation_service.dart';
import '../../domain/services/chat_resource_compiler.dart';
import '../../domain/services/chat_route_allocation.dart';
import '../../domain/services/chat_usage_purpose.dart';
import '../../domain/services/chat_worldbook_tokenizer_provider.dart';
import '../view_models/chat_session_settings_token.dart';

final class ChatCopyEvolveScheduler extends ChangeNotifier {
  ChatCopyEvolveScheduler({
    required ModelConnectionRepository connections,
    required ChatGenerationRepository generation,
    required ResourceCatalogRepository? resources,
    required ChatWorldbookTokenizerProvider tokenizerProvider,
    required ChatSession? Function() session,
    required ChatSessionSettingsToken? Function() captureSettings,
    required bool Function(ChatSessionSettingsToken) isSettingsCurrent,
    required bool Function() isIdle,
    required Future<bool> Function(ChatSession session) persist,
  }) : _connections = connections,
       _generation = generation,
       _resources = resources,
       _tokenizerProvider = tokenizerProvider,
       _session = session,
       _captureSettings = captureSettings,
       _isSettingsCurrent = isSettingsCurrent,
       _isIdle = isIdle,
       _persist = persist;

  final ModelConnectionRepository _connections;
  final ChatGenerationRepository _generation;
  final ResourceCatalogRepository? _resources;
  final ChatWorldbookTokenizerProvider _tokenizerProvider;
  final ChatSession? Function() _session;
  final ChatSessionSettingsToken? Function() _captureSettings;
  final bool Function(ChatSessionSettingsToken) _isSettingsCurrent;
  final bool Function() _isIdle;
  final Future<bool> Function(ChatSession session) _persist;

  _CopyEvolutionRun? _run;
  final Map<String, int> _attemptedAt = <String, int>{};
  String? _lastError;
  String? _errorSessionId;
  bool _polling = false;
  bool _disposed = false;

  /// 每个间隔可选值（轮）。
  static const intervalChoices = [5, 10, 20, 30, 50, 100];

  static const _systemPrompt = '''
你是角色扮演对话的设定维护助手，负责让"本对话的设定副本"随剧情成长。
根据提供的最近剧情，判断以下副本中哪些内容确实发生了变化或出现了新事实，并给出修改：
1. character：角色卡副本（description 角色描述、personality 性格、scenario 场景与背景），只有角色的身份、外貌、性格、处境或关系发生了实质变化时才更新；给出更新后的完整字段文本（保留原有仍有效的内容并合并新变化）。
2. worldbooks：世界书条目副本，可按条目更新 content（条目正文）、name、keys（关键词数组）、enabled；没有变化的条目不要列出。
3. lore：资料库节点副本，可按节点更新 title、summary、content；没有变化的节点不要列出。
要求：忠于已发生的剧情，不凭空编造；保持原文风格与文风；每个字段精炼完整；没有需要修改的内容时返回空数组。
只输出一个 JSON 对象，不要 Markdown 代码块或额外说明，格式：
{"character":{"description":"...","personality":"...","scenario":"..."},"worldbooks":[{"bookId":"...","entryId":"...","content":"...","name":"...","keys":["..."],"enabled":true}],"lore":[{"libraryId":"...","nodeId":"...","title":"...","summary":"...","content":"..."}],"summary":"本次演化的简要说明"}
character 中未修改的字段可省略；worldbooks 与 lore 只列需要修改的条目。
''';

  bool get running => _run != null && _run!.sessionId == _session()?.id;
  String? get lastError => _errorSessionId == _session()?.id ? _lastError : null;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _setError(String sessionId, String message) {
    _lastError = message;
    _errorSessionId = sessionId;
    _notify();
  }

  void cancel() {
    final run = _run;
    if (run == null) return;
    _run = null;
    run.cancelled = true;
    run.onCancel?.call();
    _notify();
  }

  /// 会话状态变化后调用；用微任务避免在通知链中重入。
  void schedule() {
    if (_polling || _disposed) return;
    _polling = true;
    scheduleMicrotask(() {
      _polling = false;
      unawaited(_execute(force: false));
    });
  }

  /// 立即演化一次（忽略间隔与启用开关）。
  Future<bool> runNow() => _execute(force: true);

  static int _completeTurns(ChatSession session) => session.turns
      .where(
        (turn) =>
            turn.status == ChatTurnStatus.complete &&
            turn.assistantVisibility != ChatMessageVisibility.deleted,
      )
      .length;

  Future<bool> _execute({required bool force}) async {
    if (_disposed || _run != null) return false;
    final session = _session();
    final token = _captureSettings();
    if (session == null ||
        token == null ||
        !_isIdle() ||
        session.dirty ||
        session.saving ||
        session.saveFailed) {
      return false;
    }
    final store = ChatCopyStore.instance;
    await store.ensureLoaded();
    if (_disposed || !identical(_session(), session)) return false;
    final settings = store.settingsFor(session.id);
    if (!force && !settings.enabled) return false;
    final turns = _completeTurns(session);
    if (!force) {
      if (turns == 0 || turns < settings.lastRunTurnCount + settings.interval) {
        return false;
      }
      if (_attemptedAt[session.id] == turns) return false;
    }
    _attemptedAt[session.id] = turns;
    final run = _CopyEvolutionRun(session.id);
    _run = run;
    _lastError = null;
    _errorSessionId = null;
    _notify();
    bool current() =>
        !_disposed &&
        !run.cancelled &&
        identical(_run, run) &&
        identical(_session(), session) &&
        _isSettingsCurrent(token);
    try {
      final configuration = await _connections.loadConfiguration();
      if (!current()) return false;
      final target = configuration.resolveTargetFor(ModelUsagePurpose.decision);
      final allocation = ChatRouteAllocation.prepare(
        configuration: target == null ? configuration : configuration.select(target),
        cursors: session.routingCursors,
        tokenizerProvider: _tokenizerProvider,
      );
      if (allocation == null) {
        _setError(session.id, '没有可用的模型连接');
        return false;
      }
      final context = await _buildContext(session);
      if (!current()) return false;
      final messages = [
        const ChatMessage(role: ChatMessageRole.system, content: _systemPrompt),
        ChatMessage(role: ChatMessageRole.user, content: context.prompt),
      ];
      final service = ChatGenerationService(_generation);
      run.onCancel = service.dispose;
      final result = await runWithUsagePurpose(UsagePurpose.summary, () async {
        final operation = service.start(
          targetTurnId: 'copy-evolve',
          plan: allocation.plan,
          messages: messages,
          sampling: const SamplingParameters(maxTokens: 2048),
          isCurrent: current,
          onAttempts: (_) {},
        );
        final subscription = operation.signals.listen((_) {});
        try {
          return await operation.result;
        } finally {
          await subscription.cancel();
        }
      });
      if (!current()) return false;
      final text = result.text?.trim() ?? '';
      if (result.kind != ChatGenerationResultKind.completed || text.isEmpty) {
        _setError(session.id, '演化请求未完成');
        return false;
      }
      final applied = await _applyResponse(session, context, text, turns);
      if (!applied) {
        _setError(session.id, '模型返回的内容不是可解析的演化 JSON');
        return false;
      }
      return true;
    } on ChatFailure catch (failure) {
      if (current()) _setError(session.id, '演化失败：${failure.kind.name}');
      return false;
    } catch (_) {
      if (current()) _setError(session.id, '演化失败');
      return false;
    } finally {
      if (identical(_run, run)) {
        _run = null;
        _notify();
      }
    }
  }

  Future<_CopyContext> _buildContext(ChatSession session) async {
    final worldbooks = <_EntryRef>[];
    try {
      final repository = _resources;
      if (repository != null) {
        final catalog = await repository.load();
        final resources = const ChatResourceCompiler().resolve(
          catalog: catalog,
          selection: session.resources,
          characterId: session.character.id,
        );
        for (final resource in resources) {
          if (resource is! Worldbook) continue;
          for (final entry in resource.entries) {
            if (worldbooks.length >= 80) break;
            worldbooks.add(
              _EntryRef(
                bookId: resource.id,
                entryId: entry.id,
                bookName: resource.name,
                name: entry.name.trim().isEmpty
                    ? entry.keys.take(3).join('、')
                    : entry.name.trim(),
                keys: entry.keys,
                enabled: entry.enabled,
                content: entry.content,
              ),
            );
          }
        }
      }
    } catch (_) {
      // 资源目录不可用时仍可演化角色卡与资料库。
    }
    final loreStore = LoreStore.instance;
    await loreStore.ensureLoaded();
    final loreNodes = <_LoreRef>[];
    for (final library in loreStore.document.mountedLibraries(session.id)) {
      for (final node in library.nodes) {
        if (loreNodes.length >= 60) break;
        loreNodes.add(
          _LoreRef(
            libraryId: library.id,
            nodeId: node.id,
            libraryName: library.name,
            type: node.type,
            title: node.title,
            summary: node.summary,
            content: node.content,
          ),
        );
      }
    }
    final character = session.character;
    final overrides = session.characterOverrides;
    final description =
        overrides.description ?? character.description;
    final personality =
        overrides.personality ?? character.personality;
    final scenario = overrides.scenario ?? character.scenario;
    String clip(String text, int max) =>
        text.length > max ? '${text.substring(0, max)}…' : text;
    final buffer = StringBuffer();
    buffer.writeln('【角色卡副本 · ${character.name}】');
    buffer.writeln('description：${clip(description, 700)}');
    buffer.writeln('personality：${clip(personality, 400)}');
    buffer.writeln('scenario：${clip(scenario, 500)}');
    buffer.writeln();
    buffer.writeln('【世界书条目副本】（格式 [bookId/entryId] 名称（关键词，启用）：正文）');
    if (worldbooks.isEmpty) buffer.writeln('（无绑定世界书）');
    for (final item in worldbooks) {
      buffer.writeln(
        '[${item.bookId}/${item.entryId}] ${item.name}'
        '（${item.keys.take(5).join('、')}，${item.enabled ? '启用' : '停用'}）：'
        '${clip(item.content, 260)}',
      );
    }
    buffer.writeln();
    buffer.writeln('【资料库节点副本】（格式 [libraryId/nodeId] 标题：摘要）');
    if (loreNodes.isEmpty) buffer.writeln('（无挂载资料库）');
    for (final node in loreNodes) {
      buffer.writeln(
        '[${node.libraryId}/${node.nodeId}] ${node.title}：'
        '${clip(node.summary.trim().isNotEmpty ? node.summary : node.content, 200)}',
      );
    }
    buffer.writeln();
    buffer.writeln('【最近剧情】');
    final turns = session.turns
        .where(
          (turn) =>
              turn.status == ChatTurnStatus.complete &&
              turn.assistantText.trim().isNotEmpty,
        )
        .toList()
        .reversed
        .take(6)
        .toList()
        .reversed;
    var plotChars = 0;
    for (final turn in turns) {
      final block =
          '用户：${clip(turn.userText.trim(), 260)}\n角色：${clip(turn.assistantText.trim(), 420)}\n';
      if (plotChars + block.length > 4200) break;
      buffer.write(block);
      plotChars += block.length;
      buffer.writeln();
    }
    return _CopyContext(
      prompt: buffer.toString().trim(),
      worldbookEntries: {
        for (final item in worldbooks) '${item.bookId}/${item.entryId}': item,
      },
      loreNodes: {
        for (final node in loreNodes) '${node.libraryId}/${node.nodeId}': node,
      },
    );
  }

  Future<bool> _applyResponse(
    ChatSession session,
    _CopyContext context,
    String raw,
    int turns,
  ) async {
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start < 0 || end <= start) return false;
    Object? decoded;
    try {
      decoded = jsonDecode(raw.substring(start, end + 1));
    } catch (_) {
      return false;
    }
    if (decoded is! Map) return false;
    String? text(Object? value, int max) {
      if (value is! String) return null;
      final trimmed = value.trim();
      if (trimmed.isEmpty) return null;
      return trimmed.length > max ? trimmed.substring(0, max) : trimmed;
    }

    final character = session.character;
    var description = session.characterOverrides.description;
    var personality = session.characterOverrides.personality;
    var scenario = session.characterOverrides.scenario;
    var characterChanged = false;
    final rawCharacter = decoded['character'];
    if (rawCharacter is Map) {
      final nextDescription = text(rawCharacter['description'], 1500);
      final nextPersonality = text(rawCharacter['personality'], 1500);
      final nextScenario = text(rawCharacter['scenario'], 1500);
      if (nextDescription != null &&
          nextDescription != (description ?? character.description)) {
        description = nextDescription;
        characterChanged = true;
      }
      if (nextPersonality != null &&
          nextPersonality != (personality ?? character.personality)) {
        personality = nextPersonality;
        characterChanged = true;
      }
      if (nextScenario != null &&
          nextScenario != (scenario ?? character.scenario)) {
        scenario = nextScenario;
        characterChanged = true;
      }
    }

    final worldCopies = <String, Map<String, WorldbookEntryCopy>>{};
    final rawWorldbooks = decoded['worldbooks'];
    if (rawWorldbooks is List) {
      for (final item in rawWorldbooks) {
        if (item is! Map) continue;
        final bookId = '${item['bookId'] ?? ''}';
        final entryId = '${item['entryId'] ?? ''}';
        if (!context.worldbookEntries.containsKey('$bookId/$entryId')) continue;
        final keys = item['keys'] is List
            ? [
                for (final key in item['keys']! as List)
                  if (key is String && key.trim().isNotEmpty)
                    key.trim().length > 60 ? key.trim().substring(0, 60) : key.trim(),
              ].take(16).toList()
            : null;
        final copy = WorldbookEntryCopy(
          content: text(item['content'], 4000),
          name: text(item['name'], 120),
          keys: keys == null || keys.isEmpty ? null : keys,
          enabled: item['enabled'] is bool ? item['enabled']! as bool : null,
        );
        if (copy.isEmpty) continue;
        worldCopies.putIfAbsent(bookId, () => {})[entryId] = copy;
      }
    }
    final loreCopies = <String, Map<String, LoreNodeCopy>>{};
    final rawLore = decoded['lore'];
    if (rawLore is List) {
      for (final item in rawLore) {
        if (item is! Map) continue;
        final libraryId = '${item['libraryId'] ?? ''}';
        final nodeId = '${item['nodeId'] ?? ''}';
        if (!context.loreNodes.containsKey('$libraryId/$nodeId')) continue;
        final copy = LoreNodeCopy(
          title: text(item['title'], 120),
          summary: text(item['summary'], 800),
          content: text(item['content'], 3000),
        );
        if (copy.isEmpty) continue;
        loreCopies.putIfAbsent(libraryId, () => {})[nodeId] = copy;
      }
    }
    final summary = text(decoded['summary'], 300);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    ChatCopyStore.instance.update(session.id, (doc) {
      final nextWorldbooks = {
        for (final entry in doc.worldbooks.entries)
          entry.key: Map<String, WorldbookEntryCopy>.of(entry.value),
      };
      for (final entry in worldCopies.entries) {
        final target = nextWorldbooks.putIfAbsent(entry.key, () => {});
        for (final item in entry.value.entries) {
          target[item.key] = target[item.key]?.merge(item.value) ?? item.value;
        }
      }
      final nextLore = {
        for (final entry in doc.lore.entries)
          entry.key: Map<String, LoreNodeCopy>.of(entry.value),
      };
      for (final entry in loreCopies.entries) {
        final target = nextLore.putIfAbsent(entry.key, () => {});
        for (final item in entry.value.entries) {
          target[item.key] = target[item.key]?.merge(item.value) ?? item.value;
        }
      }
      return doc.copyWith(
        worldbooks: nextWorldbooks,
        lore: nextLore,
        settings: doc.settings.copyWith(
          lastRunTurnCount: turns,
          runCount: doc.settings.runCount + 1,
          lastRunAtIso: nowIso,
          lastSummary: summary ?? doc.settings.lastSummary,
        ),
      );
    });
    if (characterChanged) {
      final next = ChatCharacterOverrides(
        description: description,
        personality: personality,
        scenario: scenario,
      );
      if (next.isValid) {
        session.characterOverrides = next;
        await _persist(session);
      }
    }
    _notify();
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    super.dispose();
  }
}

final class _CopyEvolutionRun {
  _CopyEvolutionRun(this.sessionId);
  final String sessionId;
  bool cancelled = false;
  void Function()? onCancel;
}

final class _EntryRef {
  const _EntryRef({
    required this.bookId,
    required this.entryId,
    required this.bookName,
    required this.name,
    required this.keys,
    required this.enabled,
    required this.content,
  });

  final String bookId;
  final String entryId;
  final String bookName;
  final String name;
  final List<String> keys;
  final bool enabled;
  final String content;
}

final class _LoreRef {
  const _LoreRef({
    required this.libraryId,
    required this.nodeId,
    required this.libraryName,
    required this.type,
    required this.title,
    required this.summary,
    required this.content,
  });

  final String libraryId;
  final String nodeId;
  final String libraryName;
  final String type;
  final String title;
  final String summary;
  final String content;
}

final class _CopyContext {
  const _CopyContext({
    required this.prompt,
    required this.worldbookEntries,
    required this.loreNodes,
  });

  final String prompt;
  final Map<String, _EntryRef> worldbookEntries;
  final Map<String, _LoreRef> loreNodes;
}
