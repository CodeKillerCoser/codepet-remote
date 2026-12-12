import 'dart:math';
import 'dart:typed_data';

import '../../core/domain/models.dart';
import '../ports/gateway_client.dart';

/// Uploads are cancellable until the caller commits the IDs with turn.send.
class ConversationImageUpload {
  ConversationImageUpload(this.gateway, this.conversation);
  final ImageGatewayClient gateway;
  final ConversationSummary conversation;
  final _ids = <String>[];
  static const _chunkSize = 48 * 1024;

  void abort() {
    for (final id in _ids) {
      gateway
          .uploadImageChunk(
            conversation,
            offset: 0,
            size: 0,
            bytes: const [],
            attachmentId: id,
          )
          .ignore();
    }
    _ids.clear();
  }

  Future<List<String>> upload(
    List<Uint8List> images, {
    required bool Function() valid,
    required void Function(double) progress,
  }) async {
    final total = images.fold<int>(0, (sum, bytes) => sum + bytes.length);
    if (images.isEmpty ||
        images.length > 4 ||
        total > 12 * 1024 * 1024 ||
        images.any(
          (bytes) => bytes.isEmpty || bytes.length > 5 * 1024 * 1024,
        )) {
      throw const FormatException('图片数量或大小超出限制');
    }
    var sent = 0;
    for (final bytes in images) {
      String? id;
      for (var offset = 0; offset < bytes.length;) {
        if (!valid()) throw StateError('图片上传已停止');
        final end = min(offset + _chunkSize, bytes.length);
        final next = await gateway.uploadImageChunk(
          conversation,
          offset: offset,
          size: bytes.length,
          attachmentId: id,
          bytes: Uint8List.sublistView(bytes, offset, end),
        );
        if (id == null) _ids.add(next);
        id = next;
        sent += end - offset;
        offset = end;
        if (!valid()) throw StateError('图片上传已停止');
        progress(sent / total);
      }
    }
    return List.unmodifiable(_ids);
  }
}
