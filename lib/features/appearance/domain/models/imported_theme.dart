// 导入主题（Tavo .thm / theme.json / 通用 CSS 变量主题）解析后的原生配色模型。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';

final class ImportedTheme {
  const ImportedTheme({
    required this.id,
    required this.name,
    required this.light,
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.text,
    required this.muted,
    required this.border,
    required this.accent,
    required this.accentText,
    required this.bubbleAi,
    required this.bubbleUser,
    required this.bubbleUserText,
    required this.quoteColor,
    required this.emColor,
    this.bubbleRadius,
    this.layout,
    this.source = 'import',
  });

  final String id;
  final String name;
  final bool light;
  final int bg;
  final int surface;
  final int surfaceAlt;
  final int text;
  final int muted;
  final int border;
  final int accent;
  final int accentText;
  final int bubbleAi;
  final int bubbleUser;
  final int bubbleUserText;
  final int quoteColor;
  final int emColor;
  final double? bubbleRadius;
  final AppearanceLayout? layout;
  final String source;

  String get brightnessName => light ? 'light' : 'dark';

  /// 转成应用原生主题。复用内建 presetId 只为兼容外观存档的枚举持久化，
  /// 实际颜色全部来自导入主题；控制器会按激活 ID 在启动时恢复。
  NyxTheme toNyxTheme() => NyxTheme(
    presetId: light ? NyxThemePresetId.paperInk : NyxThemePresetId.darkStar,
    name: name,
    brightness: light ? Brightness.light : Brightness.dark,
    bg: Color(bg),
    surface: Color(surface),
    surfaceAlt: Color(surfaceAlt),
    text: Color(text),
    muted: Color(muted),
    border: Color(border),
    accent: Color(accent),
    accentText: Color(accentText),
    bubbleAi: Color(bubbleAi),
    bubbleUser: Color(bubbleUser),
    bubbleUserText: Color(bubbleUserText),
    quoteColor: Color(quoteColor),
    emColor: Color(emColor),
  );

  ImportedTheme copyWith({String? name}) => ImportedTheme(
    id: id,
    name: name ?? this.name,
    light: light,
    bg: bg,
    surface: surface,
    surfaceAlt: surfaceAlt,
    text: text,
    muted: muted,
    border: border,
    accent: accent,
    accentText: accentText,
    bubbleAi: bubbleAi,
    bubbleUser: bubbleUser,
    bubbleUserText: bubbleUserText,
    quoteColor: quoteColor,
    emColor: emColor,
    bubbleRadius: bubbleRadius,
    layout: layout,
    source: source,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'light': light,
    'bg': bg,
    'surface': surface,
    'surfaceAlt': surfaceAlt,
    'text': text,
    'muted': muted,
    'border': border,
    'accent': accent,
    'accentText': accentText,
    'bubbleAi': bubbleAi,
    'bubbleUser': bubbleUser,
    'bubbleUserText': bubbleUserText,
    'quoteColor': quoteColor,
    'emColor': emColor,
    'bubbleRadius': bubbleRadius,
    'layout': layout?.name,
    'source': source,
  };

  factory ImportedTheme.fromJson(Map<String, Object?> json) {
    int color(Object? value, int fallback) {
      if (value is int && value >= 0 && value <= 0xFFFFFFFF) return value;
      return fallback;
    }

    final light = json['light'] is bool ? json['light']! as bool : false;
    final bg = color(json['bg'], light ? 0xFFF5F3EF : 0xFF14171C);
    final text = color(json['text'], light ? 0xFF1A1C1F : 0xFFEDF1F6);
    final accent = color(json['accent'], light ? 0xFF2F6F6A : 0xFF6FC7C0);
    return ImportedTheme(
      id: json['id'] is String && (json['id']! as String).isNotEmpty
          ? json['id']! as String
          : 'theme-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
      name: json['name'] is String && (json['name']! as String).trim().isNotEmpty
          ? json['name']! as String
          : '导入主题',
      light: light,
      bg: bg,
      surface: color(json['surface'], bg),
      surfaceAlt: color(json['surfaceAlt'], bg),
      text: text,
      muted: color(json['muted'], text),
      border: color(json['border'], text),
      accent: accent,
      accentText: color(json['accentText'], 0xFFFFFFFF),
      bubbleAi: color(json['bubbleAi'], bg),
      bubbleUser: color(json['bubbleUser'], accent),
      bubbleUserText: color(json['bubbleUserText'], 0xFFFFFFFF),
      quoteColor: color(json['quoteColor'], accent),
      emColor: color(json['emColor'], text),
      bubbleRadius: json['bubbleRadius'] is num
          ? (json['bubbleRadius']! as num).toDouble().clamp(4.0, 26.0)
          : null,
      layout: () {
        switch (json['layout']) {
          case 'novel':
            return AppearanceLayout.novel;
          case 'galgame':
            return AppearanceLayout.galgame;
          case 'bubble':
            return AppearanceLayout.bubble;
        }
        return null;
      }(),
      source: json['source'] is String ? json['source']! as String : 'import',
    );
  }
}
