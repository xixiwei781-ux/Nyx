// 把每对话副本叠加到世界书目录与资料库节点上，供提示词装配时使用，不改动全局原件。
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/loregraph/domain/lore_models.dart';

import '../models/chat_copy_models.dart';

/// 世界书副本：按条目 ID 替换启用状态 / 名称 / 关键词 / 正文。
ResourceCatalogSnapshot applyWorldbookCopies(
  ResourceCatalogSnapshot catalog,
  ChatCopyDocument? doc,
) {
  if (doc == null || doc.worldbooks.isEmpty || catalog.worldbooks.isEmpty) {
    return catalog;
  }
  var changed = false;
  final books = <Worldbook>[];
  for (final book in catalog.worldbooks) {
    final copies = doc.worldbooks[book.id];
    if (copies == null || copies.isEmpty) {
      books.add(book);
      continue;
    }
    var bookChanged = false;
    final entries = [
      for (final entry in book.entries)
        () {
          final copy = copies[entry.id];
          if (copy == null || copy.isEmpty) return entry;
          bookChanged = true;
          return entry.copyWith(
            content: copy.content,
            name: copy.name,
            keys: copy.keys,
            enabled: copy.enabled,
          );
        }(),
    ];
    if (!bookChanged) {
      books.add(book);
    } else {
      changed = true;
      books.add(book.copyWith(entries: entries));
    }
  }
  return changed ? catalog.copyWith(worldbooks: books) : catalog;
}

/// 资料库副本：按节点 ID 替换标题 / 摘要 / 正文。
List<LoreLibrary> applyLoreCopies(
  List<LoreLibrary> libraries,
  ChatCopyDocument? doc,
) {
  if (doc == null || doc.lore.isEmpty || libraries.isEmpty) return libraries;
  final result = <LoreLibrary>[];
  for (final library in libraries) {
    final copies = doc.lore[library.id];
    if (copies == null || copies.isEmpty) {
      result.add(library);
      continue;
    }
    final nodes = [
      for (final node in library.nodes)
        () {
          final copy = copies[node.id];
          if (copy == null || copy.isEmpty) return node;
          return node.copyWith(
            title: copy.title,
            summary: copy.summary,
            content: copy.content,
          );
        }(),
    ];
    result.add(
      LoreLibrary(
        id: library.id,
        name: library.name,
        nodes: nodes,
        edges: library.edges,
        worldbookIds: library.worldbookIds,
        defaultMounted: library.defaultMounted,
        chatOverrides: library.chatOverrides,
        createdAt: library.createdAt,
        updatedAt: library.updatedAt,
      ),
    );
  }
  return result;
}
