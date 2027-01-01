// 定义独立的流式正文、推理增量与完成原因，供生成状态机按类型消费。
import 'package:nyx/features/pricing/domain/models/model_price.dart';

sealed class ChatGenerationEvent {
  const ChatGenerationEvent();
}

final class ChatTextDelta extends ChatGenerationEvent {
  const ChatTextDelta(this.text);

  final String text;

  @override
  String toString() => 'ChatTextDelta(<redacted>)';
}

final class ChatReasoningDelta extends ChatGenerationEvent {
  const ChatReasoningDelta(this.text);

  final String text;

  @override
  String toString() => 'ChatReasoningDelta(<redacted>)';
}

enum ChatFinishReason { stop, length, contentFilter }

final class ChatCompleted extends ChatGenerationEvent {
  const ChatCompleted(
    this.reason, {
    this.toolCalls = const [],
    this.providerFinishReason,
    this.providerParts = const [],
    this.usage,
  });

  final ChatFinishReason reason;
  final List<Map<String, Object?>> toolCalls;
  final String? providerFinishReason;
  final List<Map<String, Object?>> providerParts;

  /// 服务商报告的本轮真实用量（输入 / 缓存命中 / 输出 Token），未报告时为 null。
  final ChatUsageMetrics? usage;

  ChatCompleted withUsage(ChatUsageMetrics? value) => ChatCompleted(
    reason,
    toolCalls: toolCalls,
    providerFinishReason: providerFinishReason,
    providerParts: providerParts,
    usage: value ?? usage,
  );
}
