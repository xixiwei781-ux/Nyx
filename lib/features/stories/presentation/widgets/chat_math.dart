// 轻量 LaTeX 公式原生渲染：支持 $...$、$$...$$、\(...\)、\[...\] 的常用子集（分数、根号、上下标、希腊字母与运算符）。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

/// 在纯文本节点中查找数学片段并转为 WidgetSpan；不含数学定界符时返回 null。
List<InlineSpan>? buildChatMathSpans(
  String raw,
  TextStyle baseStyle,
  NyxTheme nyx,
) {
  if (!raw.contains(r'$') && !raw.contains(r'\(') && !raw.contains(r'\[')) {
    return null;
  }
  final spans = <InlineSpan>[];
  var cursor = 0;
  void addText(String text) {
    if (text.isEmpty) return;
    spans.add(TextSpan(text: text));
  }

  while (cursor < raw.length) {
    final start = _nextMathStart(raw, cursor);
    if (start == null) {
      addText(raw.substring(cursor));
      break;
    }
    final delimiter = raw.startsWith(r'\(', start) || raw.startsWith(r'\[', start)
        ? raw.substring(start, start + 2)
        : raw.startsWith(r'$$', start)
        ? r'$$'
        : r'$';
    final display = delimiter == r'$$' ||
        delimiter == r'\[' ||
        (delimiter == r'$' && _isDisplayDollar(raw, start));
    final contentStart = start + delimiter.length;
    final close = _findMathClose(raw, contentStart, delimiter);
    if (close < 0 || close <= contentStart) {
      addText(raw.substring(cursor, contentStart));
      cursor = contentStart;
      continue;
    }
    final content = raw.substring(contentStart, close);
    if (content.trim().isEmpty) {
      addText(raw.substring(cursor, contentStart));
      cursor = contentStart;
      continue;
    }
    addText(raw.substring(cursor, start));
    spans.add(
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: ChatMathView(
          tex: content,
          display: display,
          style: baseStyle,
          nyx: nyx,
        ),
      ),
    );
    cursor = close + delimiter.length;
  }
  return spans.isEmpty ? null : spans;
}

int? _nextMathStart(String raw, int from) {
  var best = -1;
  void consider(int index) {
    if (index >= 0 && (best < 0 || index < best)) best = index;
  }

  if (raw.contains(r'$')) consider(raw.indexOf(r'$', from));
  if (raw.contains(r'\(')) consider(raw.indexOf(r'\(', from));
  if (raw.contains(r'\[')) consider(raw.indexOf(r'\[', from));
  return best < 0 ? null : best;
}

/// 独占一行的 $$...$$ 视为块级公式。
bool _isDisplayDollar(String raw, int index) {
  final lineStart = raw.lastIndexOf('\n', index) + 1;
  final before = raw.substring(lineStart, index).trim();
  return before.isEmpty;
}

int _findMathClose(String raw, int from, String delimiter) {
  if (delimiter == r'$' || delimiter == r'$$') {
    var i = from;
    while (i < raw.length) {
      if (raw[i] == '\\') {
        i += 2;
        continue;
      }
      if (delimiter == r'$$') {
        if (raw.startsWith(r'$$', i)) return i;
      } else if (raw[i] == r'$') {
        return i;
      }
      i++;
    }
    return -1;
  }
  final closer = delimiter == r'\(' ? r'\)' : r'\]';
  var depth = 0;
  for (var i = from; i < raw.length - 1; i++) {
    final pair = raw.substring(i, i + 2);
    if (pair == closer && depth == 0) return i;
    if (pair == r'\(' || pair == r'\[') {
      depth++;
    } else if (pair == r'\)' || pair == r'\]') {
      depth--;
    }
  }
  // 容忍不配对的额外 \left( ...
  final last = raw.indexOf(closer, from);
  return last;
}

sealed class _MathNode {
  const _MathNode();
}

final class _MathSeq extends _MathNode {
  const _MathSeq(this.children);
  final List<_MathNode> children;
}

final class _MathSym extends _MathNode {
  const _MathSym(this.text, {this.italic = false, this.bold = false});
  final String text;
  final bool italic;
  final bool bold;
}

final class _MathSpace extends _MathNode {
  const _MathSpace(this.em);
  final double em;
}

final class _MathFrac extends _MathNode {
  const _MathFrac(this.numerator, this.denominator);
  final List<_MathNode> numerator;
  final List<_MathNode> denominator;
}

final class _MathSqrt extends _MathNode {
  const _MathSqrt(this.child);
  final List<_MathNode> child;
}

final class _MathScript extends _MathNode {
  const _MathScript(this.base, this.sub, this.sup);
  final _MathNode base;
  final List<_MathNode>? sub;
  final List<_MathNode>? sup;
}

const _texSymbols = <String, String>{
  'alpha': 'α', 'beta': 'β', 'gamma': 'γ', 'delta': 'δ', 'epsilon': 'ε',
  'varepsilon': 'ε', 'zeta': 'ζ', 'eta': 'η', 'theta': 'θ', 'vartheta': 'ϑ',
  'iota': 'ι', 'kappa': 'κ', 'lambda': 'λ', 'mu': 'μ', 'nu': 'ν', 'xi': 'ξ',
  'omicron': 'ο', 'pi': 'π', 'varpi': 'ϖ', 'rho': 'ρ', 'varrho': 'ϱ',
  'sigma': 'σ', 'varsigma': 'ς', 'tau': 'τ', 'upsilon': 'υ', 'phi': 'φ',
  'varphi': 'ϕ', 'chi': 'χ', 'psi': 'ψ', 'omega': 'ω',
  'Gamma': 'Γ', 'Delta': 'Δ', 'Theta': 'Θ', 'Lambda': 'Λ', 'Xi': 'Ξ',
  'Pi': 'Π', 'Sigma': 'Σ', 'Upsilon': 'Υ', 'Phi': 'Φ', 'Psi': 'Ψ',
  'Omega': 'Ω',
  'times': '×', 'cdot': '·', 'div': '÷', 'pm': '±', 'mp': '∓', 'ast': '∗',
  'star': '⋆', 'circ': '∘', 'bullet': '•', 'oplus': '⊕', 'otimes': '⊗',
  'le': '≤', 'leq': '≤', 'ge': '≥', 'geq': '≥', 'ne': '≠', 'neq': '≠',
  'approx': '≈', 'equiv': '≡', 'sim': '∼', 'simeq': '≃', 'propto': '∝',
  'll': '≪', 'gg': '≫', 'infty': '∞', 'partial': '∂', 'nabla': '∇',
  'forall': '∀', 'exists': '∃', 'nexists': '∄', 'in': '∈', 'notin': '∉',
  'ni': '∋', 'subset': '⊂', 'supset': '⊃', 'subseteq': '⊆',
  'supseteq': '⊇', 'cup': '∪', 'cap': '∩', 'emptyset': '∅',
  'varnothing': '∅', 'land': '∧', 'wedge': '∧', 'lor': '∨', 'vee': '∨',
  'lnot': '¬', 'neg': '¬', 'to': '→', 'rightarrow': '→', 'leftarrow': '←',
  'leftrightarrow': '↔', 'Rightarrow': '⇒', 'Leftarrow': '⇐',
  'Leftrightarrow': '⇔', 'mapsto': '↦', 'uparrow': '↑', 'downarrow': '↓',
  'sum': '∑', 'prod': '∏', 'int': '∫', 'iint': '∬', 'iiint': '∭',
  'oint': '∮', 'lim': 'lim', 'sin': 'sin', 'cos': 'cos', 'tan': 'tan',
  'cot': 'cot', 'sec': 'sec', 'csc': 'csc', 'arcsin': 'arcsin',
  'arccos': 'arccos', 'arctan': 'arctan', 'sinh': 'sinh', 'cosh': 'cosh',
  'tanh': 'tanh', 'log': 'log', 'ln': 'ln', 'exp': 'exp', 'max': 'max',
  'min': 'min', 'sup': 'sup', 'inf': 'inf', 'det': 'det', 'dim': 'dim',
  'gcd': 'gcd', 'deg': 'deg', 'arg': 'arg', 'ker': 'ker', 'Pr': 'Pr',
  'ldots': '…', 'cdots': '⋯', 'dots': '…', 'vdots': '⋮', 'ddots': '⋱',
  'angle': '∠', 'perp': '⊥', 'parallel': '∥', 'triangle': '△',
  'degree': '°', 'prime': '′', 'hbar': 'ℏ', 'ell': 'ℓ', 'Re': 'ℜ',
  'Im': 'ℑ', 'aleph': 'ℵ', 'langle': '⟨', 'rangle': '⟩', 'lceil': '⌈',
  'rceil': '⌉', 'lfloor': '⌊', 'rfloor': '⌋', 'mid': '|', 'vert': '|',
  'Vert': '‖', 'backslash': '\\', 'therefore': '∴', 'because': '∵',
};

class _MathParser {
  _MathParser(this.source);

  final String source;
  int index = 0;

  List<_MathNode> parse() {
    final nodes = _sequence(null);
    return nodes;
  }

  List<_MathNode> _sequence(String? stop) {
    final nodes = <_MathNode>[];
    while (index < source.length) {
      final ch = source[index];
      if (stop != null && ch == stop) {
        index++;
        return nodes;
      }
      if (ch == '}' || ch == ']' && stop == ']') {
        // 多余的右括号直接跳过，保持渲染不崩。
        index++;
        continue;
      }
      if (ch.trim().isEmpty) {
        index++;
        continue;
      }
      var atom = _atom();
      if (atom == null) continue;
      List<_MathNode>? sub;
      List<_MathNode>? sup;
      while (index < source.length &&
          (source[index] == '_' || source[index] == '^')) {
        final isSup = source[index] == '^';
        index++;
        final script = _scriptArg();
        if (isSup) {
          sup = script;
        } else {
          sub = script;
        }
      }
      if (sub != null || sup != null) {
        atom = _MathScript(atom, sub, sup);
      }
      nodes.add(atom);
    }
    return nodes;
  }

  List<_MathNode> _scriptArg() {
    _skipSpaces();
    if (index >= source.length) return const [];
    if (source[index] == '{') {
      index++;
      return _sequence('}');
    }
    final atom = _atom();
    return atom == null ? const [] : [atom];
  }

  _MathNode? _atom() {
    _skipSpaces();
    if (index >= source.length) return null;
    final ch = source[index];
    if (ch == '{') {
      index++;
      return _MathSeq(_sequence('}'));
    }
    if (ch == '\\') {
      index++;
      return _command();
    }
    index++;
    if (RegExp(r'[A-Za-z]').hasMatch(ch)) {
      return _MathSym(ch, italic: true);
    }
    if (RegExp(r'[0-9.]').hasMatch(ch)) {
      final buffer = StringBuffer(ch);
      while (index < source.length &&
          RegExp(r'[0-9.]').hasMatch(source[index])) {
        buffer.write(source[index]);
        index++;
      }
      return _MathSym(buffer.toString());
    }
    if (ch == '-') return const _MathSym('−');
    if (ch == '*') return const _MathSym('∗');
    if (ch == "'") return const _MathSym('′');
    if (ch == '~') return const _MathSpace(0.3);
    if (ch == '&') return const _MathSpace(0.2);
    return _MathSym(ch);
  }

  void _skipSpaces() {
    while (index < source.length && source[index].trim().isEmpty) {
      index++;
    }
  }

  _MathNode _command() {
    if (index >= source.length) return const _MathSym('');
    final ch = source[index];
    if (!RegExp(r'[A-Za-z]').hasMatch(ch)) {
      index++;
      switch (ch) {
        case ',':
        case ':':
        case ';':
          return const _MathSpace(0.22);
        case ' ':
        case '\\':
          return const _MathSpace(0.3);
        case '!':
          return const _MathSym('');
        case '{':
          return const _MathSym('{');
        case '}':
          return const _MathSym('}');
        default:
          return _MathSym(ch);
      }
    }
    final start = index;
    while (index < source.length && RegExp(r'[A-Za-z]').hasMatch(source[index])) {
      index++;
    }
    final name = source.substring(start, index);
    switch (name) {
      case 'frac':
      case 'dfrac':
      case 'tfrac':
        final numerator = _groupOrAtom();
        final denominator = _groupOrAtom();
        return _MathFrac(numerator, denominator);
      case 'sqrt':
        _skipSpaces();
        var degree = '';
        if (index < source.length && source[index] == '[') {
          final end = source.indexOf(']', index);
          if (end > index) {
            degree = source.substring(index + 1, end);
            index = end + 1;
          }
        }
        final child = _groupOrAtom();
        final root = _MathSqrt(child);
        return degree.isEmpty
            ? root
            : _MathScript(root, const [], [_MathSym(degree)]);
      case 'text':
      case 'textrm':
      case 'mathrm':
      case 'operatorname':
      case 'mathbf':
      case 'textbf':
      case 'boldsymbol':
      case 'mathit':
      case 'mathbb':
      case 'mathcal':
      case 'mathsf':
        final raw = _rawGroup();
        final bold = name == 'mathbf' || name == 'textbf' || name == 'boldsymbol';
        final italic = name == 'mathit';
        final text = name == 'mathbb'
            ? raw
            : raw;
        return _MathSym(text, bold: bold, italic: italic);
      case 'left':
      case 'right':
      case 'big':
      case 'Big':
      case 'bigg':
      case 'Bigg':
      case 'displaystyle':
      case 'textstyle':
      case 'limits':
      case 'nolimits':
        _skipSpaces();
        if (index < source.length && source[index] == '\\') {
          return _atom() ?? const _MathSym('');
        }
        if (index < source.length) {
          final next = source[index];
          index++;
          if (next == '.') return const _MathSym('');
          return _MathSym(next);
        }
        return const _MathSym('');
      default:
        final symbol = _texSymbols[name];
        if (symbol != null) {
          return _MathSym(symbol);
        }
        return _MathSym(name);
    }
  }

  List<_MathNode> _groupOrAtom() {
    _skipSpaces();
    if (index < source.length && source[index] == '{') {
      index++;
      return _sequence('}');
    }
    final atom = _atom();
    return atom == null ? const [] : [atom];
  }

  String _rawGroup() {
    _skipSpaces();
    if (index >= source.length || source[index] != '{') {
      final atom = _atom();
      return atom is _MathSym ? atom.text : '';
    }
    index++;
    var depth = 1;
    final start = index;
    while (index < source.length && depth > 0) {
      final ch = source[index];
      if (ch == '{') depth++;
      if (ch == '}') depth--;
      if (depth == 0) break;
      index++;
    }
    final text = source.substring(start, index);
    if (index < source.length && source[index] == '}') index++;
    return text;
  }
}

class ChatMathView extends StatelessWidget {
  const ChatMathView({
    super.key,
    required this.tex,
    required this.style,
    required this.nyx,
    this.display = false,
  });

  final String tex;
  final TextStyle style;
  final NyxTheme nyx;
  final bool display;

  @override
  Widget build(BuildContext context) {
    final fontSize = style.fontSize ?? 15;
    final baseStyle = style.copyWith(
      fontSize: display ? fontSize * 1.12 : fontSize,
      color: style.color ?? nyx.text,
      height: 1.25,
    );
    final nodes = _MathParser(tex).parse();
    final span = _MathRenderer(baseStyle, nyx).render(nodes);
    final rich = Text.rich(span, style: baseStyle, maxLines: 8);
    if (!display) return rich;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: rich,
      ),
    );
  }
}

class _MathRenderer {
  _MathRenderer(this.style, this.nyx);
  final TextStyle style;
  final NyxTheme nyx;

  TextStyle get _letterStyle => style.copyWith(fontStyle: FontStyle.italic);
  TextStyle get _plainStyle => style.copyWith(fontStyle: FontStyle.normal);

  InlineSpan render(List<_MathNode> nodes) {
    final children = <InlineSpan>[];
    for (final node in nodes) {
      children.add(_renderNode(node));
    }
    return TextSpan(children: children, style: _plainStyle);
  }

  InlineSpan _renderNode(_MathNode node) {
    switch (node) {
      case _MathSym(:final text, :final italic, :final bold):
        return TextSpan(
          text: text,
          style: style.copyWith(
            fontStyle: italic ? FontStyle.italic : FontStyle.normal,
            fontWeight: bold ? FontWeight.w700 : null,
          ),
        );
      case _MathSpace(:final em):
        return TextSpan(text: '\u2009' * (em * 8).round().clamp(1, 6));
      case _MathSeq(:final children):
        return TextSpan(children: [for (final child in children) _renderNode(child)]);
      case _MathFrac(:final numerator, :final denominator):
        final size = style.fontSize ?? 15;
        final small = style.copyWith(fontSize: size * 0.9, height: 1.1);
        final renderer = _MathRenderer(small, nyx);
        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1.5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                renderer.render(numerator),
                Container(
                  height: 1,
                  constraints: BoxConstraints(
                    minWidth: size * 0.6,
                    maxWidth: size * 12,
                  ),
                  color: style.color ?? nyx.text,
                  margin: const EdgeInsets.symmetric(vertical: 1.5),
                ),
                renderer.render(denominator),
              ],
            ),
          ),
        );
      case _MathSqrt(:final child):
        final size = style.fontSize ?? 15;
        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                '√',
                style: style.copyWith(
                  fontSize: size * 1.15,
                  height: 1,
                  fontStyle: FontStyle.normal,
                ),
              ),
              Container(
                padding: const EdgeInsets.only(left: 1.5, right: 1.5),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: style.color ?? nyx.text,
                      width: 1.1,
                    ),
                  ),
                ),
                child: Text.rich(
                  render(child),
                  style: style.copyWith(height: 1.3),
                  maxLines: 4,
                ),
              ),
            ],
          ),
        );
      case _MathScript(:final base, :final sub, :final sup):
        final size = style.fontSize ?? 15;
        final small = style.copyWith(fontSize: size * 0.66, height: 1.0);
        final renderer = _MathRenderer(small, nyx);
        final spans = <InlineSpan>[_renderNode(base)];
        if (sup != null) {
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Transform.translate(
                offset: Offset(0, -size * 0.42),
                child: Text.rich(renderer.render(sup), style: small, maxLines: 2),
              ),
            ),
          );
        }
        if (sub != null) {
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Transform.translate(
                offset: Offset(0, size * 0.32),
                child: Text.rich(renderer.render(sub), style: small, maxLines: 2),
              ),
            ),
          );
        }
        return TextSpan(children: spans);
    }
  }
}
