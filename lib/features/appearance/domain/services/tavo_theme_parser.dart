// Tavo 主题（.thm 压缩包 / tavo_theme_v1 JSON / 通用 CSS 变量主题）解析为 Nyx 原生配色。
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../domain/models/appearance_defaults.dart';
import '../models/imported_theme.dart';

final class ThemeImportException implements Exception {
  const ThemeImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract final class TavoThemeParser {
  static const maxBytes = 8 * 1024 * 1024;
  static const maxCssChars = 600 * 1024;

  static ImportedTheme parse(Uint8List bytes, {String? fileName}) {
    if (bytes.isEmpty) {
      throw const ThemeImportException('文件为空');
    }
    if (bytes.length > maxBytes) {
      throw const ThemeImportException('主题文件超过 8 MB 上限');
    }
    final json = _extractJson(bytes);
    final rawCss =
        '${json['custom_css'] ?? json['css'] ?? json['style'] ?? ''}';
    final css = rawCss.length > maxCssChars
        ? rawCss.substring(0, maxCssChars)
        : rawCss;
    final name = _nameOf(json, fileName);
    final vars = _parseVariables(css);
    final blocks = _parseBlocks(css);

    int? pick(List<String> keys) {
      for (final key in keys) {
        final raw = vars[key];
        if (raw == null) continue;
        final color = _parseColor(raw, vars);
        if (color != null) return color;
      }
      return null;
    }

    int? blockColor(List<String> selectors, List<String> props) {
      for (final selector in selectors) {
        final block = blocks[selector];
        if (block == null) continue;
        for (final prop in props) {
          final raw = block[prop];
          if (raw == null) continue;
          final color = _parseColor(raw, vars);
          if (color != null) return color;
        }
      }
      return null;
    }

    var bg = pick([
      'bg',
      'background',
      'color-bg',
      'bg-color',
      'app-bg',
      'page-bg',
      'tavo-bg',
      'tavo-app-bg',
      'canvas-bg',
      'base',
      'surface-0',
    ]);
    bg ??= blockColor(
      ['.tavo-app', 'body', ':root', 'html'],
      ['background-color', 'background'],
    );

    // 判断明暗：优先 color-scheme 声明，其次背景亮度。
    final schemeMatch = RegExp(
      r'color-scheme\s*:\s*([^;{}]+)',
      caseSensitive: false,
    ).firstMatch(css)?.group(1)?.toLowerCase() ?? '';
    final schemeText = '$schemeMatch ${json['color_scheme'] ?? ''}'
        .toLowerCase();
    final hasScheme = schemeText.contains('dark') || schemeText.contains('light');
    var light = schemeText.contains('light') && !schemeText.contains('dark');
    if (bg == null) {
      light = hasScheme ? schemeText.contains('light') && !schemeText.contains('dark') : false;
      bg = light ? 0xFFF5F3EF : 0xFF14171C;
    } else if (!hasScheme) {
      light = _luminance(bg) > 0.48;
    }
    final fallbackText = light ? 0xFF1A1C1F : 0xFFEDF1F6;
    var text =
        pick([
          'text',
          'fg',
          'foreground',
          'color-text',
          'text-color',
          'tavo-text',
          'tavo-lens-text',
          'on-bg',
          'body-text',
        ]) ??
        blockColor(['body', '.tavo-app', ':root'], ['color']) ??
        fallbackText;
    var surface =
        pick([
          'surface',
          'panel',
          'card',
          'bg-elevated',
          'elevated',
          'surface-1',
          'panel-bg',
          'card-bg',
          'tavo-panel',
          'tavo-panel-bg',
          'tavo-surface',
        ]) ??
        _mix(bg, light ? 0xFFFFFFFF : 0xFFFFFFFF, light ? 0.55 : 0.05);
    var surfaceAlt =
        pick([
          'surface-2',
          'surface-alt',
          'surface-3',
          'panel-2',
          'card-2',
          'bg-alt',
          'bg-2',
          'tavo-bubble-bg',
          'tavo-bubble-background',
          'msg-bubble-bg',
        ]) ??
        _mix(surface, text, light ? 0.05 : 0.07);
    var muted =
        pick([
          'muted',
          'text-muted',
          'muted-text',
          'subtle',
          'secondary-text',
          'text-secondary',
          'color-muted',
          'text-dim',
          'tavo-muted',
          'tavo-lens-muted',
        ]) ??
        _mix(text, bg, 0.45);
    var border =
        pick([
          'border',
          'border-color',
          'line',
          'stroke',
          'divider',
          'outline',
          'tavo-border',
          'tavo-lens-edge',
          'tavo-lens-edge-color',
        ]) ??
        _mix(bg, text, 0.18);
    var accent =
        pick([
          'accent',
          'primary',
          'brand',
          'color-accent',
          'accent-color',
          'primary-color',
          'link',
          'link-color',
          'highlight',
          'tavo-accent',
          'tavo-accent-color',
          'tavo-primary',
          'button-bg',
          'tavo-user-bubble-bg',
          'tavo-user-bubble',
        ]) ??
        (light ? 0xFF2F6F6A : 0xFF6FC7C0);
    var bubbleAi = pick([
      'tavo-bubble-bg',
      'tavo-bubble-background',
      'tavo-bubble',
      'bubble-bg',
      'bubble-ai',
      'ai-bubble-bg',
      'msg-bubble-bg',
    ]);
    bubbleAi ??= surface;
    var bubbleUser = pick([
      'tavo-user-bubble-bg',
      'tavo-user-bubble-background',
      'user-bubble-bg',
      'bubble-user',
      'msg-user-bubble-bg',
    ]);
    bubbleUser ??= accent;

    // 对比度校正，避免深色主题文字与背景糊成一片。
    if (_contrast(text, bg) < 4.5) {
      text = _contrast(0xFFFFFFFF, bg) >= _contrast(0xFF111111, bg)
          ? 0xFFFFFFFF
          : 0xFF111111;
    }
    if (_contrast(muted, bg) < 2.5) {
      muted = _mix(bg, text, 0.55);
    }
    if (_contrast(border, bg) < 1.2) {
      border = _mix(bg, text, 0.18);
    }
    if (_contrast(accent, bg) < 1.5) {
      accent = light ? 0xFF2F6F6A : 0xFF6FC7C0;
    }
    if (_contrast(bubbleAi, bg) < 1.05) {
      bubbleAi = _mix(bg, light ? 0xFF000000 : 0xFFFFFFFF, 0.06);
    }
    final accentText = _contrast(0xFFFFFFFF, accent) >=
            _contrast(0xFF111111, accent)
        ? 0xFFFFFFFF
        : 0xFF111111;
    final bubbleUserText = _contrast(0xFFFFFFFF, bubbleUser) >=
            _contrast(0xFF111111, bubbleUser)
        ? 0xFFFFFFFF
        : 0xFF111111;
    final quoteColor = _contrast(accent, bg) >= 2.4
        ? accent
        : _mix(accent, text, 0.35);

    double? bubbleRadius;
    for (final key in const [
      'bubble-radius',
      'bubble-radius-px',
      'msg-radius',
      'msg-bubble-radius',
      'radius-bubble',
      'tavo-bubble-radius',
      'tavo-radius',
    ]) {
      final raw = vars[key];
      if (raw == null) continue;
      final match = RegExp(r'([0-9]{1,2}(?:\.[0-9]+)?)\s*px').firstMatch(raw);
      if (match != null) {
        bubbleRadius = double.tryParse(match.group(1)!)?.clamp(4.0, 26.0);
        if (bubbleRadius != null) break;
      }
    }
    if (bubbleRadius == null) {
      final block = blocks['.tavo-bubble'] ?? blocks['.msg-bubble'];
      final raw = block?['border-radius'];
      final match = raw == null
          ? null
          : RegExp(r'([0-9]{1,2}(?:\.[0-9]+)?)\s*px').firstMatch(raw);
      if (match != null) {
        bubbleRadius = double.tryParse(match.group(1)!)?.clamp(4.0, 26.0);
      }
    }

    final modeText =
        '${json['display_mode'] ?? ''} ${json['bubble_display_type'] ?? ''}'
            .toLowerCase();
    final layout = modeText.contains('novel')
        ? AppearanceLayout.novel
        : modeText.contains('galgame') || modeText.contains('visual')
        ? AppearanceLayout.galgame
        : null;

    return ImportedTheme(
      id: 'theme-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
      name: name,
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
      emColor: muted,
      bubbleRadius: bubbleRadius,
      layout: layout,
      source: '${json['spec'] ?? 'theme'}',
    );
  }

  static String _nameOf(Map<String, Object?> json, String? fileName) {
    final raw = json['name'];
    if (raw is String && raw.trim().isNotEmpty) {
      return raw.trim().length > 60 ? raw.trim().substring(0, 60) : raw.trim();
    }
    if (fileName != null && fileName.trim().isNotEmpty) {
      final base = fileName.split('/').last;
      final dot = base.lastIndexOf('.');
      final stem = dot > 0 ? base.substring(0, dot) : base;
      if (stem.trim().isNotEmpty) return stem.trim();
    }
    return '导入主题';
  }

  static Map<String, Object?> _extractJson(Uint8List bytes) {
    var start = 0;
    // 跳过 UTF-8 BOM 与空白，判断是否为裸 JSON。
    while (start < bytes.length && start < 16) {
      final b = bytes[start];
      if (b == 0xef || b == 0xbb || b == 0xbf || b == 0x20 || b == 0x09 ||
          b == 0x0a || b == 0x0d) {
        start++;
        continue;
      }
      break;
    }
    if (start < bytes.length && bytes[start] == 0x7b) {
      try {
        final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
        if (decoded is Map) return Map<String, Object?>.from(decoded);
      } catch (_) {
        throw const ThemeImportException('主题 JSON 无法解析');
      }
    }
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: false);
    } catch (_) {
      throw const ThemeImportException('不是有效的主题包（支持 .thm / .zip / theme.json）');
    }
    ArchiveFile? preferred;
    ArchiveFile? fallback;
    for (final file in archive.files) {
      if (!file.isFile || !file.content is List<int>) continue;
      final lower = file.name.toLowerCase();
      if (!lower.endsWith('.json')) continue;
      final content = file.content as List<int>;
      if (content.length > 2 * 1024 * 1024) continue;
      final base = lower.split('/').last;
      if (base == 'theme.json') {
        preferred = file;
        break;
      }
      if (fallback == null && (lower.contains('theme') || lower.contains('manifest'))) {
        fallback = file;
      }
    }
    final entry = preferred ?? fallback;
    if (entry == null) {
      throw const ThemeImportException('主题包内没有 theme.json');
    }
    try {
      final decoded = jsonDecode(
        utf8.decode(entry.content as List<int>, allowMalformed: true),
      );
      if (decoded is Map) return Map<String, Object?>.from(decoded);
    } catch (_) {
      // 落到统一错误。
    }
    throw const ThemeImportException('主题包内的 theme.json 不是合法 JSON');
  }

  static Map<String, String> _parseVariables(String css) {
    final vars = <String, String>{};
    final regex = RegExp(r'--([A-Za-z0-9_-]+)\s*:\s*([^;{}]+)');
    for (final match in regex.allMatches(css)) {
      final name = match.group(1)!;
      final value = match.group(2)!.trim();
      if (value.isEmpty || value.length > 120) continue;
      if (value.contains('gradient')) continue;
      vars.putIfAbsent(name, () => value);
    }
    return vars;
  }

  static Map<String, Map<String, String>> _parseBlocks(String css) {
    final blocks = <String, Map<String, String>>{};
    final stripped = css.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), ' ');
    final regex = RegExp(r'([^{}]+)\{([^{}]*)\}');
    for (final match in regex.allMatches(stripped)) {
      final selector = match.group(1)!.trim();
      if (selector.isEmpty || selector.length > 200) continue;
      if (selector.startsWith('@')) continue;
      final body = match.group(2)!;
      final props = blocks.putIfAbsent(selector, () => <String, String>{});
      for (final decl in body.split(';')) {
        final colon = decl.indexOf(':');
        if (colon <= 0) continue;
        final key = decl.substring(0, colon).trim().toLowerCase();
        final value = decl.substring(colon + 1).trim();
        if (key.isEmpty || value.isEmpty) continue;
        props.putIfAbsent(key, () => value);
      }
    }
    return blocks;
  }

  static String _resolveVars(String value, Map<String, String> vars) {
    var text = value.trim();
    for (var round = 0; round < 6; round++) {
      final index = text.indexOf('var(');
      if (index < 0) break;
      var depth = 0;
      var end = -1;
      for (var i = index + 3; i < text.length; i++) {
        final ch = text[i];
        if (ch == '(') depth++;
        if (ch == ')') {
          depth--;
          if (depth == 0) {
            end = i;
            break;
          }
        }
      }
      if (end < 0) break;
      final inner = text.substring(index + 4, end);
      String name = inner;
      String fallback = '';
      var paren = 0;
      for (var i = 0; i < inner.length; i++) {
        final ch = inner[i];
        if (ch == '(') paren++;
        if (ch == ')') paren--;
        if (ch == ',' && paren == 0) {
          name = inner.substring(0, i);
          fallback = inner.substring(i + 1);
          break;
        }
      }
      name = name.trim();
      if (name.startsWith('--')) name = name.substring(2);
      final replacement = vars[name] ?? fallback.trim();
      text = text.substring(0, index) + replacement + text.substring(end + 1);
    }
    return text;
  }

  static int? _parseColor(String raw, Map<String, String> vars) {
    var v = _resolveVars(raw, vars).trim().toLowerCase();
    v = v.replaceAll('!important', '').trim();
    if (v.isEmpty ||
        v == 'transparent' ||
        v == 'none' ||
        v == 'inherit' ||
        v == 'initial' ||
        v == 'unset' ||
        v == 'currentcolor') {
      return null;
    }
    if (v.startsWith('#')) {
      var hex = v.substring(1);
      if (hex.length == 3 || hex.length == 4) {
        hex = hex.split('').map((c) => '$c$c').join();
      }
      if (hex.length == 8) hex = hex.substring(0, 6);
      if (hex.length != 6) return null;
      final parsed = int.tryParse(hex, radix: 16);
      return parsed == null ? null : 0xFF000000 | parsed;
    }
    if (v.startsWith('rgb')) {
      final numbers = RegExp(r'[0-9]+(?:\.[0-9]+)?%?')
          .allMatches(v)
          .take(4)
          .map((m) {
            final token = m.group(0)!;
            if (token.endsWith('%')) {
              return (double.parse(token.substring(0, token.length - 1)) * 2.55)
                  .round()
                  .clamp(0, 255);
            }
            return double.parse(token).round().clamp(0, 255);
          })
          .toList();
      if (numbers.length >= 3) {
        return 0xFF000000 |
            (numbers[0] << 16) |
            (numbers[1] << 8) |
            numbers[2];
      }
      return null;
    }
    const named = <String, int>{
      'white': 0xFFFFFFFF,
      'black': 0xFF000000,
      'gray': 0xFF808080,
      'grey': 0xFF808080,
      'silver': 0xFFC0C0C0,
      'red': 0xFFE53935,
      'green': 0xFF43A047,
      'blue': 0xFF1E88E5,
      'yellow': 0xFFFDD835,
      'orange': 0xFFFB8C00,
      'purple': 0xFF8E24AA,
      'pink': 0xFFF06292,
      'cyan': 0xFF00BCD4,
      'teal': 0xFF00897B,
      'navy': 0xFF1A237E,
      'maroon': 0xFF800000,
      'olive': 0xFF808000,
      'gold': 0xFFFFD700,
      'indigo': 0xFF3949AB,
      'violet': 0xFF8E44AD,
      'brown': 0xFF795548,
      'beige': 0xFFF5F5DC,
      'ivory': 0xFFFFFFF0,
      'lavender': 0xFFE6E6FA,
      'crimson': 0xFFDC143C,
      'coral': 0xFFFF7F50,
      'salmon': 0xFFFA8072,
      'turquoise': 0xFF40E0D0,
      'slategray': 0xFF708090,
      'darkgray': 0xFFA9A9A9,
      'lightgray': 0xFFD3D3D3,
      'whitesmoke': 0xFFF5F5F5,
    };
    return named[v];
  }

  static int _mix(int a, int b, double t) {
    final ratio = t.clamp(0.0, 1.0);
    int channel(int shift) {
      final ca = (a >> shift) & 0xff;
      final cb = (b >> shift) & 0xff;
      return (ca + (cb - ca) * ratio).round().clamp(0, 255);
    }

    return 0xFF000000 |
        (channel(16) << 16) |
        (channel(8) << 8) |
        channel(0);
  }

  static double _luminance(int argb) {
    final r = ((argb >> 16) & 0xff) / 255;
    final g = ((argb >> 8) & 0xff) / 255;
    final b = (argb & 0xff) / 255;
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  }

  static double _contrast(int a, int b) {
    final la = _luminance(a);
    final lb = _luminance(b);
    final hi = math.max(la, lb);
    final lo = math.min(la, lb);
    return (hi + 0.05) / (lo + 0.05);
  }
}
