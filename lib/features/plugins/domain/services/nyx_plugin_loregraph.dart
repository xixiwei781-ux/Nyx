// 插件资料库端口：读取资料库统计、导出为文件 / JSON 文本、从文件或 JSON 文本导入（合并或覆盖）。
part of 'nyx_plugin_sdk.dart';

abstract interface class NyxPluginLoregraphPorts {
  bool get loregraphAvailable;

  Future<Map<String, Object?>> loregraphInfo(NyxPluginAccess access);

  Future<Map<String, Object?>> loregraphExportJson(
    NyxPluginAccess access, {
    required bool includeMemory,
  });

  Future<Map<String, Object?>> loregraphExportFile(
    NyxPluginAccess access, {
    required String suggestedName,
    required bool includeMemory,
  });

  Future<Map<String, Object?>> loregraphImportJson(
    NyxPluginAccess access,
    String json, {
    required String mode,
  });

  Future<Map<String, Object?>> loregraphImportFile(
    NyxPluginAccess access, {
    required String mode,
  });
}

final class NyxPluginLoregraph {
  const NyxPluginLoregraph._(this._host, this._ports);

  final NyxPluginHostContext _host;
  final NyxPluginHostPorts _ports;

  NyxPluginLoregraphPorts get _owner {
    final ports = _ports;
    if (ports is NyxPluginLoregraphPorts) {
      return ports as NyxPluginLoregraphPorts;
    }
    throw UnsupportedError('宿主尚未提供资料库导入导出能力');
  }

  /// 当前资料库统计：库 / 节点 / 边 / 记忆库 / 条目数量。
  Future<Map<String, Object?>> info() => _host._call(
    'loregraph.read',
    () => _owner.loregraphInfo(_host._access),
  );

  /// 导出完整 JSON 文本（返回 {ok, json, bytes, libraries, nodes}）。
  Future<Map<String, Object?>> exportJson({bool includeMemory = true}) =>
      _host._call(
        'loregraph.read',
        () => _owner.loregraphExportJson(
          _host._access,
          includeMemory: includeMemory,
        ),
      );

  /// 打开系统另存对话框把导出 JSON 写入用户选择的位置。
  Future<Map<String, Object?>> exportFile({
    String suggestedName = '',
    bool includeMemory = true,
  }) => _host._call(
    'loregraph.read',
    () => _owner.loregraphExportFile(
      _host._access,
      suggestedName: suggestedName,
      includeMemory: includeMemory,
    ),
  );

  /// 直接导入 JSON 文本；mode 为 merge（按 ID 合并）或 replace（覆盖库与记忆库）。
  Future<Map<String, Object?>> importJson(
    String json, {
    String mode = 'merge',
  }) => _host._write(
    'loregraph.write',
    () => _owner.loregraphImportJson(
      _host._access,
      json,
      mode: mode,
    ),
  );

  /// 打开系统文件选择器读取 JSON 并导入。
  Future<Map<String, Object?>> importFile({String mode = 'merge'}) =>
      _host._write(
        'loregraph.write',
        () => _owner.loregraphImportFile(_host._access, mode: mode),
      );
}
