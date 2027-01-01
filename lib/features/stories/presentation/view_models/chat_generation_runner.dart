// 通过带安全身份的生成服务消费流式正文与临时推理，隔离迟到结果并更新当前轮；支持模型工具调用循环（function calling）。
import 'dart:async';
import 'dart:convert';

import 'package:nyx/features/integrations/domain/models/agent_tool.dart';
import 'package:nyx/features/model_settings/domain/models/model_execution_plan.dart';
import 'package:nyx/features/plugins/domain/models/nyx_generation_options.dart';
import 'package:nyx/features/pricing/domain/models/model_price.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_event.dart';
import '../../domain/models/chat_generation_signal.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_generation_service.dart';
import 'chat_generation_adapter.dart';
import 'chat_generation_attempt.dart';
import 'chat_generation_controller.dart';

enum _RoundKind { completed, toolCalls, failed, cancelled }

final class _RoundResult {
  const _RoundResult(this.kind, {this.toolCalls = const [], this.text = '', this.providerParts = const []});
  final _RoundKind kind;
  final List<Map<String, Object?>> toolCalls;
  final String text;
  final List<Map<String, Object?>> providerParts;

  static const completed = _RoundResult(_RoundKind.completed);
  static const failed = _RoundResult(_RoundKind.failed);
  static const cancelled = _RoundResult(_RoundKind.cancelled);
}

final class ChatGenerationRunner {
  const ChatGenerationRunner(this.repository, {this.generations});
  final ChatGenerationRepository repository;

  /// Share a session-owned service for cancellation by id and injections.
  final ChatGenerationService? generations;

  static const _maxToolCallsPerRound = 8;
  static const _maxToolResultChars = 8000;
  static final _validToolName = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  Future<void> run({
    required ChatGenerationAttempt attempt,
    required bool Function() isCurrent,
    required void Function() onDelta,
    required void Function() onReasoningDelta,
    required FutureOr<void> Function() onComplete,
    required void Function(ChatFailureKind, ChatTurnStatus) onFailure,
    void Function(int? reportedContextLimit)? onContextOverflow,
    void Function()? onCandidateProgress,

    /// What a finished reply is kept as; null keeps it as it arrived.
    Future<String> Function(String text)? rewriteReply,

    /// 每轮请求前解析可用工具（网络搜索、MCP 等）；为空或返回空列表时行为与普通生成一致。
    Future<List<AgentTool>> Function()? resolveTools,
    int maxToolRounds = 4,

    /// 每轮服务商报告的 Token 用量（含缓存命中）。
    void Function(ChatUsageMetrics metrics)? onUsage,
  }) async {
    var tools = const <AgentTool>[];
    if (resolveTools != null && !attempt.isImpersonation) {
      try {
        tools = List.unmodifiable([
          for (final tool in await resolveTools())
            if (_validToolName.hasMatch(tool.name)) tool,
        ]);
      } catch (_) {
        tools = const <AgentTool>[];
      }
    }
    if (!isCurrent()) return;
    final history = <ChatMessage>[];
    final rounds = maxToolRounds.clamp(1, 8);
    for (var round = 0; ; round++) {
      final allowTools =
          tools.isNotEmpty && round < rounds && history.length < 96;
      final result = await _runRound(
        attempt: attempt,
        isCurrent: isCurrent,
        onDelta: onDelta,
        onReasoningDelta: onReasoningDelta,
        onFailure: onFailure,
        onContextOverflow: onContextOverflow,
        onCandidateProgress: onCandidateProgress,
        rewriteReply: rewriteReply,
        onUsage: onUsage,
        tools: allowTools ? tools : const <AgentTool>[],
        history: history,
      );
      if (!isCurrent()) return;
      switch (result.kind) {
        case _RoundKind.completed:
          await onComplete();
          return;
        case _RoundKind.failed:
        case _RoundKind.cancelled:
          return;
        case _RoundKind.toolCalls:
          if (!attempt.isImpersonation) {
            // 中间轮的说明文字不计入最终回复，清空后由最终轮重新流式输出。
            attempt.updateReply(
              (reply) => reply.withReply(
                text: '',
                status: ChatTurnStatus.generating,
              ),
            );
            onDelta();
          }
          history.add(
            ChatMessage(
              role: ChatMessageRole.assistant,
              content: result.text,
              toolCalls: result.toolCalls,
              providerParts: result.providerParts,
            ),
          );
          var executed = 0;
          for (final call in result.toolCalls) {
            if (executed >= _maxToolCallsPerRound) break;
            executed++;
            final id = call['id'];
            final function = call['function'];
            final callId = id is String && id.isNotEmpty
                ? id
                : 'call-${round + 1}-$executed';
            final name = function is Map && function['name'] is String
                ? function['name'] as String
                : '';
            Map<String, Object?> arguments = const {};
            final rawArgs = function is Map ? function['arguments'] : null;
            if (rawArgs is String && rawArgs.trim().isNotEmpty) {
              try {
                final decoded = jsonDecode(rawArgs);
                if (decoded is Map) {
                  arguments = Map<String, Object?>.from(decoded);
                }
              } catch (_) {
                // 参数不是合法 JSON 时按空参数调用，由工具自身校验。
              }
            } else if (rawArgs is Map) {
              arguments = Map<String, Object?>.from(rawArgs);
            }
            final tool = tools.where((item) => item.name == name).firstOrNull;
            String output;
            if (tool == null) {
              output = '工具 "$name" 不存在或当前不可用。';
            } else {
              try {
                output = await tool
                    .invoke(arguments)
                    .timeout(const Duration(seconds: 90));
              } catch (error) {
                output = '工具执行失败：$error';
              }
            }
            if (!isCurrent()) return;
            if (output.isEmpty) output = '（无输出）';
            if (output.length > _maxToolResultChars) {
              output = '${output.substring(0, _maxToolResultChars)}…';
            }
            history.add(
              ChatMessage(
                role: ChatMessageRole.user,
                content: output,
                toolCallId: callId,
                toolName: name,
              ),
            );
          }
          continue;
      }
    }
  }

  Future<_RoundResult> _runRound({
    required ChatGenerationAttempt attempt,
    required bool Function() isCurrent,
    required void Function() onDelta,
    required void Function() onReasoningDelta,
    required void Function(ChatFailureKind, ChatTurnStatus) onFailure,
    void Function(int? reportedContextLimit)? onContextOverflow,
    void Function()? onCandidateProgress,
    Future<String> Function(String text)? rewriteReply,
    void Function(ChatUsageMetrics metrics)? onUsage,
    required List<AgentTool> tools,
    required List<ChatMessage> history,
  }) async {
    ChatGenerationController? activeOperation;
    try {
      if (!isCurrent()) return _RoundResult.cancelled;
      final extra = List<ChatMessage>.of(history);
      final basePrepare = attempt.prepareMessages;
      final List<ChatMessage> initialMessages;
      Future<List<ChatMessage>> Function(ModelExecutionCandidate candidate)?
          wrappedPrepare;
      if (extra.isEmpty) {
        initialMessages = attempt.messages;
      } else if (basePrepare == null) {
        initialMessages = [...attempt.messages, ...extra];
      } else {
        initialMessages = attempt.messages;
        final prepare = basePrepare;
        wrappedPrepare = (candidate) async => [
          ...await prepare(candidate),
          ...extra,
        ];
      }
      final options = tools.isEmpty
          ? null
          : NyxGenerationOptions(
              tools: [for (final tool in tools) tool.definition],
            );
      final generation = (generations ?? ChatGenerationService(repository))
          .start(
            targetTurnId: attempt.turnId!,
            plan: attempt.plan!,
            messages: initialMessages,
            prepareMessages: wrappedPrepare,
            request: attempt.generationRequest,
            sampling: attempt.sampling,
            toolOptions: options,
            isCurrent: isCurrent,
            onAttempts: (attempts) {
              if (attempt.isImpersonation) return;
              attempt.updateReply(
                (reply) =>
                    reply.withRouting(reply.routing!.withAttempts(attempts)),
              );
              onDelta();
            },
          );
      attempt.generationId = generation.id;
      final operation = ChatGenerationController(
        ChatGenerationAdapter(generation),
      );
      activeOperation = operation;
      attempt.operation = operation;
      events:
      await for (final event in operation.events) {
        if (!isCurrent()) return _RoundResult.cancelled;
        if (operation.isCancelled) break;
        switch (event) {
          case ChatReasoningDelta(:final text):
            if (attempt.appendReasoning(text)) {
              onReasoningDelta();
            }
          case ChatTextDelta(:final text):
            if (attempt.isImpersonation) {
              if (text.length >
                  ChatMessageLimits.user - attempt.candidateLength) {
                onFailure(
                  ChatFailureKind.responseTooLarge,
                  ChatTurnStatus.truncated,
                );
                return _RoundResult.failed;
              }
              if (text.isNotEmpty) {
                attempt.appendCandidate(text);
                onCandidateProgress?.call();
              }
              continue;
            }
            final currentText = attempt.turn!.assistantText;
            if (text.length >
                ChatMessageLimits.assistant - currentText.length) {
              // 单次输出的限制不含续写前缀；不可让整条候选变得无法落盘。
              onFailure(
                ChatFailureKind.responseTooLarge,
                ChatTurnStatus.truncated,
              );
              return _RoundResult.failed;
            }
            attempt.updateReply(
              (reply) => reply.withReply(
                text: currentText + text,
                status: ChatTurnStatus.generating,
              ),
            );
            onDelta();
          case ChatCompleted(
            :final reason,
            :final toolCalls,
            :final providerParts,
            :final usage,
          ):
            if (usage != null) onUsage?.call(usage);
            if (reason == ChatFinishReason.stop &&
                toolCalls.isNotEmpty &&
                tools.isNotEmpty) {
              return _RoundResult(
                _RoundKind.toolCalls,
                toolCalls: toolCalls,
                text: attempt.isImpersonation
                    ? attempt.candidate
                    : attempt.turn!.assistantText,
                providerParts: providerParts,
              );
            }
            final generated = attempt.isImpersonation
                ? attempt.candidate
                : attempt.turn!.assistantText;
            if (generated.trim().isEmpty) {
              onFailure(ChatFailureKind.emptyResponse, ChatTurnStatus.failed);
              return _RoundResult.failed;
            }
            if (rewriteReply != null) {
              final prefix = attempt.continuationPrefix;
              final source = attempt.isContinuation
                  ? generated.substring(prefix.length)
                  : generated;
              final kept = await operation.untilCancelled(
                () => rewriteReply(source),
              );
              if (!isCurrent()) return _RoundResult.cancelled;
              if (kept == null || operation.isCancelled) break events;
              if (attempt.isImpersonation) {
                // 改写后重新检查整份草稿；超限时保留已接收的原文。
                if (kept.length > ChatMessageLimits.user) {
                  onFailure(
                    ChatFailureKind.responseTooLarge,
                    ChatTurnStatus.truncated,
                  );
                  return _RoundResult.failed;
                }
                attempt.replaceCandidate(kept);
                onCandidateProgress?.call();
              } else {
                if (kept.length >
                    ChatMessageLimits.assistant - prefix.length) {
                  // 改写失败保留已接收正文，并明确结束为超限，避免显示为成功。
                  onFailure(
                    ChatFailureKind.responseTooLarge,
                    ChatTurnStatus.truncated,
                  );
                  return _RoundResult.failed;
                }
                attempt.updateReply(
                  (reply) => reply.withReply(
                    text: prefix + kept,
                    status: ChatTurnStatus.generating,
                  ),
                );
              }
            }
            if (!isCurrent()) return _RoundResult.cancelled;
            if (operation.isCancelled) break events;
            if (reason == ChatFinishReason.stop) {
              if (!attempt.isImpersonation) {
                attempt.updateReply(
                  (reply) => reply.withReply(
                    text: reply.text,
                    status: ChatTurnStatus.complete,
                  ),
                );
              }
              return _RoundResult.completed;
            }
            onFailure(
              reason == ChatFinishReason.length
                  ? ChatFailureKind.length
                  : ChatFailureKind.contentFilter,
              ChatTurnStatus.truncated,
            );
            return _RoundResult.failed;
        }
      }
      if (isCurrent()) {
        final result = await generation.result;
        if (isCurrent()) {
          onFailure(
            ChatFailureKind.interrupted,
            operation.isCancelled ||
                    result.kind == ChatGenerationResultKind.stopped
                ? ChatTurnStatus.stopped
                : ChatTurnStatus.failed,
          );
        }
      }
      return _RoundResult.failed;
    } catch (error) {
      if (!isCurrent()) return _RoundResult.cancelled;
      if (activeOperation?.isCancelled ?? false) {
        onFailure(ChatFailureKind.interrupted, ChatTurnStatus.stopped);
      } else {
        if (error is ChatFailure &&
            error.kind == ChatFailureKind.requestTooLarge) {
          onContextOverflow?.call(error.reportedContextLimit);
        }
        onFailure(
          error is ChatFailure ? error.kind : ChatFailureKind.request,
          ChatTurnStatus.failed,
        );
      }
      return _RoundResult.failed;
    } finally {
      activeOperation?.cancel();
    }
  }
}
