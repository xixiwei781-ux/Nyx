// 按价格表把每轮真实 Token 换算为费用，并汇总整段对话的 Token、缓存命中率与费用。
import '../../data/chat_usage_ledger.dart';
import '../../data/pricing_store.dart';
import '../models/model_price.dart';

final class UsageCostResult {
  const UsageCostResult({
    this.amount = 0,
    this.unit = '',
    this.priced = false,
  });

  final double amount;
  final String unit;
  final bool priced;

  String get text => priced ? formatPrice(amount, unit) : '';
}

UsageCostResult computeCallCost(ChatUsageCall call, PricingStore pricing) {
  final entry = pricing.find(call.modelId);
  if (entry == null) return const UsageCostResult();
  return UsageCostResult(
    amount: entry.costFor(
      inputTokens: call.inputTokens,
      cachedTokens: call.cachedTokens,
      outputTokens: call.outputTokens,
    ),
    unit: entry.unit,
    priced: true,
  );
}

final class SessionUsageSummary {
  SessionUsageSummary({
    required this.calls,
    required this.inputTokens,
    required this.cachedTokens,
    required this.outputTokens,
    required this.totalTokens,
    required Map<String, double> costByUnit,
  }) : costByUnit = Map.unmodifiable(costByUnit);

  final int calls;
  final int inputTokens;
  final int cachedTokens;
  final int outputTokens;
  final int totalTokens;
  final Map<String, double> costByUnit;

  double get cacheHitRate =>
      inputTokens <= 0 ? 0 : (cachedTokens / inputTokens).clamp(0, 1).toDouble();

  int get uncachedInputTokens =>
      inputTokens > cachedTokens ? inputTokens - cachedTokens : 0;

  bool get hasCost => costByUnit.isNotEmpty;

  String get costLabel {
    if (costByUnit.isEmpty) return '';
    return costByUnit.entries
        .map((entry) => formatPrice(entry.value, entry.key))
        .join(' + ');
  }

  static SessionUsageSummary aggregate(
    List<ChatUsageCall> calls,
    PricingStore pricing,
  ) {
    var input = 0, cached = 0, output = 0, total = 0;
    final costs = <String, double>{};
    for (final call in calls) {
      input += call.inputTokens;
      cached += call.cachedTokens;
      output += call.outputTokens;
      total += call.totalTokens > 0 ? call.totalTokens : call.inputTokens + call.outputTokens;
      final cost = computeCallCost(call, pricing);
      if (cost.priced) {
        costs[cost.unit] = (costs[cost.unit] ?? 0) + cost.amount;
      }
    }
    return SessionUsageSummary(
      calls: calls.length,
      inputTokens: input,
      cachedTokens: cached,
      outputTokens: output,
      totalTokens: total,
      costByUnit: costs,
    );
  }
}

/// 每轮用量的一行摘要：tokens、缓存命中率与费用。
String describeCallUsage(ChatUsageCall call, PricingStore pricing) {
  final parts = <String>[
    '输入 ${formatTokenCount(call.inputTokens)}'
        '${call.cachedTokens > 0 ? ' · 缓存命中 ${(call.inputTokens <= 0 ? 0 : (call.cachedTokens * 100 / call.inputTokens).round()).clamp(0, 100)}%' : ''}'
        ' · 未命中 ${formatTokenCount(call.inputTokens - call.cachedTokens)}',
    '输出 ${formatTokenCount(call.outputTokens)}',
  ];
  final cost = computeCallCost(call, pricing);
  if (cost.priced) parts.add(cost.text);
  return parts.join(' · ');
}
