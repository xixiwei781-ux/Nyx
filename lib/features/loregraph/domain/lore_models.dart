// 资料库与每对话记忆库的数据模型：库、节点、关系边、记忆库条目与可调设置。
import 'dart:math' as math;

const List<String> loreNodeTypes = [
  '人物',
  '地点',
  '事件',
  '物品',
  '组织',
  '规则',
  '世界书',
  '自定义',
];

const List<String> loreEdgeLabels = [
  '因果',
  '隶属',
  '地点',
  '同族',
  '对立',
  '时间线',
  '引用',
  '关联',
];

String _newId(String prefix) {
  final now = DateTime.now().microsecondsSinceEpoch;
  final salt = math.Random().nextInt(1 << 20);
  return '$prefix-${now.toRadixString(36)}-$salt';
}

int _intOf(Object? value, [int fallback = 0]) =>
    value is num ? value.toInt() : fallback;

double _doubleOf(Object? value, [double fallback = 0]) =>
    value is num ? value.toDouble() : fallback;

String _stringOf(Object? value, [String fallback = '']) =>
    value is String ? value : fallback;

List<String> _stringList(Object? value) => [
  if (value is List)
    for (final item in value)
      if (item is String && item.trim().isNotEmpty) item.trim(),
];

final class LoreNode {
  LoreNode({
    String? id,
    this.type = '自定义',
    this.title = '',
    this.summary = '',
    this.content = '',
    List<String> tags = const [],
    this.wbBookId = '',
    this.wbEntryId = '',
    this.position = 0,
    this.weight = 1.0,
    int? createdAt,
  }) : id = id ?? _newId('n'),
       tags = List.unmodifiable(tags),
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  final String id;
  final String type;
  final String title;
  final String summary;
  final String content;
  final List<String> tags;
  final String wbBookId;
  final String wbEntryId;
  final int position;
  final double weight;
  final int createdAt;

  bool get isValidTitle => title.trim().isNotEmpty;

  LoreNode copyWith({
    String? type,
    String? title,
    String? summary,
    String? content,
    List<String>? tags,
    String? wbBookId,
    String? wbEntryId,
    int? position,
    double? weight,
  }) => LoreNode(
    id: id,
    type: type ?? this.type,
    title: title ?? this.title,
    summary: summary ?? this.summary,
    content: content ?? this.content,
    tags: tags ?? this.tags,
    wbBookId: wbBookId ?? this.wbBookId,
    wbEntryId: wbEntryId ?? this.wbEntryId,
    position: position ?? this.position,
    weight: weight ?? this.weight,
    createdAt: createdAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type,
    'title': title,
    'summary': summary,
    'content': content,
    'tags': tags,
    'wbBookId': wbBookId,
    'wbEntryId': wbEntryId,
    'position': position,
    'weight': weight,
    'createdAt': createdAt,
  };

  factory LoreNode.fromJson(Map<String, Object?> json) => LoreNode(
    id: _stringOf(json['id']).isEmpty ? null : _stringOf(json['id']),
    type: _stringOf(json['type'], '自定义').isEmpty
        ? '自定义'
        : _stringOf(json['type'], '自定义'),
    title: _stringOf(json['title']),
    summary: _stringOf(json['summary']),
    content: _stringOf(json['content']),
    tags: _stringList(json['tags']),
    wbBookId: _stringOf(json['wbBookId']),
    wbEntryId: _stringOf(json['wbEntryId']),
    position: _intOf(json['position']),
    weight: _doubleOf(json['weight'], 1.0).clamp(0.1, 3.0),
    createdAt: _intOf(json['createdAt'], DateTime.now().millisecondsSinceEpoch),
  );
}

final class LoreEdge {
  LoreEdge({
    String? id,
    required this.from,
    required this.to,
    this.label = '关联',
    this.weight = 1.0,
    this.directed = true,
    this.origin = 'manual',
  }) : id = id ?? _newId('e');

  final String id;
  final String from;
  final String to;
  final String label;
  final double weight;
  final bool directed;
  final String origin;

  LoreEdge copyWith({String? label, double? weight, bool? directed}) =>
      LoreEdge(
        id: id,
        from: from,
        to: to,
        label: label ?? this.label,
        weight: weight ?? this.weight,
        directed: directed ?? this.directed,
        origin: origin,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'from': from,
    'to': to,
    'label': label,
    'weight': weight,
    'directed': directed,
    'origin': origin,
  };

  factory LoreEdge.fromJson(Map<String, Object?> json) => LoreEdge(
    id: _stringOf(json['id']).isEmpty ? null : _stringOf(json['id']),
    from: _stringOf(json['from']),
    to: _stringOf(json['to']),
    label: _stringOf(json['label'], '关联'),
    weight: _doubleOf(json['weight'], 1.0).clamp(0.1, 3.0),
    directed: json['directed'] is bool ? json['directed'] as bool : true,
    origin: _stringOf(json['origin'], 'manual'),
  );
}

final class LoreLibrary {
  LoreLibrary({
    String? id,
    required this.name,
    List<LoreNode> nodes = const [],
    List<LoreEdge> edges = const [],
    List<String> worldbookIds = const [],
    this.defaultMounted = false,
    Map<String, bool> chatOverrides = const {},
    int? createdAt,
    int? updatedAt,
  }) : id = id ?? _newId('lib'),
       nodes = List.of(nodes),
       edges = List.of(edges),
       worldbookIds = List.of(worldbookIds),
       chatOverrides = Map.of(chatOverrides),
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch,
       updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  final String id;
  String name;
  List<LoreNode> nodes;
  List<LoreEdge> edges;
  List<String> worldbookIds;
  bool defaultMounted;

  /// 对话级挂载覆盖：true 强制加入、false 强制卸载（压过默认挂载）。
  Map<String, bool> chatOverrides;
  final int createdAt;
  int updatedAt;

  bool mountedFor(String chatId) =>
      chatOverrides[chatId] ?? defaultMounted;

  LoreNode? nodeById(String id) {
    for (final node in nodes) {
      if (node.id == id) return node;
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'nodes': [for (final node in nodes) node.toJson()],
    'edges': [for (final edge in edges) edge.toJson()],
    'worldbookIds': worldbookIds,
    'defaultMounted': defaultMounted,
    'chatOverrides': chatOverrides,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  factory LoreLibrary.fromJson(Map<String, Object?> json) => LoreLibrary(
    id: _stringOf(json['id']).isEmpty ? null : _stringOf(json['id']),
    name: _stringOf(json['name']).trim().isEmpty ? '未命名资料库' : _stringOf(json['name']),
    nodes: [
      for (final item in (json['nodes'] as List? ?? const []))
        if (item is Map) LoreNode.fromJson(Map<String, Object?>.from(item)),
    ],
    edges: [
      for (final item in (json['edges'] as List? ?? const []))
        if (item is Map) LoreEdge.fromJson(Map<String, Object?>.from(item)),
    ],
    worldbookIds: _stringList(json['worldbookIds']),
    defaultMounted: json['defaultMounted'] == true,
    chatOverrides: {
      for (final entry in (json['chatOverrides'] as Map? ?? const {}).entries)
        if (entry.key is String && entry.value is bool)
          entry.key as String: entry.value as bool,
    },
    createdAt: _intOf(json['createdAt'], DateTime.now().millisecondsSinceEpoch),
    updatedAt: _intOf(json['updatedAt'], DateTime.now().millisecondsSinceEpoch),
  );
}

final class LoreBankItem {
  LoreBankItem({
    String? id,
    required this.title,
    required this.content,
    List<String> tags = const [],
    this.turnFrom = '',
    this.turnTo = '',
    this.entryId = '',
    int? createdAtMs,
    int? archivedAtMs,
    this.pinned = false,
    this.weight = 1.0,
    this.hits = 0,
    this.source = 'ltm',
  }) : id = id ?? _newId('mb'),
       tags = List.unmodifiable(tags),
       createdAtMs = createdAtMs ?? DateTime.now().millisecondsSinceEpoch,
       archivedAtMs = archivedAtMs ?? DateTime.now().millisecondsSinceEpoch;

  final String id;
  String title;
  String content;
  List<String> tags;
  String turnFrom;
  String turnTo;
  String entryId;
  final int createdAtMs;
  final int archivedAtMs;
  bool pinned;
  double weight;
  int hits;
  final String source;

  bool get hasTurnRange => turnFrom.isNotEmpty && turnTo.isNotEmpty;

  LoreBankItem copyWith({
    String? title,
    String? content,
    List<String>? tags,
    bool? pinned,
    int? hits,
  }) => LoreBankItem(
    id: id,
    title: title ?? this.title,
    content: content ?? this.content,
    tags: tags ?? this.tags,
    turnFrom: turnFrom,
    turnTo: turnTo,
    entryId: entryId,
    createdAtMs: createdAtMs,
    archivedAtMs: archivedAtMs,
    pinned: pinned ?? this.pinned,
    weight: weight,
    hits: hits ?? this.hits,
    source: source,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'content': content,
    'tags': tags,
    'turnFrom': turnFrom,
    'turnTo': turnTo,
    'entryId': entryId,
    'createdAtMs': createdAtMs,
    'archivedAtMs': archivedAtMs,
    'pinned': pinned,
    'weight': weight,
    'hits': hits,
    'source': source,
  };

  factory LoreBankItem.fromJson(Map<String, Object?> json) => LoreBankItem(
    id: _stringOf(json['id']).isEmpty ? null : _stringOf(json['id']),
    title: _stringOf(json['title']),
    content: _stringOf(json['content']),
    tags: _stringList(json['tags']),
    turnFrom: _stringOf(json['turnFrom']),
    turnTo: _stringOf(json['turnTo']),
    entryId: _stringOf(json['entryId']),
    createdAtMs: _intOf(json['createdAtMs'], DateTime.now().millisecondsSinceEpoch),
    archivedAtMs: _intOf(json['archivedAtMs'], DateTime.now().millisecondsSinceEpoch),
    pinned: json['pinned'] == true,
    weight: _doubleOf(json['weight'], 1.0),
    hits: _intOf(json['hits']),
    source: _stringOf(json['source'], 'ltm'),
  );
}

final class LoreBank {
  LoreBank({required this.chatId, List<LoreBankItem> items = const []})
    : items = List.of(items);

  final String chatId;
  final List<LoreBankItem> items;

  Map<String, Object?> toJson() => {
    'chatId': chatId,
    'items': [for (final item in items) item.toJson()],
  };

  factory LoreBank.fromJson(String chatId, Map<String, Object?> json) =>
      LoreBank(
        chatId: chatId,
        items: [
          for (final item in (json['items'] as List? ?? const []))
            if (item is Map)
              LoreBankItem.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

final class LoreSettings {
  const LoreSettings({
    this.enabled = true,
    this.libTopK = 6,
    this.libBudgetChars = 900,
    this.libHopDecay = 0.6,
    this.libNodeMaxChars = 300,
    this.libMinScore = 0.12,
    this.memTopK = 4,
    this.memBudgetChars = 1200,
    this.memThreshold = 0.15,
    this.memAgeStep = 0.02,
    this.memAgeMax = 0.8,
    this.memOriginalBudgetChars = 800,
    this.memOriginalMinScore = 0.5,
    this.archiveThreshold = 20,
    this.archiveKeep = 6,
    this.autoArchive = true,
    this.maxMounted = 3,
  });

  final bool enabled;
  final int libTopK;
  final int libBudgetChars;
  final double libHopDecay;
  final int libNodeMaxChars;
  final double libMinScore;
  final int memTopK;
  final int memBudgetChars;
  final double memThreshold;
  final double memAgeStep;
  final double memAgeMax;
  final int memOriginalBudgetChars;
  final double memOriginalMinScore;
  final int archiveThreshold;
  final int archiveKeep;
  final bool autoArchive;
  final int maxMounted;

  LoreSettings copyWith({
    bool? enabled,
    int? libTopK,
    int? libBudgetChars,
    double? libHopDecay,
    int? libNodeMaxChars,
    double? libMinScore,
    int? memTopK,
    int? memBudgetChars,
    double? memThreshold,
    double? memAgeStep,
    double? memAgeMax,
    int? memOriginalBudgetChars,
    double? memOriginalMinScore,
    int? archiveThreshold,
    int? archiveKeep,
    bool? autoArchive,
    int? maxMounted,
  }) => LoreSettings(
    enabled: enabled ?? this.enabled,
    libTopK: libTopK ?? this.libTopK,
    libBudgetChars: libBudgetChars ?? this.libBudgetChars,
    libHopDecay: libHopDecay ?? this.libHopDecay,
    libNodeMaxChars: libNodeMaxChars ?? this.libNodeMaxChars,
    libMinScore: libMinScore ?? this.libMinScore,
    memTopK: memTopK ?? this.memTopK,
    memBudgetChars: memBudgetChars ?? this.memBudgetChars,
    memThreshold: memThreshold ?? this.memThreshold,
    memAgeStep: memAgeStep ?? this.memAgeStep,
    memAgeMax: memAgeMax ?? this.memAgeMax,
    memOriginalBudgetChars:
        memOriginalBudgetChars ?? this.memOriginalBudgetChars,
    memOriginalMinScore: memOriginalMinScore ?? this.memOriginalMinScore,
    archiveThreshold: archiveThreshold ?? this.archiveThreshold,
    archiveKeep: archiveKeep ?? this.archiveKeep,
    autoArchive: autoArchive ?? this.autoArchive,
    maxMounted: maxMounted ?? this.maxMounted,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'libTopK': libTopK,
    'libBudgetChars': libBudgetChars,
    'libHopDecay': libHopDecay,
    'libNodeMaxChars': libNodeMaxChars,
    'libMinScore': libMinScore,
    'memTopK': memTopK,
    'memBudgetChars': memBudgetChars,
    'memThreshold': memThreshold,
    'memAgeStep': memAgeStep,
    'memAgeMax': memAgeMax,
    'memOriginalBudgetChars': memOriginalBudgetChars,
    'memOriginalMinScore': memOriginalMinScore,
    'archiveThreshold': archiveThreshold,
    'archiveKeep': archiveKeep,
    'autoArchive': autoArchive,
    'maxMounted': maxMounted,
  };

  factory LoreSettings.fromJson(Map<String, Object?> json) {
    const d = LoreSettings();
    return LoreSettings(
      enabled: json['enabled'] is bool ? json['enabled'] as bool : d.enabled,
      libTopK: _intOf(json['libTopK'], d.libTopK).clamp(1, 30),
      libBudgetChars: _intOf(json['libBudgetChars'], d.libBudgetChars).clamp(100, 8000),
      libHopDecay: _doubleOf(json['libHopDecay'], d.libHopDecay).clamp(0.0, 1.0),
      libNodeMaxChars: _intOf(json['libNodeMaxChars'], d.libNodeMaxChars).clamp(40, 2000),
      libMinScore: _doubleOf(json['libMinScore'], d.libMinScore).clamp(0.0, 1.0),
      memTopK: _intOf(json['memTopK'], d.memTopK).clamp(1, 20),
      memBudgetChars: _intOf(json['memBudgetChars'], d.memBudgetChars).clamp(100, 8000),
      memThreshold: _doubleOf(json['memThreshold'], d.memThreshold).clamp(0.0, 1.0),
      memAgeStep: _doubleOf(json['memAgeStep'], d.memAgeStep).clamp(0.0, 0.2),
      memAgeMax: _doubleOf(json['memAgeMax'], d.memAgeMax).clamp(0.0, 0.98),
      memOriginalBudgetChars: _intOf(json['memOriginalBudgetChars'], d.memOriginalBudgetChars).clamp(0, 8000),
      memOriginalMinScore: _doubleOf(json['memOriginalMinScore'], d.memOriginalMinScore).clamp(0.0, 1.0),
      archiveThreshold: _intOf(json['archiveThreshold'], d.archiveThreshold).clamp(2, 500),
      archiveKeep: _intOf(json['archiveKeep'], d.archiveKeep).clamp(0, 100),
      autoArchive: json['autoArchive'] is bool ? json['autoArchive'] as bool : d.autoArchive,
      maxMounted: _intOf(json['maxMounted'], d.maxMounted).clamp(1, 16),
    );
  }
}

final class LoreDocument {
  LoreDocument({
    List<LoreLibrary> libraries = const [],
    Map<String, LoreBank> banks = const {},
    this.settings = const LoreSettings(),
  }) : libraries = List.of(libraries),
       banks = Map.of(banks);

  factory LoreDocument.empty() => LoreDocument();

  List<LoreLibrary> libraries;
  Map<String, LoreBank> banks;
  LoreSettings settings;

  LoreBank bankOf(String chatId) =>
      banks.putIfAbsent(chatId, () => LoreBank(chatId: chatId));

  LoreBank? bankOrNull(String chatId) => banks[chatId];

  LoreLibrary? libraryById(String id) {
    for (final library in libraries) {
      if (library.id == id) return library;
    }
    return null;
  }

  List<LoreLibrary> mountedLibraries(String chatId) => [
    for (final library in libraries)
      if (library.mountedFor(chatId)) library,
  ];

  Map<String, Object?> toJson() => {
    'version': 1,
    'libraries': [for (final library in libraries) library.toJson()],
    'banks': {
      for (final entry in banks.entries) entry.key: entry.value.toJson(),
    },
    'settings': settings.toJson(),
  };

  factory LoreDocument.fromJson(Map<String, Object?> json) => LoreDocument(
    libraries: [
      for (final item in (json['libraries'] as List? ?? const []))
        if (item is Map) LoreLibrary.fromJson(Map<String, Object?>.from(item)),
    ],
    banks: {
      for (final entry in (json['banks'] as Map? ?? const {}).entries)
        if (entry.key is String && entry.value is Map)
          entry.key as String: LoreBank.fromJson(
            entry.key as String,
            Map<String, Object?>.from(entry.value as Map),
          ),
    },
    settings: json['settings'] is Map
        ? LoreSettings.fromJson(Map<String, Object?>.from(json['settings'] as Map))
        : const LoreSettings(),
  );
}
