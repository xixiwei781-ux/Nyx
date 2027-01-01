// 模型价格条目与费用计算：按每百万 Token 的输入 / 缓存命中 / 输出单价计费，支持通配匹配。
import 'dart:math' as math;

final class ModelPriceEntry {
  const ModelPriceEntry({
    required this.id,
    required this.pattern,
    this.label = '',
    this.inputPerMillion = 0,
    this.cachedInputPerMillion = 0,
    this.outputPerMillion = 0,
    this.unit = '¥',
  });

  final String id;

  /// 模型 ID（可带供应商前缀），支持 * 与 ? 通配，大小写不敏感。
  final String pattern;
  final String label;

  /// 每 100 万 Token 的价格（未命中缓存的输入）。
  final double inputPerMillion;

  /// 每 100 万 Token 的缓存命中输入价格；为 0 时按 [inputPerMillion] 计。
  final double cachedInputPerMillion;

  /// 每 100 万 Token 的输出价格。
  final double outputPerMillion;

  /// 计价单位：¥ / $ / 积分。
  final String unit;

  String get displayName => label.trim().isEmpty ? pattern : label.trim();

  ModelPriceEntry copyWith({
    String? pattern,
    String? label,
    double? inputPerMillion,
    double? cachedInputPerMillion,
    double? outputPerMillion,
    String? unit,
  }) => ModelPriceEntry(
    id: id,
    pattern: pattern ?? this.pattern,
    label: label ?? this.label,
    inputPerMillion: inputPerMillion ?? this.inputPerMillion,
    cachedInputPerMillion:
        cachedInputPerMillion ?? this.cachedInputPerMillion,
    outputPerMillion: outputPerMillion ?? this.outputPerMillion,
    unit: unit ?? this.unit,
  );

  bool matches(String modelId, {String providerName = ''}) {
    final p = pattern.trim().toLowerCase();
    if (p.isEmpty) return false;
    final id = modelId.trim().toLowerCase();
    final candidates = <String>[
      id,
      if (providerName.trim().isNotEmpty)
        '${providerName.trim().toLowerCase()}/$id',
    ];
    if (!p.contains('*') && !p.contains('?')) {
      return candidates.any((c) => c == p || c.endsWith('/$p'));
    }
    final regex = RegExp(
      '^${p.split('').map((ch) => switch (ch) {
            '*' => '.*',
            '?' => '.',
            _ => RegExp.escape(ch),
          }).join()}\$',
    );
    return candidates.any(regex.hasMatch);
  }

  /// 具体程度：精确匹配优先于通配，用于同模型多条规则时的取舍。
  int get specificity => pattern.contains('*') || pattern.contains('?')
      ? pattern.replaceAll(RegExp(r'[*?]'), '').length
      : 1000 + pattern.length;

  /// 依据归一化后的 Token 数计算费用。cachedTokens 是输入中命中缓存的部分。
  double costFor({
    required int inputTokens,
    required int cachedTokens,
    required int outputTokens,
  }) {
    final input = math.max(0, inputTokens);
    final cached = math.max(0, cachedTokens).clamp(0, input);
    final miss = input - cached;
    final cachedPrice = cachedInputPerMillion > 0
        ? cachedInputPerMillion
        : inputPerMillion;
    return (miss * inputPerMillion +
            cached * cachedPrice +
            math.max(0, outputTokens) * outputPerMillion) /
        1000000;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'pattern': pattern,
    'label': label,
    'inputPerMillion': inputPerMillion,
    'cachedInputPerMillion': cachedInputPerMillion,
    'outputPerMillion': outputPerMillion,
    'unit': unit,
  };

  factory ModelPriceEntry.fromJson(Map<String, Object?> json) {
    double number(Object? value) =>
        value is num && value.isFinite ? value.toDouble() : 0;
    return ModelPriceEntry(
      id: json['id'] is String && (json['id']! as String).isNotEmpty
          ? json['id']! as String
          : 'price-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
      pattern: json['pattern'] is String ? json['pattern']! as String : '',
      label: json['label'] is String ? json['label']! as String : '',
      inputPerMillion: math.max(0, number(json['inputPerMillion'])),
      cachedInputPerMillion: math.max(0, number(json['cachedInputPerMillion'])),
      outputPerMillion: math.max(0, number(json['outputPerMillion'])),
      unit: json['unit'] is String && (json['unit']! as String).isNotEmpty
          ? json['unit']! as String
          : '¥',
    );
  }
}

/// 一轮生成的真实 Token 统计（由 ChatResponseUsage 归一化得到）。
final class ChatUsageMetrics {
  const ChatUsageMetrics({
    required this.modelId,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.cachedTokens = 0,
    this.cacheWriteTokens = 0,
    this.totalTokens = 0,
    this.reported = false,
  });

  final String modelId;

  /// 输入总量（含缓存命中与缓存写入）。
  final int inputTokens;
  final int outputTokens;

  /// 输入中命中服务商缓存的部分（OpenAI cached_tokens / Anthropic cache_read / Gemini cachedContentTokenCount）。
  final int cachedTokens;

  /// 写入缓存的新增输入（Anthropic cache_creation）。
  final int cacheWriteTokens;
  final int totalTokens;

  /// 服务商是否返回了真实用量；false 时为本地估算。
  final bool reported;

  bool get hasUsage =>
      reported && (inputTokens > 0 || outputTokens > 0 || totalTokens > 0);

  double get cacheHitRate =>
      inputTokens <= 0 ? 0 : (cachedTokens / inputTokens).clamp(0, 1).toDouble();

  int get uncachedInputTokens =>
      math.max(0, inputTokens - cachedTokens);

  Map<String, Object?> toJson() => {
    'modelId': modelId,
    'inputTokens': inputTokens,
    'outputTokens': outputTokens,
    'cachedTokens': cachedTokens,
    'cacheWriteTokens': cacheWriteTokens,
    'totalTokens': totalTokens,
    'reported': reported,
  };

  factory ChatUsageMetrics.fromJson(Map<String, Object?> json) {
    int integer(Object? value) =>
        value is num && value.isFinite ? math.max(0, value.toInt()) : 0;
    return ChatUsageMetrics(
      modelId: json['modelId'] is String ? json['modelId']! as String : '',
      inputTokens: integer(json['inputTokens']),
      outputTokens: integer(json['outputTokens']),
      cachedTokens: integer(json['cachedTokens']),
      cacheWriteTokens: integer(json['cacheWriteTokens']),
      totalTokens: integer(json['totalTokens']),
      reported: json['reported'] is bool ? json['reported']! as bool : false,
    );
  }
}

String formatTokenCount(int value) {
  if (value >= 1000000) {
    return '${(value / 1000000).toStringAsFixed(2)}M';
  }
  if (value >= 1000) {
    return '${(value / 1000).toStringAsFixed(1)}k';
  }
  return '$value';
}

String formatPrice(double value, String unit) {
  final digits = value >= 1
      ? 2
      : value >= 0.01
      ? 4
      : 6;
  return '$unit${value.toStringAsFixed(digits)}';
}
