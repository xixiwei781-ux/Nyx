// 当前会话的「资源副本演化」设置面板：开关、间隔轮数、立即演化与清空副本。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/copies/data/chat_copy_store.dart';
import 'package:nyx/features/copies/domain/models/chat_copy_models.dart';

import '../services/chat_copy_evolve_scheduler.dart';
import '../view_models/chat_view_model.dart';

Future<void> showChatCopyEvolveSheet({
  required BuildContext context,
  required ChatViewModel model,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _ChatCopyEvolveSheet(model: model),
);

class _ChatCopyEvolveSheet extends StatefulWidget {
  const _ChatCopyEvolveSheet({required this.model});
  final ChatViewModel model;

  @override
  State<_ChatCopyEvolveSheet> createState() => _ChatCopyEvolveSheetState();
}

class _ChatCopyEvolveSheetState extends State<_ChatCopyEvolveSheet> {
  final _store = ChatCopyStore.instance;

  @override
  void initState() {
    super.initState();
    _store.ensureLoaded();
  }

  Future<void> _toggle(bool enabled) async {
    final sessionId = widget.model.sessionId;
    if (sessionId == null) return;
    await _store.ensureLoaded();
    _store.updateSettings(sessionId, (s) => s.copyWith(enabled: enabled));
    widget.model.copies.schedule();
  }

  Future<void> _setInterval(int interval) async {
    final sessionId = widget.model.sessionId;
    if (sessionId == null) return;
    await _store.ensureLoaded();
    _store.updateSettings(sessionId, (s) => s.copyWith(interval: interval));
    widget.model.copies.schedule();
  }

  Future<void> _runNow() async {
    final ok = await widget.model.copies.runNow();
    if (!mounted) return;
    final s = NyxStrings.of(context);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? s.text('副本演化完成。', 'Copies updated.')
              : s.text(
                  '演化未完成：${widget.model.copies.lastError ?? '条件未满足或已取消'}',
                  'Evolution did not complete: ${widget.model.copies.lastError ?? 'not ready or cancelled'}',
                ),
        ),
      ),
    );
  }

  void _clearCopies() {
    final sessionId = widget.model.sessionId;
    if (sessionId == null) return;
    _store.clearCopies(sessionId);
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final sessionId = widget.model.sessionId;
    if (sessionId == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([_store, widget.model.copies]),
      builder: (context, _) {
        final doc = _store.docFor(sessionId);
        final settings = doc?.settings ?? const ChatCopySettings();
        final running = widget.model.copies.running;
        final lastError = widget.model.copies.lastError;
        final worldbookCount = doc?.worldbooks.values
                .fold<int>(0, (sum, m) => sum + m.length) ??
            0;
        final loreCount =
            doc?.lore.values.fold<int>(0, (sum, m) => sum + m.length) ?? 0;
        final rounds = widget.model.currentSession?.turns
                .where((turn) => turn.status.name == 'complete')
                .length ??
            0;
        final bottom = MediaQuery.viewInsetsOf(context).bottom;
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + bottom),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(
                  s.text('资源副本演化', 'Resource Copy Evolution'),
                  style: theme.textTheme.titleMedium,
                ),
                Text(
                  s.text(
                    '本对话的角色卡、世界书与资料库以"副本"生效：原件保持不变，AI 在每完成 N 轮对话后，'
                    '会按最近剧情更新角色卡覆盖（描述 / 性格 / 场景）、世界书条目副本与资料库节点副本。',
                    'This chat uses copies of the character card, worldbooks and lore. '
                    'Every N completed turns, the model updates its copies to reflect plot changes.',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
                ),
                SwitchListTile(
                  key: const Key('copies-enabled'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.text('启用副本自动演化', 'Auto-evolve copies')),
                  subtitle: Text(
                    s.text(
                      '使用「后台决策」模型（未指定则沿用主模型），不会打断聊天。',
                      'Uses the decision model (or main model); does not interrupt chatting.',
                    ),
                  ),
                  value: settings.enabled,
                  onChanged: _toggle,
                ),
                Text(
                  s.text('演化间隔（每多少轮）', 'Interval (turns)'),
                  style: theme.textTheme.labelMedium?.copyWith(color: nyx.muted),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final value in ChatCopyEvolveScheduler.intervalChoices)
                      ChoiceChip(
                        key: Key('copies-interval-$value'),
                        label: Text('$value'),
                        selected: settings.interval == value,
                        onSelected: (_) => _setInterval(value),
                      ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: nyx.surfaceAlt,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: nyx.border.withValues(alpha: 0.6),
                      width: 0.7,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        s.text(
                          '当前对话 $rounds 轮 · 已演化 ${settings.runCount} 次 · '
                          '上次在第 ${settings.lastRunTurnCount} 轮',
                          '$rounds turns · evolved ${settings.runCount} times · '
                          'last at turn ${settings.lastRunTurnCount}',
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                      Text(
                        s.text(
                          '副本数量：世界书条目 $worldbookCount · 资料库节点 $loreCount'
                          '（角色卡副本随会话覆盖保存）',
                          'Copies: $worldbookCount worldbook entries · $loreCount lore nodes',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: nyx.muted,
                        ),
                      ),
                      if (settings.lastSummary != null &&
                          settings.lastSummary!.trim().isNotEmpty)
                        Text(
                          s.text(
                            '最近演化：${settings.lastSummary}',
                            'Latest: ${settings.lastSummary}',
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: nyx.muted,
                          ),
                        ),
                      if (running)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: LinearProgressIndicator(
                            semanticsLabel: s.text('正在演化', 'Evolving'),
                          ),
                        ),
                      if (lastError != null && !running)
                        Text(
                          s.text('上次失败：$lastError', 'Last error: $lastError'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                    ],
                  ),
                ),
                Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('copies-run-now'),
                        onPressed: running ? null : _runNow,
                        icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                        label: Text(s.text('立即演化一次', 'Evolve now')),
                      ),
                    ),
                    OutlinedButton(
                      key: const Key('copies-clear'),
                      onPressed: (worldbookCount == 0 && loreCount == 0)
                          ? null
                          : _clearCopies,
                      child: Text(s.text('清空副本', 'Clear copies')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
