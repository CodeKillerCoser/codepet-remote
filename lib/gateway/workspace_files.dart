import 'dart:convert';

import 'package:codepet_gateway_sdk/codepet_gateway_sdk.dart' as sdk;

import '../application/ports/workspace_files.dart';
import '../application/errors/application_failures.dart';
import '../core/domain/models.dart';
import 'generated_gateway_mapper.dart';

final class ProtocolWorkspaceFiles implements WorkspaceFiles {
  ProtocolWorkspaceFiles(this.protocol, this.call);
  final sdk.ProtocolClient protocol;
  final Future<T> Function<T>(Future<T> Function()) call;
  static const _mapper = GeneratedGatewayMapper();

  @override
  Future<bool> supported() async {
    try {
      final info = await call(
        () => protocol.protocolDescribe(sdk.ProtocolDescribeRequest()),
      );
      return info.features.contains(sdk.ProtocolFeature.workspaceFilesV1);
    } on GatewayProtocolException catch (e) {
      if (e.code == 'gateway_rpc_-32601') return false;
      rethrow;
    }
  }

  @override
  Future<DirectoryPage> list(
    RoutedResourceId conversation,
    String path,
    int offset,
  ) async {
    final page = await call(
      () => protocol.filesReadDir(
        sdk.FilesReadDirRequest(
          conversation: _mapper.sdkResourceId(conversation),
          path: path,
          offset: offset,
        ),
      ),
    );
    return (
      entries: [
        for (final e in page.entries) (name: e.name, directory: e.directory),
      ],
      hasMore: page.hasMore,
    );
  }

  @override
  Future<FileGrant> stat(RoutedResourceId conversation, String path) async {
    final info = await call(
      () => protocol.filesStat(
        sdk.FilesStatRequest(
          conversation: _mapper.sdkResourceId(conversation),
          path: path,
        ),
      ),
    );
    return (id: info.grantId, name: info.name, size: info.size);
  }

  @override
  Future<FileChunk> read(String id, int offset, int length) async {
    final part = await call(
      () => protocol.filesReadChunk(
        sdk.FilesReadChunkRequest(grantId: id, offset: offset, length: length),
      ),
    );
    if (part.contentBase64.length > 4 * ((length + 2) ~/ 3)) {
      throw const FormatException('文件块超限');
    }
    return (
      bytes: base64Decode(part.contentBase64),
      bytesRead: part.bytesRead,
      eof: part.eof,
    );
  }

  @override
  Future<void> close(String id) async {
    await call(() => protocol.filesClose(sdk.FilesCloseRequest(grantId: id)));
  }
}
