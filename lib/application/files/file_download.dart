// Adapted from Orca mobile-file-media-download.ts (third_party/orca/LICENSE).
import 'dart:math';
import 'dart:typed_data';

import '../ports/workspace_files.dart';

class DownloadCancelled implements Exception {
  const DownloadCancelled();
}

/// Serial writes bound memory to one chunk. The caller owns the temporary
/// destination and publishes it only when this returns successfully.
class FileDownload {
  static const chunkSize = 384 * 1024;
  static const maxSize = 256 * 1024 * 1024;
  bool _cancelled = false;
  void cancel() => _cancelled = true;
  void _check() {
    if (_cancelled) throw const DownloadCancelled();
  }

  Future<void> run({
    required WorkspaceFiles files,
    required FileGrant grant,
    required Future<void> Function(Uint8List) append,
    required void Function(int) progress,
    int? prefix,
  }) async {
    _check();
    if (grant.size < 0 || grant.size > maxSize) {
      throw const FormatException('文件大小超限');
    }
    final limit = min(grant.size, prefix ?? grant.size);
    var offset = 0;
    // Also validate a zero-length file against the pinned host handle.
    do {
      final length = max(1, min(chunkSize, limit - offset));
      final part = await files.read(grant.id, offset, length);
      _check();
      if (part.bytes.length != part.bytesRead ||
          part.bytesRead != min(length, grant.size - offset) ||
          part.eof != (offset + part.bytesRead == grant.size)) {
        throw const FormatException('文件已更改，请重试');
      }
      await append(part.bytes);
      _check();
      offset += part.bytesRead;
      progress(offset);
    } while (offset < limit);
  }
}
