// 组装外观设置首页，提供实时主题预览、双色主题网格和紧凑外观定制卡片。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';

import '../../domain/models/imported_theme.dart';
import '../widgets/appearance_controls.dart';
import '../widgets/appearance_page_body.dart';
import '../widgets/appearance_preset_section.dart';
import '../widgets/appearance_preview.dart';

class AppearanceHubPage extends StatelessWidget {
  const AppearanceHubPage({
    super.key,
    required this.onSelectTheme,
    required this.onOpenCanvas,
    required this.onOpenBubbleLayout,
    required this.onOpenTypography,
    required this.onOpenCustomStyle,
    this.themeMode,
    this.onThemeModeChanged,
    this.onOpenLocalAssets,
    this.onOpenTokenExchange,
    this.importedThemes = const [],
    this.onImportTheme,
    this.onSelectImportedTheme,
    this.onDeleteImportedTheme,
  });

  final ValueChanged<NyxTheme> onSelectTheme;
  final VoidCallback onOpenCanvas;
  final VoidCallback onOpenBubbleLayout;
  final VoidCallback onOpenTypography;
  final VoidCallback onOpenCustomStyle;
  final ThemeMode? themeMode;
  final ValueChanged<ThemeMode>? onThemeModeChanged;
  final VoidCallback? onOpenLocalAssets;
  final VoidCallback? onOpenTokenExchange;
  final List<ImportedTheme> importedThemes;
  final VoidCallback? onImportTheme;
  final ValueChanged<ImportedTheme>? onSelectImportedTheme;
  final ValueChanged<ImportedTheme>? onDeleteImportedTheme;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final modules = [
      (
        Icons.wallpaper_rounded,
        s.text('画布与背景', 'Canvas & Background'),
        s.text('背景图、暗化与模糊', 'Wallpaper, dim & blur'),
        onOpenCanvas,
      ),
      if (onOpenLocalAssets case final open?)
        (
          Icons.photo_library_outlined,
          s.text('本地背景图库', 'Local Backgrounds'),
          s.text('导入与管理背景图片', 'Import & manage images'),
          open,
        ),
      (
        Icons.forum_outlined,
        s.text('气泡与排版', 'Bubbles & Layout'),
        s.text('阅读模式、气泡与输入区', 'Reading mode, bubbles & composer'),
        onOpenBubbleLayout,
      ),
      (
        Icons.text_fields_rounded,
        s.text('字体与行高', 'Typography'),
        s.text('正文字体、字号与行高', 'Font, size & line height'),
        onOpenTypography,
      ),
      (
        Icons.brush_outlined,
        s.text('自定义气泡样式', 'Custom Bubble Style'),
        s.text('实时预览与默认样式', 'Live preview & defaults'),
        onOpenCustomStyle,
      ),
      if (onOpenTokenExchange != null)
        (
          Icons.import_export_rounded,
          s.text('外观备份', 'Theme Backup'),
          s.text('导入与导出外观配置', 'Import & export theme settings'),
          onOpenTokenExchange!,
        ),
    ];
    return NyxPageScaffold(
      title: s.settingsAppearance,
      body: AppearancePageBody(
        children: [
          const AppearancePreview(),
          if (themeMode != null && onThemeModeChanged != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                AppearanceSectionHeading(s.settingsThemeMode),
                NyxSegmentedControl<ThemeMode>(
                  segments: [
                    NyxSegment(
                      value: ThemeMode.system,
                      label: s.settingsThemeSystem,
                      icon: Icons.brightness_auto_outlined,
                    ),
                    NyxSegment(
                      value: ThemeMode.light,
                      label: s.settingsThemeLight,
                      icon: Icons.light_mode_outlined,
                    ),
                    NyxSegment(
                      value: ThemeMode.dark,
                      label: s.settingsThemeDark,
                      icon: Icons.dark_mode_outlined,
                    ),
                  ],
                  selected: themeMode!,
                  onChanged: (mode) {
                    if (mode != themeMode) onThemeModeChanged!(mode);
                  },
                ),
              ],
            ),
          AppearancePresetSection(onSelect: onSelectTheme),
          if (importedThemes.isNotEmpty || onImportTheme != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                AppearanceSectionHeading(
                  s.text('导入的主题（Tavo .thm / theme.json）', 'Imported themes'),
                ),
                if (importedThemes.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final theme in importedThemes)
                        _ImportedThemeChip(
                          theme: theme,
                          selected: nyx.name == theme.name,
                          onSelect: onSelectImportedTheme == null
                              ? null
                              : () => onSelectImportedTheme!(theme),
                          onDelete: onDeleteImportedTheme == null
                              ? null
                              : () => onDeleteImportedTheme!(theme),
                        ),
                    ],
                  ),
                if (onImportTheme != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      key: const Key('appearance-import-theme'),
                      onPressed: onImportTheme,
                      icon: const Icon(Icons.file_download_outlined, size: 18),
                      label: Text(
                        s.text('导入 Tavo 主题文件', 'Import a Tavo theme file'),
                      ),
                    ),
                  ),
              ],
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              AppearanceSectionHeading(s.text('自定义', 'Customize')),
              LayoutBuilder(
                builder: (context, constraints) {
                  const gap = 10.0;
                  final columns = constraints.maxWidth >= 520
                      ? 3
                      : constraints.maxWidth >= 280
                      ? 2
                      : 1;
                  final width =
                      (constraints.maxWidth - gap * (columns - 1)) / columns;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final (icon, title, subtitle, onTap) in modules)
                        SizedBox(
                          width: width,
                          child: Material(
                            color: nyx.surface,
                            borderRadius: BorderRadius.circular(18),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: onTap,
                              child: Container(
                                constraints: const BoxConstraints(minHeight: 102),
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: nyx.border.withValues(alpha: 0.7),
                                    width: 0.75,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: 12,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Container(
                                          width: 34,
                                          height: 34,
                                          decoration: BoxDecoration(
                                            color: nyx.surfaceAlt,
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                          child: Icon(
                                            icon,
                                            size: 18,
                                            color: nyx.text,
                                          ),
                                        ),
                                        Icon(
                                          Icons.arrow_outward_rounded,
                                          size: 14,
                                          color: nyx.muted.withValues(
                                            alpha: 0.7,
                                          ),
                                        ),
                                      ],
                                    ),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      spacing: 2,
                                      children: [
                                        Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 14,
                                              ),
                                        ),
                                        Text(
                                          subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: nyx.muted,
                                                fontSize: 11.5,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}


class _ImportedThemeChip extends StatelessWidget {
  const _ImportedThemeChip({
    required this.theme,
    required this.selected,
    required this.onSelect,
    required this.onDelete,
  });

  final ImportedTheme theme;
  final bool selected;
  final VoidCallback? onSelect;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final current = context.nyx;
    final preview = theme.toNyxTheme();
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 2, 6),
      decoration: BoxDecoration(
        color: preview.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: selected ? current.accent : current.border,
          width: selected ? 1.4 : 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onSelect,
            borderRadius: BorderRadius.circular(8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: preview.bg,
                    shape: BoxShape.circle,
                    border: Border.all(color: preview.accent, width: 2.5),
                  ),
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 130),
                  child: Text(
                    theme.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: preview.text,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.check_circle_rounded, size: 14, color: preview.accent),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: NyxStrings.tr(context, '删除主题', 'Delete theme'),
            visualDensity: VisualDensity.compact,
            onPressed: onDelete,
            icon: Icon(Icons.close_rounded, size: 16, color: preview.muted),
          ),
        ],
      ),
    );
  }
}
