import '../../application/ports/workspace_files.dart';
import '../../application/errors/application_failures.dart';
import '../../core/domain/models.dart';

class WorkspaceAccess {
  const WorkspaceAccess(this.files, this.conversation, this.active);
  final WorkspaceFiles files;
  final RoutedResourceId conversation;
  final bool Function() active;
  void check() {
    if (!active()) throw const FormatException('连接已变更，请返回会话后重试');
  }

  Future<void> requireSupport() async {
    check();
    if (!await files.supported()) {
      throw const FormatException('请更新电脑端 Code Pet 以查看文件');
    }
    check();
  }
}

String fileError(Object error) {
  if (error is GatewayProtocolException &&
      const {
        'file_unavailable',
        'file_changed',
        'file_too_large',
        'directory_too_large',
        'files_busy',
        'file_expired',
      }.contains(error.code)) {
    return error.message;
  }
  if (error is FormatException &&
      error.source == null &&
      error.message.length < 72) {
    return error.message;
  }
  return '无法读取文件，请检查电脑连接或稍后重试';
}
