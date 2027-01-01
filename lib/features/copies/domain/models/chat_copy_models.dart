// 每对话的资源副本模型：世界书条目副本、资料库节点副本与副本演化设置。
// 角色卡副本沿用会话自带的 ChatCharacterOverrides（描述/性格/场景覆盖）。

final class WorldbookEntryCopy {
  const WorldbookEntryCopy({this.content, this.name, this.keys, this.enabled});

  final String? content;
  final String? name;
  final List<String>? keys;
  final bool? enabled;

  bool get isEmpty =>
      content == null && name == null && keys == null && enabled == null;

  WorldbookEntryCopy merge(WorldbookEntryCopy other) => WorldbookEntryCopy(
    content: other.content ?? content,
    name: other.name ?? name,
    keys: other.keys ?? keys,
    enabled: other.enabled ?? enabled,
  );

  Map<String, Object?> toJson() => {
    if (content != null) 'content': content,
    if (name != null) 'name': name,
    if (keys != null) 'keys': keys,
    if (enabled != null) 'enabled': enabled,
  };

  factory WorldbookEntryCopy.fromJson(Map<String, Object?> json) =>
      WorldbookEntryCopy(
        content: json['content'] is String ? json['content']! as String : null,
        name: json['name'] is String ? json['name']! as String : null,
        keys: json['keys'] is List
            ? [
                for (final item in json['keys']! as List)
                  if (item is String) item,
              ]
            : null,
        enabled: json['enabled'] is bool ? json['enabled']! as bool : null,
      );
}

final class LoreNodeCopy {
  const LoreNodeCopy({this.title, this.summary, this.content});

  final String? title;
  final String? summary;
  final String? content;

  bool get isEmpty => title == null && summary == null && content == null;

  LoreNodeCopy merge(LoreNodeCopy other) => LoreNodeCopy(
    title: other.title ?? title,
    summary: other.summary ?? summary,
    content: other.content ?? content,
  );

  Map<String, Object?> toJson() => {
    if (title != null) 'title': title,
    if (summary != null) 'summary': summary,
    if (content != null) 'content': content,
  };

  factory LoreNodeCopy.fromJson(Map<String, Object?> json) => LoreNodeCopy(
    title: json['title'] is String ? json['title']! as String : null,
    summary: json['summary'] is String ? json['summary']! as String : null,
    content: json['content'] is String ? json['content']! as String : null,
  );
}

final class ChatCopySettings {
  const ChatCopySettings({
    this.enabled = false,
    this.interval = 30,
    this.lastRunTurnCount = 0,
    this.runCount = 0,
    this.lastRunAtIso,
    this.lastSummary,
  });

  final bool enabled;

  /// 每完成多少轮对话触发一次演化。
  final int interval;
  final int lastRunTurnCount;
  final int runCount;
  final String? lastRunAtIso;
  final String? lastSummary;

  ChatCopySettings copyWith({
    bool? enabled,
    int? interval,
    int? lastRunTurnCount,
    int? runCount,
    String? lastRunAtIso,
    String? lastSummary,
    bool clearLastSummary = false,
  }) => ChatCopySettings(
    enabled: enabled ?? this.enabled,
    interval: (interval ?? this.interval).clamp(1, 500),
    lastRunTurnCount: lastRunTurnCount ?? this.lastRunTurnCount,
    runCount: runCount ?? this.runCount,
    lastRunAtIso: lastRunAtIso ?? this.lastRunAtIso,
    lastSummary: clearLastSummary ? null : lastSummary ?? this.lastSummary,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'interval': interval,
    'lastRunTurnCount': lastRunTurnCount,
    'runCount': runCount,
    if (lastRunAtIso != null) 'lastRunAtIso': lastRunAtIso,
    if (lastSummary != null) 'lastSummary': lastSummary,
  };

  factory ChatCopySettings.fromJson(Map<String, Object?> json) =>
      ChatCopySettings(
        enabled: json['enabled'] is bool ? json['enabled']! as bool : false,
        interval: json['interval'] is num
            ? (json['interval']! as num).toInt().clamp(1, 500)
            : 30,
        lastRunTurnCount: json['lastRunTurnCount'] is num
            ? (json['lastRunTurnCount']! as num).toInt().clamp(0, 100000)
            : 0,
        runCount: json['runCount'] is num
            ? (json['runCount']! as num).toInt().clamp(0, 100000)
            : 0,
        lastRunAtIso: json['lastRunAtIso'] is String
            ? json['lastRunAtIso']! as String
            : null,
        lastSummary: json['lastSummary'] is String
            ? json['lastSummary']! as String
            : null,
      );
}

final class ChatCopyDocument {
  ChatCopyDocument({
    required this.chatId,
    this.settings = const ChatCopySettings(),
    Map<String, Map<String, WorldbookEntryCopy>> worldbooks = const {},
    Map<String, Map<String, LoreNodeCopy>> lore = const {},
  }) : worldbooks = {
         for (final entry in worldbooks.entries)
           entry.key: Map<String, WorldbookEntryCopy>.of(entry.value),
       },
       lore = {
         for (final entry in lore.entries)
           entry.key: Map<String, LoreNodeCopy>.of(entry.value),
       };

  final String chatId;
  final ChatCopySettings settings;
  final Map<String, Map<String, WorldbookEntryCopy>> worldbooks;
  final Map<String, Map<String, LoreNodeCopy>> lore;

  int get copyCount =>
      worldbooks.values.fold<int>(0, (sum, m) => sum + m.length) +
      lore.values.fold<int>(0, (sum, m) => sum + m.length);

  ChatCopyDocument copyWith({
    ChatCopySettings? settings,
    Map<String, Map<String, WorldbookEntryCopy>>? worldbooks,
    Map<String, Map<String, LoreNodeCopy>>? lore,
  }) => ChatCopyDocument(
    chatId: chatId,
    settings: settings ?? this.settings,
    worldbooks: worldbooks ?? this.worldbooks,
    lore: lore ?? this.lore,
  );

  Map<String, Object?> toJson() => {
    'chatId': chatId,
    'settings': settings.toJson(),
    'worldbooks': {
      for (final entry in worldbooks.entries)
        entry.key: {
          for (final item in entry.value.entries) item.key: item.value.toJson(),
        },
    },
    'lore': {
      for (final entry in lore.entries)
        entry.key: {
          for (final item in entry.value.entries) item.key: item.value.toJson(),
        },
    },
  };

  factory ChatCopyDocument.fromJson(String chatId, Map<String, Object?> json) {
    Map<String, Map<String, T>> read<T>(
      Object? raw,
      T Function(Map<String, Object?>) parse,
    ) {
      final result = <String, Map<String, T>>{};
      if (raw is! Map) return result;
      for (final entry in raw.entries) {
        if (entry.value is! Map) continue;
        final inner = <String, T>{};
        for (final item in (entry.value as Map).entries) {
          if (item.value is! Map) continue;
          inner['${item.key}'] = parse(
            Map<String, Object?>.from(item.value as Map),
          );
        }
        if (inner.isNotEmpty) result['${entry.key}'] = inner;
      }
      return result;
    }

    return ChatCopyDocument(
      chatId: chatId,
      settings: json['settings'] is Map
          ? ChatCopySettings.fromJson(
              Map<String, Object?>.from(json['settings']! as Map),
            )
          : const ChatCopySettings(),
      worldbooks: read(
        json['worldbooks'],
        (item) => WorldbookEntryCopy.fromJson(item),
      ),
      lore: read(json['lore'], (item) => LoreNodeCopy.fromJson(item)),
    );
  }
}
