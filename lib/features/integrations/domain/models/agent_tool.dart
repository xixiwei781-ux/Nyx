// 暴露给聊天模型的工具定义：名称、说明、JSON Schema 参数与执行器。

final class AgentTool {
  const AgentTool({
    required this.name,
    required this.description,
    required this.parameters,
    required this.invoke,
    this.readOnly = true,
  });

  /// 需满足 [A-Za-z0-9_-]{1,64}。
  final String name;
  final String description;
  final Map<String, Object?> parameters;
  final Future<String> Function(Map<String, Object?> arguments) invoke;
  final bool readOnly;

  Map<String, Object?> get definition => {
    'type': 'function',
    'function': {
      'name': name,
      'description': description,
      'parameters': parameters,
    },
  };
}

/// 把任意标签转换为合法工具名片段。
String sanitizeToolNamePart(String value) {
  final cleaned = value.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  return cleaned.isEmpty ? 'tool' : cleaned;
}
