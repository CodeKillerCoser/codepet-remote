import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Native picker/viewer adapters receive only a completed private file.
class FileActions {
  const FileActions();
  Future<Directory> temporaryDirectory() => getTemporaryDirectory();

  Future<bool> save(File file, String name) async =>
      await FlutterFileDialog.saveFile(
        params: SaveFileDialogParams(sourceFilePath: file.path, fileName: name),
      ) !=
      null;
  Future<void> open(File file) async {
    final result = await OpenFilex.open(file.path);
    if (result.type != ResultType.done) {
      throw const FormatException('无法打开，请安装阅读器或保存到手机');
    }
  }

  Future<void> share(File file, Rect? origin) async {
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], sharePositionOrigin: origin),
    );
  }
}
