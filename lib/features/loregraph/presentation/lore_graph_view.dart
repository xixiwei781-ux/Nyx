// 资料库图的画布：画节点与关系边、响应点击选择节点。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../domain/lore_layout.dart';
import '../domain/lore_models.dart';

Color loreTypeColor(String type) => switch (type) {
  '人物' => const Color(0xFF6C8AE4),
  '地点' => const Color(0xFF4FA88A),
  '事件' => const Color(0xFFD98A4A),
  '物品' => const Color(0xFFB07ACC),
  '组织' => const Color(0xFFC75C7A),
  '规则' => const Color(0xFF8E8E93),
  '世界书' => const Color(0xFF4E9FC7),
  _ => const Color(0xFF7F8C9B),
};

class LoreGraphView extends StatelessWidget {
  const LoreGraphView({
    super.key,
    required this.library,
    required this.positions,
    required this.selectedNodeId,
    required this.onSelect,
    this.canvasSize = const Size(1400, 1400),
    this.query = '',
  });

  final LoreLibrary library;
  final Map<String, Offset> positions;
  final String? selectedNodeId;
  final ValueChanged<String?> onSelect;
  final Size canvasSize;
  final String query;

  void _handleTap(Offset local) {
    String? best;
    var bestDistance = 34.0;
    for (final entry in positions.entries) {
      final distance = (entry.value - local).distance;
      if (distance < bestDistance) {
        bestDistance = distance;
        best = entry.key;
      }
    }
    onSelect(best);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ClipRect(
      child: InteractiveViewer(
        constrained: false,
        minScale: 0.2,
        maxScale: 3.2,
        boundaryMargin: const EdgeInsets.all(600),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) => _handleTap(details.localPosition),
          child: CustomPaint(
            size: canvasSize,
            painter: _LoreGraphPainter(
              library: library,
              positions: positions,
              selectedNodeId: selectedNodeId,
              query: query,
              lineColor: scheme.onSurface,
              textColor: scheme.onSurface,
              haloColor: scheme.surface,
              highlightColor: scheme.primary,
            ),
          ),
        ),
      ),
    );
  }
}

class _LoreGraphPainter extends CustomPainter {
  _LoreGraphPainter({
    required this.library,
    required this.positions,
    required this.selectedNodeId,
    required this.query,
    required this.lineColor,
    required this.textColor,
    required this.haloColor,
    required this.highlightColor,
  });

  final LoreLibrary library;
  final Map<String, Offset> positions;
  final String? selectedNodeId;
  final String query;
  final Color lineColor;
  final Color textColor;
  final Color haloColor;
  final Color highlightColor;

  @override
  void paint(Canvas canvas, Size size) {
    final degree = <String, int>{};
    for (final edge in library.edges) {
      if (!positions.containsKey(edge.from) || !positions.containsKey(edge.to)) {
        continue;
      }
      degree[edge.from] = (degree[edge.from] ?? 0) + 1;
      degree[edge.to] = (degree[edge.to] ?? 0) + 1;
    }

    // 边
    for (final edge in library.edges) {
      final from = positions[edge.from];
      final to = positions[edge.to];
      if (from == null || to == null) continue;
      final touchSelected =
          selectedNodeId != null &&
          (edge.from == selectedNodeId || edge.to == selectedNodeId);
      final paint = Paint()
        ..color = touchSelected
            ? highlightColor.withValues(alpha: 0.85)
            : lineColor.withValues(alpha: 0.22)
        ..strokeWidth = touchSelected ? 2.2 : 1.0 + edge.weight.clamp(0.1, 3.0) * 0.8
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(from, to, paint);
      if (touchSelected) {
        final mid = Offset((from.dx + to.dx) / 2, (from.dy + to.dy) / 2);
        _paintLabel(
          canvas,
          edge.label,
          mid + const Offset(0, -14),
          textColor.withValues(alpha: 0.85),
          11,
          140,
          center: true,
        );
      }
    }

    // 节点
    final queryLower = query.trim().toLowerCase();
    for (final node in library.nodes) {
      final center = positions[node.id];
      if (center == null) continue;
      final radius = 15.0 + math.min(16.0, (degree[node.id] ?? 0) * 2.4);
      final selected = node.id == selectedNodeId;
      final matched =
          queryLower.isNotEmpty &&
          (node.title.toLowerCase().contains(queryLower) ||
              node.tags.any((tag) => tag.toLowerCase().contains(queryLower)));
      final fill = Paint()..color = loreTypeColor(node.type);
      if (selected || matched) {
        canvas.drawCircle(
          center,
          radius + 6,
          Paint()..color = highlightColor.withValues(alpha: 0.25),
        );
      }
      canvas.drawCircle(center, radius + 2.5, Paint()..color = haloColor);
      canvas.drawCircle(center, radius, fill);
      if (selected) {
        canvas.drawCircle(
          center,
          radius + 2.5,
          Paint()
            ..color = highlightColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4,
        );
      }
      _paintLabel(
        canvas,
        node.title.isEmpty ? '未命名' : node.title,
        center + Offset(0, radius + 6),
        textColor,
        12.5,
        150,
        center: true,
        bold: selected || matched,
      );
    }
  }

  void _paintLabel(
    Canvas canvas,
    String text,
    Offset anchor,
    Color color,
    double fontSize,
    double maxWidth, {
    bool center = false,
    bool bold = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
      textAlign: center ? TextAlign.center : TextAlign.left,
    )..layout(maxWidth: maxWidth);
    var topLeft = anchor;
    if (center) {
      topLeft = Offset(anchor.dx - painter.width / 2, anchor.dy - painter.height / 2);
    }
    painter.paint(canvas, topLeft);
  }

  @override
  bool shouldRepaint(covariant _LoreGraphPainter oldDelegate) =>
      oldDelegate.library != library ||
      oldDelegate.positions != positions ||
      oldDelegate.selectedNodeId != selectedNodeId ||
      oldDelegate.query != query ||
      oldDelegate.textColor != textColor;
}
