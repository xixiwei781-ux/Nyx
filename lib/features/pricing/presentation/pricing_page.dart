// 模型价格表：按每百万 Token 维护输入 / 缓存命中 / 输出价格，供每轮与整段对话费用统计使用。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_page_scaffold.dart';

import '../data/pricing_store.dart';
import '../domain/models/model_price.dart';

class PricingPage extends StatefulWidget {
  const PricingPage({super.key});

  @override
  State<PricingPage> createState() => _PricingPageState();
}

class _PricingPageState extends State<PricingPage> {
  final _store = PricingStore.instance;

  @override
  void initState() {
    super.initState();
    _store.ensureLoaded();
  }

  Future<void> _edit([ModelPriceEntry? existing]) async {
    final edited = await showModalBottomSheet<ModelPriceEntry>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _PriceEntrySheet(existing: existing),
    );
    if (edited == null) return;
    _store.upsert(edited);
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final nyx = context.nyx;
    return NyxPageScaffold(
      title: s.text('模型价格表', 'Model Pricing'),
      body: ListenableBuilder(
        listenable: _store,
        builder: (context, _) {
          if (!_store.loaded) {
            return const Center(child: CircularProgressIndicator());
          }
          final entries = [..._store.entries]
            ..sort((a, b) => a.pattern.compareTo(b.pattern));
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: [
              Text(
                s.text(
                  '按服务商价格表填写每百万 Token 的价格（未命中缓存的输入、缓存命中输入、输出）。'
                  '匹配支持模型 ID 或通配，例如 deepseek-*、gpt-4o、openai/gpt-4o。'
                  '保存后，每轮回复下方与当前会话侧栏会显示 Token、缓存命中率与费用；单位可填 ¥、\$ 或「积分」。',
                  'Fill in per-million-token prices (input, cached input, output). '
                  'Patterns accept model IDs or wildcards like deepseek-*. '
                  'Per-turn cost and session totals appear after saving.',
                ),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: nyx.muted,
                ),
              ),
              const SizedBox(height: 12),
              if (entries.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    s.text(
                      '还没有价格条目，点击下方按钮添加。',
                      'No price entries yet. Tap the button below to add one.',
                    ),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: nyx.muted,
                    ),
                  ),
                ),
              for (final entry in entries)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text(entry.displayName),
                    subtitle: Text(
                      '${entry.pattern} · 输入 ${entry.inputPerMillion}/M · '
                      '缓存 ${entry.cachedInputPerMillion > 0 ? entry.cachedInputPerMillion : entry.inputPerMillion}/M · '
                      '输出 ${entry.outputPerMillion}/M ${entry.unit}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: s.text('编辑', 'Edit'),
                          onPressed: () => _edit(entry),
                          icon: const Icon(Icons.edit_outlined, size: 20),
                        ),
                        IconButton(
                          tooltip: s.text('删除', 'Delete'),
                          onPressed: () => _store.remove(entry.id),
                          icon: const Icon(Icons.delete_outline_rounded, size: 20),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                key: const Key('pricing-add'),
                onPressed: () => _edit(),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(s.text('添加价格条目', 'Add price entry')),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PriceEntrySheet extends StatefulWidget {
  const _PriceEntrySheet({this.existing});
  final ModelPriceEntry? existing;

  @override
  State<_PriceEntrySheet> createState() => _PriceEntrySheetState();
}

class _PriceEntrySheetState extends State<_PriceEntrySheet> {
  late final TextEditingController _pattern;
  late final TextEditingController _label;
  late final TextEditingController _input;
  late final TextEditingController _cached;
  late final TextEditingController _output;
  late String _unit;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    String number(double value) =>
        value == 0 ? '' : (value == value.roundToDouble() ? value.toInt().toString() : value.toString());
    _pattern = TextEditingController(text: existing?.pattern ?? '');
    _label = TextEditingController(text: existing?.label ?? '');
    _input = TextEditingController(text: existing == null ? '' : number(existing.inputPerMillion));
    _cached = TextEditingController(text: existing == null ? '' : number(existing.cachedInputPerMillion));
    _output = TextEditingController(text: existing == null ? '' : number(existing.outputPerMillion));
    _unit = existing?.unit ?? '¥';
  }

  @override
  void dispose() {
    _pattern.dispose();
    _label.dispose();
    _input.dispose();
    _cached.dispose();
    _output.dispose();
    super.dispose();
  }

  void _save() {
    final pattern = _pattern.text.trim();
    if (pattern.isEmpty) {
      setState(() => _error = '请填写模型 ID 或通配符');
      return;
    }
    double? parse(TextEditingController controller, {bool allowEmpty = false}) {
      final text = controller.text.trim();
      if (text.isEmpty) return allowEmpty ? 0 : null;
      final value = double.tryParse(text);
      if (value == null || !value.isFinite || value < 0) return null;
      return value;
    }

    final input = parse(_input);
    final output = parse(_output);
    final cached = parse(_cached, allowEmpty: true);
    if (input == null || output == null || cached == null) {
      setState(() => _error = '价格需为非负数字（可留空缓存命中价）');
      return;
    }
    final existing = widget.existing;
    Navigator.of(context).pop(
      ModelPriceEntry(
        id: existing?.id ??
            'price-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
        pattern: pattern,
        label: _label.text.trim(),
        inputPerMillion: input,
        cachedInputPerMillion: cached,
        outputPerMillion: output,
        unit: _unit,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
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
              widget.existing == null
                  ? s.text('添加价格条目', 'Add price entry')
                  : s.text('编辑价格条目', 'Edit price entry'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            TextField(
              key: const Key('pricing-pattern'),
              controller: _pattern,
              decoration: const InputDecoration(
                labelText: '模型 ID / 通配（如 deepseek-*）',
              ),
              autocorrect: false,
              enableSuggestions: false,
            ),
            TextField(
              controller: _label,
              decoration: const InputDecoration(labelText: '显示名称（可选）'),
            ),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('pricing-input'),
                    controller: _input,
                    decoration: const InputDecoration(labelText: '输入 / 百万'),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: _cached,
                    decoration: const InputDecoration(labelText: '缓存命中 / 百万'),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  ),
                ),
              ],
            ),
            TextField(
              key: const Key('pricing-output'),
              controller: _output,
              decoration: const InputDecoration(labelText: '输出 / 百万'),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
            ),
            Row(
              children: [
                Text(s.text('计价单位', 'Unit')),
                const SizedBox(width: 12),
                for (final unit in const ['¥', '\$', '积分'])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(unit),
                      selected: _unit == unit,
                      onSelected: (_) => setState(() => _unit = unit),
                    ),
                  ),
              ],
            ),
            if (_error != null)
              Text(
                _error!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(s.text('取消', 'Cancel')),
                ),
                FilledButton(
                  key: const Key('pricing-save'),
                  onPressed: _save,
                  child: Text(s.text('保存', 'Save')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
