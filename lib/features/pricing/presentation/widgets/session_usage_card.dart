// 当前会话侧栏的用量摘要卡：整段对话的 Token、缓存命中率、费用与字数。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../data/chat_usage_ledger.dart';
import '../../data/pricing_store.dart';
import '../../domain/models/model_price.dart';
import '../../domain/services/usage_cost.dart';

class SessionUsageCard extends StatelessWidget {
  const SessionUsageCard({
    super.key,
    required this.sessionId,
    this.characters,
  });

  final String sessionId;
  final int? characters;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return ListenableBuilder(
      listenable: Listenable.merge([
        ChatUsageLedger.instance,
        PricingStore.instance,
      ]),
      builder: (context, _) {
        ChatUsageLedger.instance.ensureLoaded();
        PricingStore.instance.ensureLoaded();
        final calls = ChatUsageLedger.instance.callsFor(sessionId);
        final summary = SessionUsageSummary.aggregate(
          calls,
          PricingStore.instance,
        );
        final hasUsage = summary.calls > 0;
        final hit = (summary.cacheHitRate * 100).toStringAsFixed(0);
        final tiles = <(String, String)>[
          (
            s.text('Token', 'Tokens'),
            hasUsage
                ? formatTokenCount(summary.totalTokens)
                : '—',
          ),
          (
            s.text('缓存命中', 'Cache hit'),
            hasUsage ? '$hit%' : '—',
          ),
          (
            s.text('费用', 'Cost'),
            summary.hasCost ? summary.costLabel : '—',
          ),
          (
            s.text('字数', 'Chars'),
            characters == null ? '—' : '$characters',
          ),
        ];
        return Container(
          key: const Key('session-usage-card'),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: nyx.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: nyx.border.withValues(alpha: 0.7),
              width: 0.75,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.data_usage_rounded, size: 15, color: nyx.muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      s.text('本对话用量', 'Conversation usage'),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: nyx.muted,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (hasUsage)
                    Text(
                      s.text(
                        '输入 ${formatTokenCount(summary.inputTokens)} · 未命中 ${formatTokenCount(summary.uncachedInputTokens)} · 输出 ${formatTokenCount(summary.outputTokens)}',
                        'In ${formatTokenCount(summary.inputTokens)} · Miss ${formatTokenCount(summary.uncachedInputTokens)} · Out ${formatTokenCount(summary.outputTokens)}',
                      ),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: nyx.muted,
                        fontSize: 9.5,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final (label, value) in tiles)
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: nyx.muted,
                              fontSize: 10,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: nyx.text,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              if (!hasUsage) ...[
                const SizedBox(height: 6),
                Text(
                  s.text(
                    '生成回复后自动统计 Token、缓存命中率与费用（需在设置 → 模型价格表填价）。',
                    'Token, cache hit and cost are tracked after replies (add prices in Settings → Model Pricing).',
                  ),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: nyx.muted,
                    fontSize: 10,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
