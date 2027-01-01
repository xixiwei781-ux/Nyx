// 资料库图的四种排列算法：蛛网（力导向）、时间线、分群、径向；纯函数便于单独验证。
import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'lore_models.dart';

enum LoreLayoutMode { web, timeline, group, radial, list }

extension LoreLayoutModeLabel on LoreLayoutMode {
  String get zhLabel => switch (this) {
    LoreLayoutMode.web => '蛛网',
    LoreLayoutMode.timeline => '时间线',
    LoreLayoutMode.group => '分群',
    LoreLayoutMode.radial => '径向',
    LoreLayoutMode.list => '列表',
  };
}

Map<String, Offset> layoutLoreGraph({
  required List<LoreNode> nodes,
  required List<LoreEdge> edges,
  required LoreLayoutMode mode,
  String? focusId,
  Size canvas = const Size(1400, 1400),
}) {
  if (nodes.isEmpty) return const {};
  final result = switch (mode) {
    LoreLayoutMode.web => _forceLayout(nodes, edges, canvas),
    LoreLayoutMode.timeline => _timelineLayout(nodes, canvas),
    LoreLayoutMode.group => _groupLayout(nodes, canvas),
    LoreLayoutMode.radial => _radialLayout(nodes, edges, focusId, canvas),
    LoreLayoutMode.list => _forceLayout(nodes, edges, canvas),
  };
  return _fit(result, canvas);
}

Map<String, Offset> _fit(Map<String, Offset> raw, Size canvas) {
  if (raw.isEmpty) return raw;
  var minX = double.infinity, minY = double.infinity;
  var maxX = -double.infinity, maxY = -double.infinity;
  for (final offset in raw.values) {
    minX = math.min(minX, offset.dx);
    minY = math.min(minY, offset.dy);
    maxX = math.max(maxX, offset.dx);
    maxY = math.max(maxY, offset.dy);
  }
  final pad = 140.0;
  final width = math.max(1.0, maxX - minX);
  final height = math.max(1.0, maxY - minY);
  final scaleX = (canvas.width - pad * 2) / width;
  final scaleY = (canvas.height - pad * 2) / height;
  final scale = math.min(1.35, math.min(scaleX, scaleY));
  final widthFitted = width * scale;
  final heightFitted = height * scale;
  final offsetX = (canvas.width - widthFitted) / 2 - minX * scale;
  final offsetY = (canvas.height - heightFitted) / 2 - minY * scale;
  return {
    for (final entry in raw.entries)
      entry.key: Offset(
        entry.value.dx * scale + offsetX,
        entry.value.dy * scale + offsetY,
      ),
  };
}

Map<String, Offset> _forceLayout(
  List<LoreNode> nodes,
  List<LoreEdge> edges,
  Size canvas,
) {
  final n = nodes.length;
  final center = Offset(canvas.width / 2, canvas.height / 2);
  final index = <String, int>{
    for (var i = 0; i < n; i++) nodes[i].id: i,
  };
  final xs = List<double>.filled(n, 0);
  final ys = List<double>.filled(n, 0);
  final radius = math.min(canvas.width, canvas.height) * 0.32;
  for (var i = 0; i < n; i++) {
    final angle = i == 0 ? 0.0 : (2 * math.pi * i) / n;
    xs[i] = center.dx + math.cos(angle) * radius * (0.6 + 0.4 * ((i % 3) / 2));
    ys[i] = center.dy + math.sin(angle) * radius * (0.6 + 0.4 * ((i % 3) / 2));
  }
  final area = canvas.width * canvas.height;
  final k = math.sqrt(area / math.max(1, n)) * 0.55;
  final adjacency = <(int, int, double)>[];
  for (final edge in edges) {
    final a = index[edge.from];
    final b = index[edge.to];
    if (a == null || b == null || a == b) continue;
    adjacency.add((a, b, edge.weight.clamp(0.1, 3.0)));
  }
  final dx = List<double>.filled(n, 0);
  final dy = List<double>.filled(n, 0);
  var temperature = canvas.width * 0.12;
  final iterations = n > 160 ? 90 : 220;
  for (var step = 0; step < iterations; step++) {
    dx.fillRange(0, n, 0);
    dy.fillRange(0, n, 0);
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        var vx = xs[i] - xs[j];
        var vy = ys[i] - ys[j];
        var distance = math.sqrt(vx * vx + vy * vy);
        if (distance < 0.01) {
          vx = ((i * 7 + j) % 5) - 2.0 + 0.3;
          vy = ((j * 3 + i) % 5) - 2.0 + 0.3;
          distance = math.sqrt(vx * vx + vy * vy);
        }
        final force = (k * k) / math.max(24.0, distance);
        dx[i] += vx / distance * force;
        dy[i] += vy / distance * force;
        dx[j] -= vx / distance * force;
        dy[j] -= vy / distance * force;
      }
    }
    for (final (a, b, weight) in adjacency) {
      final vx = xs[a] - xs[b];
      final vy = ys[a] - ys[b];
      final distance = math.max(8.0, math.sqrt(vx * vx + vy * vy));
      final target = k * 0.85 / weight;
      final force = (distance * distance) / k * (distance > target ? 1 : 0.6);
      dx[a] -= vx / distance * force;
      dy[a] -= vy / distance * force;
      dx[b] += vx / distance * force;
      dy[b] += vy / distance * force;
    }
    for (var i = 0; i < n; i++) {
      // 向中心回拉，避免孤立点漂远。
      dx[i] += (center.dx - xs[i]) * 0.015;
      dy[i] += (center.dy - ys[i]) * 0.015;
      final length = math.sqrt(dx[i] * dx[i] + dy[i] * dy[i]);
      if (length < 0.001) continue;
      final limited = math.min(length, temperature);
      xs[i] += dx[i] / length * limited;
      ys[i] += dy[i] / length * limited;
    }
    temperature *= 0.96;
  }
  return {
    for (var i = 0; i < n; i++) nodes[i].id: Offset(xs[i], ys[i]),
  };
}

Map<String, Offset> _timelineLayout(List<LoreNode> nodes, Size canvas) {
  final sorted = [...nodes]
    ..sort((a, b) {
      final byPosition = a.position.compareTo(b.position);
      if (byPosition != 0) return byPosition;
      return a.createdAt.compareTo(b.createdAt);
    });
  final count = sorted.length;
  final centerY = canvas.height / 2;
  final spacing = count <= 1 ? 0.0 : (canvas.width - 280) / (count - 1);
  return {
    for (var i = 0; i < count; i++)
      sorted[i].id: Offset(
        count <= 1 ? canvas.width / 2 : 140 + spacing * i,
        centerY + (i.isEven ? -70 : 70) + (i % 3 == 0 ? -20 : 20),
      ),
  };
}

Map<String, Offset> _groupLayout(List<LoreNode> nodes, Size canvas) {
  final groups = <String, List<LoreNode>>{};
  for (final node in nodes) {
    groups.putIfAbsent(node.type, () => []).add(node);
  }
  final keys = groups.keys.toList()..sort();
  final center = Offset(canvas.width / 2, canvas.height / 2);
  final groupRadius = math.min(canvas.width, canvas.height) * 0.3;
  final result = <String, Offset>{};
  for (var g = 0; g < keys.length; g++) {
    final members = groups[keys[g]]!;
    final angle = keys.length == 1 ? 0.0 : (2 * math.pi * g) / keys.length - math.pi / 2;
    final gc = keys.length == 1
        ? center
        : Offset(
            center.dx + math.cos(angle) * groupRadius,
            center.dy + math.sin(angle) * groupRadius,
          );
    final clusterRadius = members.length <= 1 ? 0.0 : 26 + members.length * 14;
    for (var i = 0; i < members.length; i++) {
      final memberAngle = (2 * math.pi * i) / members.length;
      result[members[i].id] = members.length == 1
          ? gc
          : Offset(
              gc.dx + math.cos(memberAngle) * clusterRadius,
              gc.dy + math.sin(memberAngle) * clusterRadius,
            );
    }
  }
  return result;
}

Map<String, Offset> _radialLayout(
  List<LoreNode> nodes,
  List<LoreEdge> edges,
  String? focusId,
  Size canvas,
) {
  final index = <String, int>{for (var i = 0; i < nodes.length; i++) nodes[i].id: i};
  final neighbors = <int, List<int>>{};
  for (final edge in edges) {
    final a = index[edge.from];
    final b = index[edge.to];
    if (a == null || b == null || a == b) continue;
    neighbors.putIfAbsent(a, () => []).add(b);
    neighbors.putIfAbsent(b, () => []).add(a);
  }
  int pickRoot() {
    if (focusId != null && index.containsKey(focusId)) return index[focusId]!;
    var best = 0;
    var bestDegree = -1;
    for (var i = 0; i < nodes.length; i++) {
      final degree = neighbors[i]?.length ?? 0;
      if (degree > bestDegree) {
        best = i;
        bestDegree = degree;
      }
    }
    return best;
  }

  final root = pickRoot();
  final level = <int, int>{root: 0};
  final queue = <int>[root];
  for (var head = 0; head < queue.length; head++) {
    final current = queue[head];
    final nextLevel = (level[current] ?? 0) + 1;
    for (final next in neighbors[current] ?? const <int>[]) {
      if (level.containsKey(next) || nextLevel > 4) continue;
      level[next] = nextLevel;
      queue.add(next);
    }
  }
  var maxLevel = 0;
  for (final value in level.values) {
    maxLevel = math.max(maxLevel, value);
  }
  final center = Offset(canvas.width / 2, canvas.height / 2);
  final ringStep = math.min(canvas.width, canvas.height) * 0.14;
  final byLevel = <int, List<int>>{};
  final orphans = <int>[];
  for (var i = 0; i < nodes.length; i++) {
    if (level.containsKey(i)) {
      byLevel.putIfAbsent(level[i]!, () => []).add(i);
    } else {
      orphans.add(i);
    }
  }
  final result = <String, Offset>{};
  for (final entry in byLevel.entries) {
    final ids = entry.value;
    final radius = entry.key * ringStep;
    for (var k = 0; k < ids.length; k++) {
      if (entry.key == 0) {
        result[nodes[ids[k]].id] = center;
        continue;
      }
      final angle = (2 * math.pi * k) / ids.length + entry.key * 0.35;
      result[nodes[ids[k]].id] = Offset(
        center.dx + math.cos(angle) * radius,
        center.dy + math.sin(angle) * radius,
      );
    }
  }
  if (orphans.isNotEmpty) {
    final radius = (maxLevel + 1) * ringStep;
    for (var k = 0; k < orphans.length; k++) {
      final angle = (2 * math.pi * k) / orphans.length;
      result[nodes[orphans[k]].id] = Offset(
        center.dx + math.cos(angle) * radius,
        center.dy + math.sin(angle) * radius,
      );
    }
  }
  return result;
}
