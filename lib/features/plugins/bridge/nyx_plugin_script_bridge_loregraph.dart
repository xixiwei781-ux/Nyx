// 资料库导入导出的脚本桥接：校验模式参数并把宿主返回值原样传回插件。
part of 'nyx_plugin_script_bridge.dart';

extension _ScriptLoregraphDispatch on NyxPluginScriptBridge {
  Future<Object?> _loregraphOperation(
    String operation,
    Map<String, Object?> args,
  ) async {
    switch (operation) {
      case 'loregraph.info':
        return _host.loregraph.info();
      case 'loregraph.exportJson':
        return _host.loregraph.exportJson(
          includeMemory: _boolean(args, 'includeMemory', true),
        );
      case 'loregraph.exportFile':
        return _host.loregraph.exportFile(
          suggestedName: _nullableString(args, 'suggestedName') ?? '',
          includeMemory: _boolean(args, 'includeMemory', true),
        );
      case 'loregraph.importJson':
        final json = _nullableString(args, 'json');
        if (json == null || json.trim().isEmpty) {
          throw _failure('invalid_arguments');
        }
        return _host.loregraph.importJson(json, mode: _loregraphMode(args));
      case 'loregraph.importFile':
        return _host.loregraph.importFile(mode: _loregraphMode(args));
      default:
        throw _failure('unknown_operation');
    }
  }

  String _loregraphMode(Map<String, Object?> args) {
    final raw = _nullableString(args, 'mode') ?? 'merge';
    if (raw != 'merge' && raw != 'replace') {
      throw _failure('invalid_arguments');
    }
    return raw;
  }
}
