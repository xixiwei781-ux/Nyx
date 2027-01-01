// 资料库导入导出：生成带格式信封的 JSON、解析校验并按 merge / replace 合并库、节点、边与每对话记忆库。
import 'dart:convert';

import '../models/lore_models.dart';

enum LoreImportMode { merge, replace }

final class LoreExchangeException implements Exception {
  const LoreExchangeException(this.message);
  final String message;
  @override
  String toString() => message;
}

final class LoreImportSummary {
  const LoreImportSummary({
    required this.mode,
    required this.importedLibraries,
    required this.importedNodes,
    required this.addedLibraries,
    required this.mergedLibraries,
    required this.addedNodes,
    required this.updatedNodes,
    required this.addedBanks,
    required this.mergedBankItems,
    required this.totalLibraries,
    required this.totalNodes,
    required this.totalBanks,
    required this.totalItems,
  });

  final String mode;
  final int importedLibraries;
  final int importedNodes;
  final int addedLibraries;
  final int mergedLibraries;
  final int addedNodes;
  final int updatedNodes;
  final int addedBanks;
  final int mergedBankItems;
  final int totalLibraries;
  final int totalNodes;
  final int totalBanks;
  final int totalItems;

  Map<String, Object?> toJson() => {
    'ok': true,
    'mode': mode,
    'importedLibraries': importedLibraries,
    'importedNodes': importedNodes,
    'addedLibraries': addedLibraries,
    'mergedLibraries': mergedLibraries,
    'addedNodes': addedNodes,
    'updatedNodes': updatedNodes,
    'addedBanks': addedBanks,
    'mergedBankItems': mergedBankItems,
    'totalLibraries': totalLibraries,
    'totalNodes': totalNodes,
    'totalBanks': totalBanks,
    'totalItems': totalItems,
  };
}

final class LoreExchangeResult {
  const LoreExchangeResult({required this.document, required this.summary});
  final LoreDocument document;
  final LoreImportSummary summary;
}

abstract final class LoreExchange {
  static const format = 'nyx-loregraph-export';
  static const formatVersion = 1;
  static const maxImportBytes = 8 * 1024 * 1024;
  static const maxImportLibraries = 300;
  static const maxImportNodes = 12000;
  static const maxImportBanks = 2000;
  static const maxImportBankItems = 12000;

  /// 统计当前文档（供 info / 导出结果使用）。
  static Map<String, Object?> describe(LoreDocument document) {
    var nodes = 0, edges = 0;
    for (final library in document.libraries) {
      nodes += library.nodes.length;
      edges += library.edges.length;
    }
    var items = 0;
    for (final bank in document.banks.values) {
      items += bank.items.length;
    }
    return {
      'libraries': document.libraries.length,
      'nodes': nodes,
      'edges': edges,
      'banks': document.banks.length,
      'items': items,
    };
  }

  /// 生成带格式信封的导出 JSON；[includeMemory] 为 false 时不包含每对话记忆库。
  static String encode(LoreDocument document, {bool includeMemory = true}) {
    final data = <String, Object?>{
      'version': 1,
      'libraries': [for (final library in document.libraries) library.toJson()],
      if (includeMemory)
        'banks': {
          for (final entry in document.banks.entries)
            entry.key: entry.value.toJson(),
        },
    };
    return const JsonEncoder.withIndent('  ').convert({
      'format': format,
      'formatVersion': formatVersion,
      'app': 'nyx',
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'data': data,
    });
  }

  /// 解析并校验导入文本，兼容带信封的导出文件与裸 LoreDocument JSON。
  static LoreDocument parse(String text) {
    if (text.isEmpty) {
      throw const LoreExchangeException('导入内容为空');
    }
    if (utf8.encode(text).length > maxImportBytes) {
      throw const LoreExchangeException('导入文件超过 8 MB 上限');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw const LoreExchangeException('文件内容不是有效 JSON');
    }
    if (decoded is! Map) {
      throw const LoreExchangeException('文件内容不是 Nyx 资料库导出格式');
    }
    final root = Map<String, Object?>.from(decoded);
    Map<String, Object?> data;
    if (root['data'] is Map) {
      data = Map<String, Object?>.from(root['data'] as Map);
    } else if (root.containsKey('libraries') || root.containsKey('banks')) {
      data = root;
    } else {
      throw const LoreExchangeException('不是 Nyx 资料库导出文件');
    }
    final librariesRaw = data['libraries'];
    if (librariesRaw != null && librariesRaw is! List) {
      throw const LoreExchangeException('libraries 字段格式无效');
    }
    final banksRaw = data['banks'];
    if (banksRaw != null && banksRaw is! Map) {
      throw const LoreExchangeException('banks 字段格式无效');
    }
    final libraries = <LoreLibrary>[];
    var nodeCount = 0;
    for (final item in (librariesRaw as List? ?? const [])) {
      if (item is! Map) continue;
      final library = LoreLibrary.fromJson(
        Map<String, Object?>.from(item),
      );
      libraries.add(library);
      nodeCount += library.nodes.length;
      if (libraries.length > maxImportLibraries) {
        throw const LoreExchangeException('资料库数量超过 300 个上限');
      }
      if (nodeCount > maxImportNodes) {
        throw const LoreExchangeException('节点数量超过 12000 个上限');
      }
    }
    final banks = <String, LoreBank>{};
    var bankItems = 0;
    for (final entry in (banksRaw as Map? ?? const {}).entries) {
      if (entry.key is! String || entry.value is! Map) continue;
      final chatId = entry.key as String;
      if (chatId.isEmpty) continue;
      final bank = LoreBank.fromJson(
        chatId,
        Map<String, Object?>.from(entry.value as Map),
      );
      if (bank.items.isEmpty) continue;
      banks[chatId] = bank;
      bankItems += bank.items.length;
      if (banks.length > maxImportBanks) {
        throw const LoreExchangeException('记忆库数量超过 2000 个上限');
      }
      if (bankItems > maxImportBankItems) {
        throw const LoreExchangeException('记忆库条目超过 12000 条上限');
      }
    }
    if (libraries.isEmpty && banks.isEmpty) {
      throw const LoreExchangeException('导入文件中没有资料库或记忆库数据');
    }
    return LoreDocument(libraries: libraries, banks: banks);
  }

  /// 将 [text] 应用到 [current]：merge 按 ID 合并（同 ID 条目以导入内容为准），replace 以导入内容整体替换库与记忆库；本地设置保持不变。
  static LoreExchangeResult apply(
    LoreDocument current,
    String text, {
    required LoreImportMode mode,
  }) {
    final incoming = parse(text);
    var importedNodes = 0;
    for (final library in incoming.libraries) {
      importedNodes += library.nodes.length;
    }
    var importedItems = 0;
    for (final bank in incoming.banks.values) {
      importedItems += bank.items.length;
    }

    final List<LoreLibrary> libraries;
    final Map<String, LoreBank> banks;
    var addedLibraries = 0;
    var mergedLibraries = 0;
    var addedNodes = 0;
    var updatedNodes = 0;
    var addedBanks = 0;
    var mergedBankItems = 0;

    if (mode == LoreImportMode.replace) {
      libraries = [
        for (final library in incoming.libraries)
          LoreLibrary.fromJson(library.toJson()),
      ];
      banks = {
        for (final entry in incoming.banks.entries)
          entry.key: LoreBank.fromJson(entry.key, entry.value.toJson()),
      };
      addedLibraries = libraries.length;
      addedNodes = importedNodes;
      addedBanks = banks.length;
      mergedBankItems = importedItems;
    } else {
      libraries = [
        for (final library in current.libraries)
          LoreLibrary.fromJson(library.toJson()),
      ];
      banks = {
        for (final entry in current.banks.entries)
          entry.key: LoreBank.fromJson(entry.key, entry.value.toJson()),
      };
      final libraryIndex = {
        for (final (index, library) in libraries.indexed) library.id: index,
      };
      for (final source in incoming.libraries) {
        final existingIndex = libraryIndex[source.id];
        if (existingIndex == null) {
          libraries.add(LoreLibrary.fromJson(source.toJson()));
          libraryIndex[source.id] = libraries.length - 1;
          addedLibraries++;
          addedNodes += source.nodes.length;
          continue;
        }
        mergedLibraries++;
        final target = libraries[existingIndex];
        final nodeIndex = {
          for (final (index, node) in target.nodes.indexed) node.id: index,
        };
        for (final node in source.nodes) {
          final copy = LoreNode.fromJson(node.toJson());
          final at = nodeIndex[copy.id];
          if (at == null) {
            target.nodes.add(copy);
            nodeIndex[copy.id] = target.nodes.length - 1;
            addedNodes++;
          } else {
            target.nodes[at] = copy;
            updatedNodes++;
          }
        }
        final edgeIndex = {
          for (final (index, edge) in target.edges.indexed) edge.id: index,
        };
        for (final edge in source.edges) {
          final copy = LoreEdge.fromJson(edge.toJson());
          final at = edgeIndex[copy.id];
          if (at == null) {
            target.edges.add(copy);
            edgeIndex[copy.id] = target.edges.length - 1;
          } else {
            target.edges[at] = copy;
          }
        }
        if (source.name.trim().isNotEmpty && source.name != target.name) {
          target.name = source.name;
        }
        target.defaultMounted = target.defaultMounted || source.defaultMounted;
        for (final override in source.chatOverrides.entries) {
          target.chatOverrides[override.key] = override.value;
        }
        if (source.updatedAt > target.updatedAt) {
          target.updatedAt = source.updatedAt;
        }
        for (final worldbookId in source.worldbookIds) {
          if (!target.worldbookIds.contains(worldbookId)) {
            target.worldbookIds.add(worldbookId);
          }
        }
      }
      for (final entry in incoming.banks.entries) {
        final source = entry.value;
        final target = banks[entry.key];
        if (target == null) {
          banks[entry.key] = LoreBank.fromJson(entry.key, source.toJson());
          addedBanks++;
          mergedBankItems += source.items.length;
          continue;
        }
        final itemIndex = {
          for (final (index, item) in target.items.indexed) item.id: index,
        };
        for (final item in source.items) {
          final copy = LoreBankItem.fromJson(item.toJson());
          final at = itemIndex[copy.id];
          if (at == null) {
            target.items.add(copy);
            itemIndex[copy.id] = target.items.length - 1;
          } else {
            target.items[at] = copy;
          }
          mergedBankItems++;
        }
      }
    }

    var totalNodes = 0;
    for (final library in libraries) {
      totalNodes += library.nodes.length;
    }
    var totalItems = 0;
    for (final bank in banks.values) {
      totalItems += bank.items.length;
    }
    final document = LoreDocument(
      libraries: libraries,
      banks: banks,
      settings: current.settings,
    );
    return LoreExchangeResult(
      document: document,
      summary: LoreImportSummary(
        mode: mode.name,
        importedLibraries: incoming.libraries.length,
        importedNodes: importedNodes,
        addedLibraries: addedLibraries,
        mergedLibraries: mergedLibraries,
        addedNodes: addedNodes,
        updatedNodes: updatedNodes,
        addedBanks: addedBanks,
        mergedBankItems: mergedBankItems,
        totalLibraries: libraries.length,
        totalNodes: totalNodes,
        totalBanks: banks.length,
        totalItems: totalItems,
      ),
    );
  }

  static LoreImportMode parseMode(String? raw) =>
      raw == 'replace' ? LoreImportMode.replace : LoreImportMode.merge;
}
