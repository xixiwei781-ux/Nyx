// 选择本地主题文件（.thm / .zip / theme.json）并读取为字节。
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

const _maxThemeFileBytes = 9 * 1024 * 1024;

Future<({Uint8List bytes, String name})?> pickThemeFile() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: '主题文件',
        extensions: ['thm', 'json', 'zip', 'nyxtheme'],
        mimeTypes: [
          'application/json',
          'application/zip',
          'application/octet-stream',
        ],
      ),
    ],
  );
  if (file == null) return null;
  final builder = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    builder.add(chunk);
    if (builder.length > _maxThemeFileBytes) break;
  }
  return (bytes: builder.takeBytes(), name: file.name);
}
